import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MusicAPIError: LocalizedError {
    case badURL
    case http(Int)
    case api(String)
    case unavailable
    case empty

    var errorDescription: String? {
        switch self {
        case .badURL: return "链接无效"
        case .http(let code): return "网络错误（HTTP \(code)）"
        case .api(let message): return message
        case .unavailable: return "该歌曲暂无版权或需要会员"
        case .empty: return "没有找到内容"
        }
    }
}

enum SearchType: Int {
    case song = 1
    case album = 10
    case artist = 100
    case playlist = 1000
}

/// 网易云音乐音源。使用网页版公开接口（与 myMusic 的 `NetEaseProvider` 对齐）：
/// 榜单、歌单、搜索、歌词与播放地址；播放地址只使用接口实际返回的 URL，
/// 接口不返回（VIP / 无版权）时如实提示，不做绕过。
final class NetEaseAPI {
    static let shared = NetEaseAPI()

    private let session: URLSession
    private let userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024,
                                   diskCapacity: 128 * 1024 * 1024,
                                   diskPath: "myMusic-api")
        session = URLSession(configuration: config)
    }

    // MARK: - 榜单

    func topLists() async throws -> [PlaylistItem] {
        let data = try await json("https://music.163.com/api/toplist")
        guard let list = data["list"] as? [[String: Any]] else { throw MusicAPIError.empty }
        return list.compactMap { item in
            guard let rawID = item["id"] as? Int, let name = item["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistItem(
                id: "netease:chart:\(rawID)",
                name: name.trimmingCharacters(in: .whitespaces),
                cover: item["coverImgUrl"] as? String ?? "",
                trackCount: item["trackCount"] as? Int ?? 0,
                playCount: item["playCount"] as? Int ?? 0,
                creator: "网易云音乐",
                intro: item["description"] as? String ?? "",
                updateFrequency: item["updateFrequency"] as? String ?? ""
            )
        }
    }

    // MARK: - 歌单

    /// 旧的 `/api/playlist/detail` 现在会静默截断：无论歌单多少首，只回 10 条 tracks，
    /// 连 trackCount 也一起变成 10。改用 `/api/v6/playlist/detail` 拿完整 trackIds
    /// （tracks 仍只有前 10 首），再用 `/api/song/detail` 批量补齐缺失曲目并按原顺序还原。
    func playlistDetail(id rawID: String) async throws -> (item: PlaylistItem, songs: [Song]) {
        let numeric = rawID.replacingOccurrences(of: "netease:chart:", with: "")
            .replacingOccurrences(of: "netease:pl:", with: "")
            .replacingOccurrences(of: "netease:", with: "")
        let data = try await json("https://music.163.com/api/v6/playlist/detail?id=\(numeric)&n=1000")
        if let code = data["code"] as? Int, code != 200 {
            throw MusicAPIError.api("歌单加载失败（\(code)）")
        }
        guard let result = (data["playlist"] as? [String: Any]) ?? (data["result"] as? [String: Any]) else {
            throw MusicAPIError.empty
        }
        let creator = (result["creator"] as? [String: Any])?["nickname"] as? String ?? "网易云音乐"
        let item = PlaylistItem(
            id: "netease:pl:\(result["id"] as? Int ?? 0)",
            name: result["name"] as? String ?? "歌单",
            cover: result["coverImgUrl"] as? String ?? "",
            trackCount: result["trackCount"] as? Int ?? 0,
            playCount: result["playCount"] as? Int ?? 0,
            creator: creator,
            intro: result["description"] as? String ?? ""
        )
        let tracks = result["tracks"] as? [[String: Any]] ?? []
        let head = tracks.compactMap { parseSong($0) }
        let trackIDs: [Int] = (result["trackIds"] as? [[String: Any]] ?? []).compactMap { row in
            if let value = row["id"] as? Int { return value }
            if let text = row["id"] as? String { return Int(text) }
            return nil
        }
        guard trackIDs.count > head.count else { return (item, head) }
        let complete = await songs(ids: trackIDs)
        return (item, complete.isEmpty ? head : complete)
    }

    /// 按给定顺序批量取歌曲详情；`/api/song/detail` 单次 id 过多会被截断，按 200 一批。
    private func songs(ids: [Int]) async -> [Song] {
        guard !ids.isEmpty else { return [] }
        var byID: [Int: Song] = [:]
        var index = 0
        while index < ids.count {
            let chunk = Array(ids[index..<min(index + 200, ids.count)])
            index += 200
            let list = chunk.map(String.init).joined(separator: ",")
            let url = "https://music.163.com/api/song/detail?ids=%5B\(list)%5D"
            guard let data = try? await json(url) else { continue }
            for dict in data["songs"] as? [[String: Any]] ?? [] {
                guard let song = parseSong(dict), let nativeID = Int(song.nativeID) else { continue }
                byID[nativeID] = song
            }
        }
        return ids.compactMap { byID[$0] }
    }

    // MARK: - 专辑

    /// 网页版 `/api/album` 会触发风控（code=-462），`/api/v1/album/{id}` 仍可公开读取。
    func albumDetail(id rawID: String) async throws -> (summary: AlbumSummary, songs: [Song]) {
        let numeric = rawID.split(separator: ":").last.map(String.init) ?? rawID
        let data = try await json("https://music.163.com/api/v1/album/\(numeric)")
        guard let album = data["album"] as? [String: Any],
              let name = album["name"] as? String, !name.isEmpty else {
            throw MusicAPIError.empty
        }
        let artist = (album["artist"] as? [String: Any])?["name"] as? String
            ?? ((album["artists"] as? [[String: Any]])?.first?["name"] as? String) ?? ""
        var releaseDate = ""
        if let millis = album["publishTime"] as? Int, millis > 0 {
            releaseDate = Self.dateFormatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
        }
        let summary = AlbumSummary(
            id: "netease:album:\(album["id"] as? Int ?? 0)",
            name: name,
            source: "netease",
            cover: album["picUrl"] as? String ?? "",
            artist: artist,
            releaseDate: releaseDate,
            company: album["company"] as? String ?? "",
            intro: album["description"] as? String ?? "",
            trackCount: album["size"] as? Int ?? 0
        )
        let tracks = data["songs"] as? [[String: Any]] ?? []
        return (summary, tracks.compactMap { parseSong($0) })
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    func recommendedPlaylists(limit: Int = 30) async throws -> [PlaylistItem] {
        let data = try await json("https://music.163.com/api/personalized/playlist?limit=\(limit)&total=true")
        guard let list = data["result"] as? [[String: Any]] else { throw MusicAPIError.empty }
        return list.compactMap { item in
            guard let rawID = item["id"] as? Int, let name = item["name"] as? String else { return nil }
            let copywriter = item["copywriter"] as? String ?? ""
            return PlaylistItem(
                id: "netease:pl:\(rawID)",
                name: name,
                cover: item["picUrl"] as? String ?? "",
                trackCount: item["trackCount"] as? Int ?? 0,
                playCount: item["playCount"] as? Int ?? 0,
                creator: copywriter.isEmpty ? "网易云推荐" : copywriter,
                intro: copywriter
            )
        }
    }

    func categories() async throws -> [PlaylistCategory] {
        let data = try await json("https://music.163.com/api/playlist/catalogue")
        guard let sub = data["sub"] as? [[String: Any]] else { throw MusicAPIError.empty }
        return sub.compactMap { entry in
            guard let name = entry["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistCategory(name: name)
        }
    }

    func categoryPlaylists(category: String, offset: Int = 0, limit: Int = 30) async throws -> [PlaylistItem] {
        let encoded = category.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? category
        let data = try await json(
            "https://music.163.com/api/playlist/list?cat=\(encoded)&order=hot&offset=\(offset)&limit=\(limit)"
        )
        guard let list = data["playlists"] as? [[String: Any]] else { throw MusicAPIError.empty }
        return list.compactMap { parsePlaylist($0) }
    }

    // MARK: - 搜索

    func search(keyword: String, type: SearchType, offset: Int = 0, limit: Int = 30) async throws -> SearchResults {
        let query = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let data = try await json(
            "https://music.163.com/api/search/get/web?s=\(query)&type=\(type.rawValue)&offset=\(offset)&limit=\(limit)"
        )
        guard let result = data["result"] as? [String: Any] else { throw MusicAPIError.empty }
        var value = SearchResults()
        switch type {
        case .song:
            value.songs = (result["songs"] as? [[String: Any]] ?? []).compactMap { parseSong($0) }
        case .playlist:
            value.playlists = (result["playlists"] as? [[String: Any]] ?? []).compactMap { parsePlaylist($0) }
        case .album:
            value.albums = (result["albums"] as? [[String: Any]] ?? []).compactMap { album in
                guard let rawID = album["id"] as? Int, let name = album["name"] as? String else { return nil }
                let artist = (album["artist"] as? [String: Any])?["name"] as? String ?? "专辑"
                return AlbumSummary(
                    id: "netease:album:\(rawID)",
                    name: name,
                    source: "netease",
                    cover: album["picUrl"] as? String ?? "",
                    artist: artist,
                    trackCount: album["size"] as? Int ?? 0
                )
            }
        case .artist:
            value.artists = (result["artists"] as? [[String: Any]] ?? []).compactMap { artist in
                guard let rawID = artist["id"] as? Int, let name = artist["name"] as? String else { return nil }
                return PlaylistItem(
                    id: "netease:artist:\(rawID)",
                    name: name,
                    cover: artist["picUrl"] as? String ?? "",
                    trackCount: artist["albumSize"] as? Int ?? 0,
                    playCount: 0,
                    creator: "歌手",
                    intro: (artist["alias"] as? [String])?.joined(separator: " / ") ?? ""
                )
            }
        }
        return value
    }

    // MARK: - 歌词

    func lyrics(for song: Song) async throws -> LyricDoc {
        let id = song.nativeID.isEmpty ? song.id.replacingOccurrences(of: "netease:", with: "") : song.nativeID
        // 带 Cookie 时接口会额外返回 yrc 逐字与 romalrc 罗马音；未登录时 yrc 为空，自动退回 LRC。
        let data = try await json("https://music.163.com/api/song/lyric?id=\(id)&lv=-1&kv=-1&tv=-1&rv=-1&yv=-1")
        let lrc = ((data["lrc"] as? [String: Any])?["lyric"] as? String) ?? ""
        let yrc = ((data["yrc"] as? [String: Any])?["lyric"] as? String) ?? ""
        let translated = ((data["tlyric"] as? [String: Any])?["lyric"] as? String)
        let romaji = ((data["romalrc"] as? [String: Any])?["lyric"] as? String)
        let wordLevel = YRCConverter.convert(yrc)
        let original = wordLevel.isEmpty ? lrc : wordLevel
        guard !original.isEmpty else { throw MusicAPIError.empty }
        return LRCParser.parse(original: original, translation: translated, romaji: romaji)
    }

    // MARK: - 播放地址

    func streamURL(for song: Song, bitrate: Int = 320000) async throws -> URL {
        if let local = song.localPath, FileManager.default.fileExists(atPath: local) {
            return URL(fileURLWithPath: local)
        }
        let id = song.nativeID.isEmpty ? song.id.replacingOccurrences(of: "netease:", with: "") : song.nativeID
        let data = try await json("https://music.163.com/api/song/enhance/player/url?ids=%5B\(id)%5D&br=\(bitrate)")
        guard let entries = data["data"] as? [[String: Any]], let first = entries.first else {
            throw MusicAPIError.unavailable
        }
        if let code = first["code"] as? Int, code != 200 {
            throw MusicAPIError.unavailable
        }
        guard let raw = first["url"] as? String, !raw.isEmpty, let url = URL(string: raw) else {
            throw MusicAPIError.unavailable
        }
        return url
    }

    // MARK: - 解析

    func songDetail(id rawID: String) async throws -> Song {
        let numeric = rawID.replacingOccurrences(of: "netease:", with: "")
        let data = try await json("https://music.163.com/api/song/detail?ids=%5B\(numeric)%5D")
        guard let songs = data["songs"] as? [[String: Any]], let first = songs.first,
              let song = parseSong(first) else { throw MusicAPIError.empty }
        return song
    }

    private func parsePlaylist(_ dict: [String: Any]) -> PlaylistItem? {
        guard let rawID = dict["id"] as? Int, let name = dict["name"] as? String else { return nil }
        let creator = (dict["creator"] as? [String: Any])?["nickname"] as? String ?? "网易云音乐"
        return PlaylistItem(
            id: "netease:pl:\(rawID)",
            name: name,
            cover: dict["coverImgUrl"] as? String ?? "",
            trackCount: dict["trackCount"] as? Int ?? 0,
            playCount: dict["playCount"] as? Int ?? 0,
            creator: creator,
            intro: dict["description"] as? String ?? ""
        )
    }

    /// 兼容旧接口（`artists`/`album`/`duration`）和新接口（`ar`/`al`/`dt`）两种字段。
    private func parseSong(_ dict: [String: Any]) -> Song? {
        let rawID: Int?
        if let intID = dict["id"] as? Int {
            rawID = intID
        } else if let stringID = dict["id"] as? String {
            rawID = Int(stringID)
        } else {
            rawID = nil
        }
        guard let rawID, let name = dict["name"] as? String, !name.isEmpty else { return nil }
        let artists = dict["ar"] as? [[String: Any]] ?? dict["artists"] as? [[String: Any]] ?? []
        let artist = artists.compactMap { $0["name"] as? String }.joined(separator: "、")
        let albumDict = dict["al"] as? [String: Any] ?? dict["album"] as? [String: Any] ?? [:]
        let album = albumDict["name"] as? String ?? ""
        let cover = albumDict["picUrl"] as? String ?? ""
        let duration = dict["dt"] as? Int ?? dict["duration"] as? Int ?? 0
        let fee = dict["fee"] as? Int ?? 0
        return Song(
            id: "netease:\(rawID)",
            source: "netease",
            nativeID: "\(rawID)",
            name: name,
            artist: artist,
            album: album,
            cover: cover,
            durationMS: duration,
            fee: fee
        )
    }

    // MARK: - 请求

    private func json(_ urlString: String) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw MusicAPIError.badURL }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw MusicAPIError.http(http.statusCode)
        }
        guard !data.isEmpty else { throw MusicAPIError.empty }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MusicAPIError.api("接口返回了非 JSON 内容")
        }
        if let code = object["code"] as? Int, code == -462 {
            throw MusicAPIError.api("接口要求安全验证，请稍后重试")
        }
        return object
    }
}
