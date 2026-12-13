import Foundation
import UniformTypeIdentifiers
import SwiftUI

/// 歌单迁移：导出/导入自建歌单与喜欢。
/// 兼容三种格式：
/// - myMusic JSON（本 App / 上游 `mymusic.playlists` 同结构）
/// - M3U/M3U8（其它播放器通用，只带歌名/歌手/时长/平台 id）
/// - 纯文本列表（每行 `歌名 - 歌手`，导入时只能作为待匹配条目）
enum PlaylistTransfer {
    struct Bundle: Codable {
        var schema = "mymusic.playlists"
        var version = 1
        var exportedAt = ISO8601DateFormatter().string(from: Date())
        var liked: [Song] = []
        var playlists: [CustomPlaylist] = []
    }

    struct Parsed {
        var playlists: [CustomPlaylist] = []
        var liked: [Song] = []
        var warnings: [String] = []
    }

    static func exportJSON(liked: [Song], playlists: [CustomPlaylist]) throws -> Data {
        let bundle = Bundle(liked: liked, playlists: playlists)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    static func exportM3U(liked: [Song], playlists: [CustomPlaylist]) -> String {
        var text = "#EXTM3U\n"
        text += "# myMusic iOS playlist export\n"
        if !liked.isEmpty {
            text += "\n# PLAYLIST:我喜欢的音乐\n"
            for song in liked { text += m3uLine(song) }
        }
        for playlist in playlists {
            text += "\n# PLAYLIST:\(playlist.name)\n"
            for song in playlist.songs { text += m3uLine(song) }
        }
        return text
    }

    private static func m3uLine(_ song: Song) -> String {
        let seconds = max(0, song.durationMS / 1000)
        return "#EXTINF:\(seconds),\(song.artist) - \(song.name)\n\(song.id)\n"
    }

    static func parse(data: Data, fileName: String) throws -> Parsed {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "m3u" || ext == "m3u8" {
            guard let text = String(data: data, encoding: .utf8) else {
                throw TransferError.message("M3U 不是可识别的文本编码")
            }
            return parseM3U(text)
        }
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let type = root["type"] as? String,
           isLxType(type),
           let lx = try? parseLx(root: root) {
            return lx
        }
        if let bundle = try? isoDecoder.decode(Bundle.self, from: data) {
            return Parsed(playlists: bundle.playlists, liked: bundle.liked)
        }
        // 兼容只有 playlists 数组、没有 schema 的旧导出（旧版用默认 Date 秒值）。
        if let list = try? JSONDecoder().decode([CustomPlaylist].self, from: data) {
            return Parsed(playlists: list)
        }
        if let list = try? isoDecoder.decode([CustomPlaylist].self, from: data) {
            return Parsed(playlists: list)
        }
        if let text = String(data: data, encoding: .utf8), text.contains("#EXTM3U") {
            return parseM3U(text)
        }
        throw TransferError.message("不认识的歌单文件格式，请选 myMusic JSON、M3U 或洛雪歌单")
    }

    // MARK: - 洛雪歌单

    private static func isLxType(_ value: String) -> Bool {
        ["playListPart_v2", "playList_v2", "allData_v2",
         "playListPart", "playList", "allData", "defautlList"].contains(value)
    }

    /// 洛雪（lx-music）导出的 JSON。只读，不写洛雪格式。
    private static func parseLx(root: [String: Any]) throws -> Parsed {
        guard let type = root["type"] as? String, isLxType(type) else {
            throw TransferError.message("不是洛雪歌单文件")
        }
        var lists: [[String: Any]] = []
        switch type {
        case "playListPart_v2", "playListPart":
            guard let data = root["data"] as? [String: Any] else {
                throw TransferError.message("洛雪单歌单结构不完整")
            }
            lists = [data]
        case "playList_v2", "playList":
            lists = root["data"] as? [[String: Any]] ?? []
        case "allData_v2":
            lists = root["playList"] as? [[String: Any]] ?? []
        case "allData":
            if let value = root["playList"] as? [[String: Any]] {
                lists = value
            } else if let value = root["defaultList"] as? [String: Any] {
                lists = [fixedList(value, id: "default", name: "试听列表")]
            }
        case "defautlList":
            if let value = root["data"] as? [String: Any] {
                lists = [fixedList(value, id: "default", name: "试听列表")]
            }
        default:
            break
        }

        var parsed = Parsed()
        for raw in lists {
            let id = raw["id"] as? String ?? ""
            let fixed: String? = id == "default" || id == "love" || id == "temp" ? id : nil
            let fixedName: String? = {
                switch fixed {
                case "default": return "试听列表"
                case "love": return "我的收藏"
                case "temp": return "临时列表"
                default: return nil
                }
            }()
            let rawName = (raw["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = rawName.isEmpty || rawName.hasPrefix("list__name_")
                ? (fixedName ?? "未命名歌单") : rawName
            let rawSongs = raw["list"] as? [[String: Any]] ?? []
            let songs = rawSongs.compactMap { parseLxSong($0) }
            if fixed == "temp" {
                parsed.warnings.append("跳过洛雪临时列表「\(name)」")
                continue
            }
            if fixed == "love" {
                parsed.liked.append(contentsOf: songs)
            } else if !songs.isEmpty {
                parsed.playlists.append(CustomPlaylist(name: name, songs: songs))
            }
        }
        if parsed.playlists.isEmpty && parsed.liked.isEmpty {
            parsed.warnings.append("洛雪文件里没有可导入的歌曲")
        }
        return parsed
    }

    private static func fixedList(_ value: [String: Any], id: String, name: String) -> [String: Any] {
        var copy = value
        if copy["id"] == nil { copy["id"] = id }
        if copy["name"] == nil { copy["name"] = name }
        return copy
    }

    private static func parseLxSong(_ obj: [String: Any]) -> Song? {
        guard let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              let rawSource = obj["source"] as? String,
              !rawSource.isEmpty else { return nil }
        let meta = obj["meta"] as? [String: Any] ?? [:]
        let source = lxSource(rawSource)
        let nativeID = lxNativeID(source: source, meta: meta)
        if source != "local" && nativeID.isEmpty { return nil }

        let localPath = source == "local"
            ? (meta["filePath"] as? String ?? (nativeID.isEmpty ? nil : nativeID))
            : nil
        let artist = obj["singer"] as? String ?? ""
        let album = meta["albumName"] as? String ?? ""
        let cover = meta["picUrl"] as? String ?? ""
        let duration = parseLxInterval(obj["interval"] as? String)
        let identifier = source == "local"
            ? "local:\(localPath ?? UUID().uuidString)"
            : "\(source):\(nativeID)"
        return Song(
            id: identifier, source: source, nativeID: nativeID, name: name,
            artist: artist, album: album, cover: cover,
            durationMS: duration * 1000, localPath: localPath
        )
    }

    private static func lxSource(_ raw: String) -> String {
        switch raw.lowercased() {
        case "wy", "netease": return "netease"
        case "tx", "qq": return "qq"
        case "kg", "kugou": return "kugou"
        case "kw", "kuwo": return "kuwo"
        case "mg", "migu": return "migu"
        case "local": return "local"
        default: return raw.lowercased()
        }
    }

    private static func lxNativeID(source: String, meta: [String: Any]) -> String {
        func first(_ keys: [String]) -> String {
            for key in keys {
                if let value = meta[key] as? String, !value.isEmpty { return value }
                if let value = meta[key] as? NSNumber { return value.stringValue }
            }
            return ""
        }
        if source == "local" {
            return first(["filePath"])
        }
        switch source {
        case "netease": return first(["songId", "id"])
        case "qq": return first(["songId", "id", "strMediaMid", "mid"])
        case "kugou": return first(["hash", "albumAudioId", "songId"])
        case "kuwo": return first(["rid", "songId", "id"])
        case "migu": return first(["copyrightId", "songId", "id"])
        default: return first(["songId", "id", "hash", "rid"])
        }
    }

    private static func parseLxInterval(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        let parts = raw.split(separator: ":").map { Int($0) }
        guard parts.count == 2 || parts.count == 3 else { return 0 }
        let values = parts.compactMap { $0 }
        guard values.count == parts.count, values.allSatisfy({ $0 >= 0 }) else { return 0 }
        return values.reduce(0) { $0 * 60 + $1 }
    }

    static func parseM3U(_ text: String) -> Parsed {
        var parsed = Parsed()
        var currentName = "导入歌单"
        var currentSongs: [Song] = []
        var pendingInfo: (artist: String, name: String, duration: Int)?

        func flush() {
            guard !currentSongs.isEmpty else { return }
            parsed.playlists.append(CustomPlaylist(name: currentName, songs: currentSongs))
            currentSongs = []
        }

        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("# PLAYLIST:") || line.hasPrefix("#PLAYLIST:") {
                flush()
                currentName = line.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("#EXTINF:") {
                let body = String(line.dropFirst("#EXTINF:".count))
                let parts = body.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                let duration = Int(parts.first ?? "0") ?? 0
                let title = parts.count > 1 ? String(parts[1]) : ""
                let split = title.components(separatedBy: " - ")
                if split.count >= 2 {
                    pendingInfo = (split.dropLast().joined(separator: " - "), split.last ?? "", duration)
                } else {
                    pendingInfo = ("", title, duration)
                }
            } else if !line.hasPrefix("#") {
                let id = line
                let info = pendingInfo
                let song: Song
                if let info, !info.name.isEmpty {
                    song = Song(id: id, source: id.contains(":") ? id.components(separatedBy: ":").first ?? "local" : "local",
                                nativeID: id.contains(":") ? id.components(separatedBy: ":").last ?? "" : "",
                                name: info.name, artist: info.artist, durationMS: info.duration * 1000,
                                localPath: id.hasPrefix("/") ? id : nil)
                } else {
                    song = Song(id: id, source: "local", nativeID: "", name: (id as NSString).lastPathComponent,
                                localPath: id.hasPrefix("/") ? id : nil)
                }
                currentSongs.append(song)
                pendingInfo = nil
            }
        }
        flush()
        if parsed.playlists.isEmpty { parsed.warnings.append("M3U 里没有找到歌曲") }
        return parsed
    }
}

enum TransferError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): return value }
    }
}

struct PlaylistTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .m3uPlaylist, .plainText] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw TransferError.message("文件为空")
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

extension UTType {
    /// iOS 没有内置 m3u 类型，用扩展名动态声明。
    static let m3uPlaylist = UTType(filenameExtension: "m3u") ?? .plainText
}
