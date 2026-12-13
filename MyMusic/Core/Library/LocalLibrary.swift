import Foundation
import AVFoundation
import UIKit

/// 本地音乐：扫描 Documents/Music，读取标签与同名 .lrc，封面另存到 Caches 供列表复用。
enum LocalLibrary {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var musicDirectory: URL { documents.appendingPathComponent("Music", isDirectory: true) }
    static var downloadsDirectory: URL { documents.appendingPathComponent("Downloads", isDirectory: true) }
    static var coverDirectory: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LocalCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func ensureDirectories() {
        for url in [musicDirectory, downloadsDirectory] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    static let extensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "caf", "mp4"]

    struct ScanDiff {
        var songs: [Song] = []
        var added: [Song] = []
        var removed: [Song] = []
        var unchangedCount = 0
    }

    /// 扫描并和上一次结果比较，供本地音乐页显示新增/移除。
    static func scanWithDiff(previous: [Song]) -> ScanDiff {
        let current = scan()
        let currentPaths = Set(current.compactMap(\.localPath))
        let previousPaths = Set(previous.compactMap(\.localPath))
        let added = current.filter { path in
            guard let path = path.localPath else { return false }
            return !previousPaths.contains(path)
        }
        let removed = previous.filter { song in
            guard let path = song.localPath else { return false }
            return !currentPaths.contains(path)
        }
        return ScanDiff(songs: current, added: added, removed: removed,
                        unchangedCount: current.count - added.count)
    }

    static func scan() -> [Song] {
        ensureDirectories()
        var songs: [Song] = []
        for directory in [musicDirectory, downloadsDirectory] {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for url in urls where extensions.contains(url.pathExtension.lowercased()) {
                songs.append(makeSong(url: url))
            }
        }
        return songs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func makeSong(url: URL) -> Song {
        let asset = AVURLAsset(url: url)
        let metadata = asset.commonMetadata
        func value(_ key: AVMetadataKey) -> String? {
            metadata.first(where: { $0.commonKey == key })?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let title = value(.commonKeyTitle) ?? url.deletingPathExtension().lastPathComponent
        let artist = value(.commonKeyArtist) ?? ""
        let album = value(.commonKeyAlbumName) ?? ""
        var durationMS = 0
        let seconds = CMTimeGetSeconds(asset.duration)
        if seconds.isFinite, seconds > 0 { durationMS = Int(seconds * 1000) }
        var cover = ""
        if let data = metadata.first(where: { $0.commonKey == AVMetadataKey.commonKeyArtwork })?.dataValue,
           let image = UIImage(data: data) {
            let name = stableHash(url.path) + ".jpg"
            let target = coverDirectory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: target.path),
               let jpeg = image.jpegData(compressionQuality: 0.82) {
                try? jpeg.write(to: target)
            }
            cover = target.path
        }
        return Song(
            id: "local:" + url.path,
            source: "local",
            nativeID: "",
            name: title,
            artist: artist,
            album: album,
            cover: cover,
            durationMS: durationMS,
            fee: 0,
            localPath: url.path
        )
    }

    /// 从“文件”或其它 App 打开的音频复制进 Music，返回落盘目标。
    @discardableResult
    static func importFile(at url: URL) -> URL? {
        ensureDirectories()
        let ext = url.pathExtension
        guard extensions.contains(ext.lowercased()) else { return nil }
        let base = url.deletingPathExtension().lastPathComponent
        var target = musicDirectory.appendingPathComponent(safeFileName(base, ext: ext))
        if FileManager.default.fileExists(atPath: target.path) {
            target = musicDirectory.appendingPathComponent(
                safeFileName("\(base)-\(UUID().uuidString.prefix(6))", ext: ext)
            )
        }
        do {
            try FileManager.default.copyItem(at: url, to: target)
            return target
        } catch {
            return nil
        }
    }

    static func lyric(for song: Song) -> String? {
        guard let path = song.localPath else { return nil }
        let lrcURL = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("lrc")
        return try? String(contentsOf: lrcURL, encoding: .utf8)
    }

    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 5381
        for scalar in text.unicodeScalars {
            hash = (hash &* 33) &+ UInt64(scalar.value)
        }
        return String(hash)
    }

    static func safeFileName(_ name: String, ext: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = name.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "audio" : String(cleaned.prefix(80))
        return "\(base).\(ext.isEmpty ? "mp3" : ext)"
    }
}
