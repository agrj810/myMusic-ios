import Foundation
import AVFoundation
import CryptoKit

/// 云盘上传前的本地快照：复制到临时目录，计算 MD5，并读取标题/歌手/专辑标签。
struct CloudAudioFile {
    let url: URL
    let directory: URL
    let filename: String
    let ext: String
    let stem: String
    let size: Int64
    let md5: String
    let title: String
    let artist: String
    let album: String

    static func prepare(_ source: URL, title: String?, artist: String?, album: String?) async throws -> Self {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("myMusic-cloud-\(UUID().uuidString)", isDirectory: true)
        do {
            let snapshot = try await Task.detached(priority: .userInitiated) { () throws -> (URL, Int64, String) in
                let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
                    throw ProviderError.api("请选择有效的音频文件")
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let copy = directory.appendingPathComponent(source.lastPathComponent)
                try FileManager.default.copyItem(at: source, to: copy)
                let handle = try FileHandle(forReadingFrom: copy)
                defer { try? handle.close() }
                var hash = Insecure.MD5()
                var total: Int64 = 0
                while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                    try Task.checkCancellation()
                    hash.update(data: chunk)
                    total += Int64(chunk.count)
                }
                let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
                return (copy, total, digest)
            }.value
            try Task.checkCancellation()

            let asset = AVURLAsset(url: snapshot.0)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard !tracks.isEmpty else { throw ProviderError.api("文件里没有音轨") }
            var tags: [AVMetadataKey: String] = [:]
            for item in (try? await asset.load(.commonMetadata)) ?? [] {
                if let key = item.commonKey, let value = try? await item.load(.stringValue), !value.isEmpty {
                    tags[key] = value
                }
            }
            let fallback = source.deletingPathExtension().lastPathComponent
            let normalized = fallback.components(separatedBy: .whitespacesAndNewlines)
                .joined().replacingOccurrences(of: ".", with: "_")
            return Self(
                url: snapshot.0,
                directory: directory,
                filename: source.lastPathComponent,
                ext: source.pathExtension.lowercased(),
                stem: normalized.isEmpty ? "music" : normalized,
                size: snapshot.1,
                md5: snapshot.2,
                title: title ?? tags[.commonKeyTitle] ?? fallback,
                artist: artist ?? tags[.commonKeyArtist] ?? "未知歌手",
                album: album ?? tags[.commonKeyAlbumName] ?? "未知专辑"
            )
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
