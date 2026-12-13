import Foundation
import Combine

/// 本地已下载歌曲的 WebDAV 云端副本。只上传用户自己已经下载/导入的文件，不碰版权判断。
/// 网易云盘、QQ 云盘需要各自的私有上传协议，iOS 版先接通用 WebDAV；其它云端在上传面板里如实标注未接入。
final class CloudUploadStore: ObservableObject {
    static let shared = CloudUploadStore()

    @Published private(set) var uploading: Set<String> = []
    @Published private(set) var uploaded: [String: String] = [:]
    @Published private(set) var neteaseUploaded: [String: String] = [:]
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?

    private let sync = LibrarySyncStore.shared

    private init() {}

    var configured: Bool {
        sync.backend == .webdav && !sync.server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var neteaseConfigured: Bool {
        !(SecretStore.migrate(key: "cookie-netease", from: "myMusic.cookie.netease") ?? "").isEmpty
    }

    var serverDescription: String {
        sync.server.isEmpty ? "先在“音乐库同步”里填写 WebDAV 目录" : sync.server
    }

    func isUploading(_ song: Song) -> Bool { uploading.contains(song.id) }
    func isUploaded(_ song: Song) -> Bool { uploaded[song.id] != nil }
    func isUploadedToNetease(_ song: Song) -> Bool { neteaseUploaded[song.id] != nil }

    @MainActor
    func upload(_ song: Song) async {
        guard configured else {
            lastError = "请先在音乐库同步里选择 WebDAV 并填写目录"
            return
        }
        guard let path = song.localPath, FileManager.default.fileExists(atPath: path) else {
            lastError = "只能上传已经下载到本机的歌曲"
            return
        }
        guard !uploading.contains(song.id) else { return }
        uploading.insert(song.id)
        lastError = nil
        defer { uploading.remove(song.id) }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe])
            let url = try remoteURL(for: song, path: path)
            var request = URLRequest(url: url)
            request.httpMethod = "PUT"
            request.timeoutInterval = 60
            request.httpBody = data
            request.setValue(contentType(for: path), forHTTPHeaderField: "Content-Type")
            if !sync.username.isEmpty || !sync.password.isEmpty {
                let token = Data("\(sync.username):\(sync.password)".utf8).base64EncodedString()
                request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
            }
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw CloudUploadError.message("上传失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
            }
            uploaded[song.id] = url.absoluteString
            lastMessage = "已上传「\(song.name)」到 WebDAV"
        } catch {
            lastError = error.localizedDescription
        }
    }

    @MainActor
    func uploadAll(_ songs: [Song]) async {
        for song in songs where song.localPath != nil {
            await upload(song)
        }
    }

    @MainActor
    func uploadToNetease(_ song: Song) async {
        guard neteaseConfigured else {
            lastError = "请先登录网易云音乐"
            return
        }
        guard let path = song.localPath, FileManager.default.fileExists(atPath: path) else {
            lastError = "只能上传已经下载到本机的歌曲"
            return
        }
        guard !uploading.contains(song.id) else { return }
        uploading.insert(song.id)
        lastError = nil
        defer { uploading.remove(song.id) }
        do {
            let provider = SourceRegistry.shared.provider("netease") as? NeteaseProvider
            guard let provider else { throw CloudUploadError.message("网易云音源未注册") }
            let cookie = SecretStore.migrate(key: "cookie-netease", from: "myMusic.cookie.netease") ?? ""
            let cloudID = try await provider.uploadCloud(
                cookie: cookie,
                fileAt: URL(fileURLWithPath: path),
                title: song.name, artist: song.artist, album: song.album
            )
            neteaseUploaded[song.id] = cloudID
            lastMessage = "已上传「\(song.name)」到网易云盘"
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearStatus() {
        lastMessage = nil
        lastError = nil
    }

    private func remoteURL(for song: Song, path: String) throws -> URL {
        var base = sync.server.trimmingCharacters(in: .whitespacesAndNewlines)
        base = base.replacingOccurrences(of: "/mymusic-library.json", with: "")
        if !base.hasSuffix("/") { base += "/" }
        let ext = (path as NSString).pathExtension.isEmpty ? "mp3" : (path as NSString).pathExtension
        let name = LocalLibrary.safeFileName("\(song.name) - \(song.artist)", ext: ext)
        let folder = "myMusic/"
        let encoded = (folder + name).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? (folder + name)
        guard let url = URL(string: base + encoded) else {
            throw CloudUploadError.message("WebDAV 地址不合法")
        }
        return url
    }

    private func contentType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "m4a", "aac": return "audio/mp4"
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        case "aif", "aiff": return "audio/aiff"
        default: return "audio/mpeg"
        }
    }
}

enum CloudUploadError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return nil
    }
}
