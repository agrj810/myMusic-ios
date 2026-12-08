import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 播放缓存：把已解析的远程音频落盘，下次直接播放，避免分享地址过期。
/// 用 FNV-1a 生成稳定文件名，不依赖 CryptoKit；超过上限按修改时间做 LRU。
actor PlaybackCache {
    static let shared = PlaybackCache()

    private let fileManager = FileManager.default
    private let limitBytes: Int64 = 512 * 1024 * 1024
    private let maxSingleBytes: Int64 = 300 * 1024 * 1024

    private var directory: URL? {
        guard let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("PlaybackCache", isDirectory: true)
    }

    func cachedFile(for song: Song) -> URL? {
        guard let directory, let name = fileName(for: song) else { return nil }
        let url = directory.appendingPathComponent(name)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    func store(remoteURL: URL, song: Song) async {
        guard remoteURL.scheme == "http" || remoteURL.scheme == "https",
              let directory, let name = fileName(for: song) else { return }
        let destination = directory.appendingPathComponent(name)
        if fileManager.fileExists(atPath: destination.path) { return }

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let (temporary, response) = try await URLSession.shared.download(from: remoteURL)
            defer { try? fileManager.removeItem(at: temporary) }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return }
            if response.expectedContentLength > maxSingleBytes { return }
            let size = (try? fileManager.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber)?.int64Value ?? 0
            if size <= 0 || size > maxSingleBytes { return }
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: temporary, to: destination)
            prune()
        } catch {
            // 缓存是尽力而为，失败不影响播放。
        }
    }

    func sizeBytes() -> Int64 {
        guard let directory,
              let files = try? fileManager.contentsOfDirectory(at: directory,
                                                               includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return files.reduce(into: Int64(0)) { total, url in
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func clear() {
        guard let directory else { return }
        try? fileManager.removeItem(at: directory)
    }

    private func prune() {
        guard let directory,
              let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
              ) else { return }
        var total = files.reduce(Int64(0)) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        guard total > limitBytes else { return }
        let sorted = files.sorted {
            let l = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l < r
        }
        for url in sorted {
            guard total > limitBytes else { break }
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            try? fileManager.removeItem(at: url)
            total -= size
        }
    }

    private func fileName(for song: Song) -> String? {
        guard !song.id.isEmpty else { return nil }
        var hash: UInt64 = 1469598103934665603
        for scalar in song.id.unicodeScalars {
            hash ^= UInt64(scalar.value)
            hash = hash &* 1099511628211
        }
        let ext = song.ext.isEmpty ? "m4a" : song.ext.lowercased()
        return String(format: "%016llx", hash) + "." + ext
    }
}
