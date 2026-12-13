import Foundation
import CryptoKit
import UIKit

/// 本地文件的跨设备身份：首尾各 64 KB + 文件大小做 SHA-256。
/// 上游 v3 用它当本地歌的 `local:sha256:<hash>`，路径只在本机有意义，不进同步文件。
enum LocalFileSignature {
    private static let window: UInt64 = 64 * 1024

    static func hash(url: URL) -> (hash: String, size: Int64)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd() else { return nil }
        let size = Int64(fileSize)
        var hasher = SHA256()
        let headLength = Int(min(size, Int64(window)))
        if headLength > 0, let head = try? handle.read(upToCount: headLength) {
            hasher.update(data: head)
        }
        if size > Int64(window) {
            let tailOffset = size > Int64(window) ? size - Int64(window) : 0
            if (try? handle.seek(toOffset: UInt64(tailOffset))) != nil,
               let tail = try? handle.read(upToCount: Int(min(size - tailOffset, Int64(window)))) {
                hasher.update(data: tail)
            }
        }
        var sizeBytes = withUnsafeBytes(of: size.littleEndian) { Data($0) }
        sizeBytes.reverse()
        hasher.update(data: Data(sizeBytes))
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (digest, Int64(size))
    }

    static func key(hash: String) -> String { "local:sha256:" + hash }
}

/// 本机文件签名缓存：路径 → (hash, size, mtime)。文件没变就不重算，避免每次同步都把库全读一遍。
@MainActor
final class LocalSignatureCache {
    static let shared = LocalSignatureCache()

    struct Entry: Codable {
        var hash: String
        var size: Int64
        var mtime: Double
    }

    private var entries: [String: Entry] = [:]
    private let fileURL: URL = LocalLibrary.documents.appendingPathComponent("local-signatures.json")
    private var loaded = false

    private init() {}

    /// 返回本机路径对应的同步用 hash；读不动就返回 nil，这首歌在同步文件里就只留 name/artist。
    func signature(for path: String) -> (hash: String, size: Int64)? {
        loadIfNeeded()
        let url = URL(fileURLWithPath: path)
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        if let entry = entries[path], entry.size == size, abs(entry.mtime - mtime) < 1 {
            return (entry.hash, entry.size)
        }
        guard size > 0, let computed = LocalFileSignature.hash(url: url) else { return nil }
        entries[path] = Entry(hash: computed.hash, size: computed.size, mtime: mtime)
        save()
        return computed
    }

    /// 反向查：某个 hash 在本机上对应哪个文件。合并同步文件时用来把云端本地歌落回本机。
    func path(forHash hash: String) -> String? {
        loadIfNeeded()
        if let match = entries.first(where: { $0.value.hash == hash })?.key,
           FileManager.default.fileExists(atPath: match) {
            return match
        }
        return LocalSignatureIndexScan.path(forHash: hash, entries: entries)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = decoded.filter { FileManager.default.fileExists(atPath: $0.key) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL)
    }
}

/// 兜底：缓存里没有时按现有本地曲库做一次顺序比对（只在合并时用到，成本可接受）。
enum LocalSignatureIndexScan {
    static func path(forHash hash: String, entries: [String: LocalSignatureCache.Entry]) -> String? {
        let candidates = entries.keys.filter { FileManager.default.fileExists(atPath: $0) }
        for path in candidates {
            guard let signature = LocalFileSignature.hash(url: URL(fileURLWithPath: path)) else { continue }
            if signature.hash == hash { return path }
        }
        return nil
    }
}

/// 同步文件里写的“文件所在设备”。先用 `UIDevice.current.name`，用户改过就沿用，避免每次同步都变。
enum SyncDeviceName {
    static var current: String {
        let key = "myMusic.sync.deviceName"
        if let saved = UserDefaults.standard.string(forKey: key), !saved.isEmpty { return saved }
        var name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.lowercased().contains("iphone") && name.count <= 6 { name = "iPhone" }
        UserDefaults.standard.set(name, forKey: key)
        return name
    }
}

extension Notification.Name {
    /// 同步合并写回了 Cookie 或设备身份，凭据缓存需要重读。
    static let libraryCredentialsDidChange = Notification.Name("myMusic.libraryCredentialsDidChange")
}
