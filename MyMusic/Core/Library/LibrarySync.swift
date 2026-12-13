import Foundation
import Combine

enum SyncBackend: String, CaseIterable, Identifiable, Codable {
    case webdav = "WebDAV"
    case gist = "GitHub Gist"
    case gitee = "Gitee"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .webdav: return "externaldrive.connected.to.line.below"
        case .gist: return "chevron.left.forwardslash.chevron.right"
        case .gitee: return "g.circle"
        }
    }
}

/// myMusic v3 同步文件的最小兼容实现：歌单 + 喜欢。
/// 上游的 Gist / Gitee / WebDAV 三种后端都落到同一份 JSON；这里保留同样的字段，
/// 并按后端分别实现读写，切换设备时不需要改文件格式。
struct SyncTrackDTO: Codable, Hashable {
    var key: String
    var provider: String
    var id: String
    var title: String
    var artist: String
    var album: String
    var durationSec: Int
    var cover: String

    init(_ song: Song) {
        key = song.key
        provider = song.source
        id = song.nativeID
        title = song.name
        artist = song.artist
        album = song.album
        durationSec = max(0, song.durationMS / 1000)
        cover = song.cover
    }

    var song: Song {
        Song(id: key, source: provider, nativeID: id, name: title, artist: artist,
             album: album, cover: cover, durationMS: durationSec * 1000)
    }
}

struct SyncPlaylistDTO: Codable, Hashable {
    var id: String
    var name: String
    var createdAt: String
    var updatedAt: String
    var tracks: [SyncTrackDTO]
}

struct SyncFavoriteDTO: Codable, Hashable {
    var key: String
    var addedAt: String
    var track: SyncTrackDTO
}

struct LibrarySyncSnapshot: Codable {
    var schema: String = "mymusic.library"
    var version: Int = 3
    var deviceId: String = LibrarySyncStore.deviceID
    var updatedAt: String = ISO8601DateFormatter().string(from: Date())
    var playlists: [SyncPlaylistDTO] = []
    var favorites: [SyncFavoriteDTO] = []
    /// key -> ISO8601 删除时间。上游 v3 用墓碑避免“旧设备把已删歌单又合回来”。
    var favoriteTombstones: [String: String] = [:]
    var playlistTombstones: [String: String] = [:]

    private enum CodingKeys: String, CodingKey {
        case schema, version, deviceId, updatedAt, playlists, favorites, favoriteTombstones, playlistTombstones
    }

    init() {}

    init(updatedAt: String, playlists: [SyncPlaylistDTO], favorites: [SyncFavoriteDTO],
         favoriteTombstones: [String: String] = [:], playlistTombstones: [String: String] = [:]) {
        self.updatedAt = updatedAt
        self.playlists = playlists
        self.favorites = favorites
        self.favoriteTombstones = favoriteTombstones
        self.playlistTombstones = playlistTombstones
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = (try? c.decode(String.self, forKey: .schema)) ?? "mymusic.library"
        version = (try? c.decode(Int.self, forKey: .version)) ?? 3
        deviceId = (try? c.decode(String.self, forKey: .deviceId)) ?? LibrarySyncStore.deviceID
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? ""
        playlists = (try? c.decode([SyncPlaylistDTO].self, forKey: .playlists)) ?? []
        favorites = (try? c.decode([SyncFavoriteDTO].self, forKey: .favorites)) ?? []
        favoriteTombstones = (try? c.decode([String: String].self, forKey: .favoriteTombstones)) ?? [:]
        playlistTombstones = (try? c.decode([String: String].self, forKey: .playlistTombstones)) ?? [:]
    }
}

final class LibrarySyncStore: ObservableObject {
    static let shared = LibrarySyncStore()
    static let deviceID: String = {
        let key = "myMusic.sync.deviceID"
        if let saved = UserDefaults.standard.string(forKey: key), !saved.isEmpty { return saved }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }()

    enum Status: Equatable {
        case idle
        case working(String)
        case success(String)
        case failure(String)
    }

    @Published private(set) var status: Status = .idle
    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Keys.enabled) }
    }
    @Published var backend: SyncBackend {
        didSet { UserDefaults.standard.set(backend.rawValue, forKey: Keys.backend) }
    }
    @Published var server: String {
        didSet { UserDefaults.standard.set(server, forKey: Keys.server) }
    }
    @Published var username: String {
        didSet { UserDefaults.standard.set(username, forKey: Keys.username) }
    }
    @Published var password: String {
        didSet {
            SecretStore.set(password, for: "sync-password")
            UserDefaults.standard.removeObject(forKey: Keys.password)
        }
    }
    @Published var gistToken: String {
        didSet {
            SecretStore.set(gistToken, for: "sync-gist-token")
            UserDefaults.standard.removeObject(forKey: Keys.gistToken)
        }
    }
    @Published var gistID: String {
        didSet { UserDefaults.standard.set(gistID, forKey: Keys.gistID) }
    }
    @Published var giteeToken: String {
        didSet {
            SecretStore.set(giteeToken, for: "sync-gitee-token")
            UserDefaults.standard.removeObject(forKey: Keys.giteeToken)
        }
    }
    @Published var giteeOwner: String {
        didSet { UserDefaults.standard.set(giteeOwner, forKey: Keys.giteeOwner) }
    }
    @Published var giteeRepo: String {
        didSet { UserDefaults.standard.set(giteeRepo, forKey: Keys.giteeRepo) }
    }
    @Published var giteePath: String {
        didSet { UserDefaults.standard.set(giteePath, forKey: Keys.giteePath) }
    }
    @Published private(set) var lastSnapshotBytes = 0

    private enum Keys {
        static let enabled = "myMusic.sync.enabled"
        static let backend = "myMusic.sync.backend"
        static let server = "myMusic.sync.server"
        static let username = "myMusic.sync.username"
        static let password = "myMusic.sync.password"
        static let gistToken = "myMusic.sync.gist.token"
        static let gistID = "myMusic.sync.gist.id"
        static let giteeToken = "myMusic.sync.gitee.token"
        static let giteeOwner = "myMusic.sync.gitee.owner"
        static let giteeRepo = "myMusic.sync.gitee.repo"
        static let giteePath = "myMusic.sync.gitee.path"
    }

    private init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Keys.enabled)
        backend = SyncBackend(rawValue: defaults.string(forKey: Keys.backend) ?? "") ?? .webdav
        server = defaults.string(forKey: Keys.server) ?? ""
        username = defaults.string(forKey: Keys.username) ?? ""
        password = SecretStore.migrate(key: "sync-password", from: Keys.password) ?? ""
        gistToken = SecretStore.migrate(key: "sync-gist-token", from: Keys.gistToken) ?? ""
        gistID = defaults.string(forKey: Keys.gistID) ?? ""
        giteeToken = SecretStore.migrate(key: "sync-gitee-token", from: Keys.giteeToken) ?? ""
        giteeOwner = defaults.string(forKey: Keys.giteeOwner) ?? ""
        giteeRepo = defaults.string(forKey: Keys.giteeRepo) ?? ""
        giteePath = defaults.string(forKey: Keys.giteePath) ?? "mymusic-library.json"
    }

    var configured: Bool {
        switch backend {
        case .webdav:
            return !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .gist:
            return !gistToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .gitee:
            return !giteeToken.isEmpty && !giteeOwner.isEmpty && !giteeRepo.isEmpty
        }
    }

    var configuredHint: String {
        switch backend {
        case .webdav: return "填写 WebDAV 目录后可用"
        case .gist: return "填写 GitHub Token 后可用，首次上传会自动创建 Gist"
        case .gitee: return "填写 Gitee Token、仓库所有者与仓库名后可用"
        }
    }

    var sizeNotice: String? {
        lastSnapshotBytes > 1_048_576 ? "同步文件 \(String(format: "%.1f", Double(lastSnapshotBytes) / 1_048_576)) MB，超过 1 MB 的 WebDAV 服务可能拒绝上传。" : nil
    }

    private var webdavEndpoint: URL? {
        var raw = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.hasSuffix("/") { raw += "/" }
        raw = raw.replacingOccurrences(of: "/mymusic-library.json", with: "")
        if !raw.hasSuffix("/") { raw += "/" }
        raw += "mymusic-library.json"
        return URL(string: raw)
    }

    private func webdavRequest(method: String, url: URL, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 25
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if !username.isEmpty || !password.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    @MainActor
    private func sync(library: LibraryStore, direction: SyncDirection = .merge) async {
        guard configured else {
            status = .failure("请先配置 \(backend.rawValue)")
            return
        }
        status = .working("正在通过 \(backend.rawValue) 同步…")
        do {
            switch direction {
            case .upload:
                let snapshot = makeSnapshot(library)
                try await writeRemote(snapshot)
                status = .success("已上传 \(snapshot.playlists.count) 个歌单、\(snapshot.favorites.count) 首喜欢")
            case .download, .merge:
                let remote = try await readRemote()
                if direction == .download {
                    library.replace(with: remote, overwrite: true)
                    status = .success("已用云端覆盖本机")
                } else {
                    let merged = merge(remote, with: makeSnapshot(library))
                    library.replace(with: merged)
                    try await writeRemote(merged)
                    status = .success("已合并：\(merged.playlists.count) 个歌单、\(merged.favorites.count) 首喜欢")
                }
            }
        } catch {
            status = .failure(error.localizedDescription)
        }
    }

    private enum SyncDirection { case upload, download, merge }

    @MainActor
    func upload(library: LibraryStore) async { await sync(library: library, direction: .upload) }
    @MainActor
    func download(library: LibraryStore) async { await sync(library: library, direction: .download) }
    @MainActor
    func merge(library: LibraryStore) async { await sync(library: library, direction: .merge) }

    // MARK: - 读

    private func readRemote() async throws -> LibrarySyncSnapshot {
        switch backend {
        case .webdav:
            guard let url = webdavEndpoint else { throw SyncError.message("请先填写 WebDAV 目录") }
            let (data, response) = try await URLSession.shared.data(for: webdavRequest(method: "GET", url: url))
            guard let http = response as? HTTPURLResponse else { throw SyncError.message("服务器没有返回 HTTP 状态") }
            if http.statusCode == 404 { return LibrarySyncSnapshot() }
            guard (200..<300).contains(http.statusCode) else {
                throw SyncError.message("读取失败（HTTP \(http.statusCode)）")
            }
            return try decodeSnapshot(data)
        case .gist:
            let token = gistToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { throw SyncError.message("请填写 GitHub Token") }
            let id = gistID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { return LibrarySyncSnapshot() }
            var request = URLRequest(url: URL(string: "https://api.github.com/gists/\(id)")!)
            request.timeoutInterval = 25
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("myMusic-iOS", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw SyncError.message("GitHub 没有返回状态") }
            if http.statusCode == 404 { throw SyncError.message("Gist \(id) 不存在，检查 ID 或重新上传创建") }
            guard (200..<300).contains(http.statusCode) else {
                throw SyncError.message("Gist 读取失败（HTTP \(http.statusCode)）")
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let files = root["files"] as? [String: Any] else {
                throw SyncError.message("Gist 返回格式不正确")
            }
            let file = (files["mymusic-library.json"] as? [String: Any])
                ?? (files.values.compactMap { $0 as? [String: Any] }.first)
            guard let content = file?["content"] as? String, !content.isEmpty else {
                throw SyncError.message("Gist 里没有 mymusic-library.json")
            }
            guard let jsonData = content.data(using: .utf8) else { throw SyncError.message("Gist 内容无法解码") }
            return try decodeSnapshot(jsonData)
        case .gitee:
            let path = giteePath.isEmpty ? "mymusic-library.json" : giteePath
            let url = try giteeContentURL(path: path, token: giteeToken)
            var request = URLRequest(url: url)
            request.timeoutInterval = 25
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw SyncError.message("Gitee 没有返回状态") }
            if http.statusCode == 404 { return LibrarySyncSnapshot() }
            guard (200..<300).contains(http.statusCode) else {
                throw SyncError.message("Gitee 读取失败（HTTP \(http.statusCode)）")
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let base64 = root["content"] as? String else {
                throw SyncError.message("Gitee 返回格式不正确")
            }
            let cleaned = base64.replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
            guard let fileData = Data(base64Encoded: cleaned) else {
                throw SyncError.message("Gitee 内容不是合法 Base64")
            }
            return try decodeSnapshot(fileData)
        }
    }

    private func decodeSnapshot(_ data: Data) throws -> LibrarySyncSnapshot {
        do { return try JSONDecoder().decode(LibrarySyncSnapshot.self, from: data) }
        catch { throw SyncError.message("同步文件格式不正确：\(error.localizedDescription)") }
    }

    // MARK: - 写

    private func writeRemote(_ snapshot: LibrarySyncSnapshot) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(snapshot)
        lastSnapshotBytes = data.count
        switch backend {
        case .webdav:
            guard let url = webdavEndpoint else { throw SyncError.message("请先填写 WebDAV 目录") }
            let (_, response) = try await URLSession.shared.data(for: webdavRequest(method: "PUT", url: url, body: data))
            guard let http = response as? HTTPURLResponse else { throw SyncError.message("服务器没有返回 HTTP 状态") }
            guard (200..<300).contains(http.statusCode) else {
                throw SyncError.message("上传失败（HTTP \(http.statusCode)），请确认目录存在且可写")
            }
        case .gist:
            let token = gistToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { throw SyncError.message("请填写 GitHub Token") }
            guard let text = String(data: data, encoding: .utf8) else { throw SyncError.message("同步文件编码失败") }
            let files: [String: Any] = ["mymusic-library.json": ["content": text]]
            let id = gistID.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.isEmpty {
                var request = URLRequest(url: URL(string: "https://api.github.com/gists")!)
                request.httpMethod = "POST"
                request.timeoutInterval = 25
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("myMusic-iOS", forHTTPHeaderField: "User-Agent")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: [
                    "description": "myMusic library", "public": false, "files": files
                ])
                let (responseData, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw SyncError.message("创建 Gist 失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
                }
                guard let root = try JSONSerialization.jsonObject(with: responseData) as? [String: Any],
                      let newID = root["id"] as? String else {
                    throw SyncError.message("GitHub 没有返回 Gist ID")
                }
                gistID = newID
            } else {
                var request = URLRequest(url: URL(string: "https://api.github.com/gists/\(id)")!)
                request.httpMethod = "PATCH"
                request.timeoutInterval = 25
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("myMusic-iOS", forHTTPHeaderField: "User-Agent")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["files": files])
                let (_, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw SyncError.message("更新 Gist 失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
                }
            }
        case .gitee:
            guard !giteeToken.isEmpty, !giteeOwner.isEmpty, !giteeRepo.isEmpty else {
                throw SyncError.message("请填写 Gitee Token、仓库所有者与仓库名")
            }
            let path = giteePath.isEmpty ? "mymusic-library.json" : giteePath
            let existingSHA = try? await giteeSHA(path: path)
            let content = data.base64EncodedString()
            let url = try giteeContentURL(path: path, token: giteeToken)
            var request = URLRequest(url: url)
            request.httpMethod = "PUT"
            request.timeoutInterval = 25
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            var payload: [String: Any] = [
                "access_token": giteeToken,
                "content": content,
                "message": "myMusic library \(ISO8601DateFormatter().string(from: Date()))"
            ]
            if let existingSHA { payload["sha"] = existingSHA }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw SyncError.message("Gitee 上传失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
            }
        }
    }

    private func giteeContentURL(path: String, token: String) throws -> URL {
        let owner = giteeOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = giteeRepo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty, !repo.isEmpty else {
            throw SyncError.message("请填写 Gitee 仓库所有者与仓库名")
        }
        var components = URLComponents(string: "https://gitee.com/api/v5/repos/\(owner)/\(repo)/contents/\(path)")!
        if !token.isEmpty {
            components.queryItems = [URLQueryItem(name: "access_token", value: token)]
        }
        guard let url = components.url else { throw SyncError.message("Gitee 地址不合法") }
        return url
    }

    private func giteeSHA(path: String) async throws -> String? {
        let url = try giteeContentURL(path: path, token: giteeToken)
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["sha"] as? String
    }

    // MARK: - 快照

    @MainActor
    private func makeSnapshot(_ library: LibraryStore) -> LibrarySyncSnapshot {
        let now = ISO8601DateFormatter().string(from: Date())
        let meta = library.syncMeta
        let stamp: (Double?) -> String = { value in
            guard let value else { return now }
            return ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: value))
        }
        return LibrarySyncSnapshot(
            updatedAt: now,
            playlists: library.playlists.map { playlist in
                SyncPlaylistDTO(id: playlist.id.uuidString, name: playlist.name,
                                createdAt: ISO8601DateFormatter().string(from: playlist.createdAt),
                                updatedAt: stamp(meta.playlistDates[playlist.id.uuidString]),
                                tracks: playlist.songs.map(SyncTrackDTO.init))
            },
            favorites: library.liked.map {
                SyncFavoriteDTO(key: $0.key, addedAt: stamp(meta.favoriteDates[$0.key]),
                                track: SyncTrackDTO($0))
            },
            favoriteTombstones: meta.favoriteTombstones.mapValues { stamp($0) },
            playlistTombstones: meta.playlistTombstones.mapValues { stamp($0) }
        )
    }

    private func merge(_ remote: LibrarySyncSnapshot, with local: LibrarySyncSnapshot) -> LibrarySyncSnapshot {
        let parse: (String) -> Date = { value in
            ISO8601DateFormatter().date(from: value) ?? Date(timeIntervalSince1970: 0)
        }

        // 墓碑取两边最新；已经重新喜欢/重建的条目如果晚于墓碑，就保留并清掉墓碑。
        var favoriteTombstones = remote.favoriteTombstones
        var playlistTombstones = remote.playlistTombstones
        for (key, value) in local.favoriteTombstones {
            let remoteDate = parse(favoriteTombstones[key] ?? "")
            let localDate = parse(value)
            if localDate >= remoteDate { favoriteTombstones[key] = value }
        }
        for (key, value) in local.playlistTombstones {
            let remoteDate = parse(playlistTombstones[key] ?? "")
            let localDate = parse(value)
            if localDate >= remoteDate { playlistTombstones[key] = value }
        }

        var favorites: [String: SyncFavoriteDTO] = [:]
        for item in remote.favorites { favorites[item.key] = item }
        for item in local.favorites { favorites[item.key] = item }
        let favoriteTombDates = favoriteTombstones.mapValues(parse)
        for (key, item) in favorites {
            let added = parse(item.addedAt)
            if let deleted = favoriteTombDates[key], deleted > added {
                favorites.removeValue(forKey: key)
            } else {
                favoriteTombstones.removeValue(forKey: key)
            }
        }

        var playlistsByName: [String: SyncPlaylistDTO] = [:]
        for playlist in remote.playlists { playlistsByName[playlist.name] = playlist }
        for playlist in local.playlists {
            if var existing = playlistsByName[playlist.name] {
                var keys = Set(existing.tracks.map(\.key))
                for track in playlist.tracks where !keys.contains(track.key) {
                    existing.tracks.append(track)
                    keys.insert(track.key)
                }
                let remoteUpdated = parse(existing.updatedAt)
                let localUpdated = parse(playlist.updatedAt)
                existing.updatedAt = localUpdated >= remoteUpdated ? playlist.updatedAt : existing.updatedAt
                if parse(playlist.createdAt) < parse(existing.createdAt) { existing.createdAt = playlist.createdAt }
                playlistsByName[playlist.name] = existing
            } else {
                playlistsByName[playlist.name] = playlist
            }
        }
        let playlistTombDates = playlistTombstones.mapValues(parse)
        for (name, playlist) in playlistsByName {
            let updated = parse(playlist.updatedAt)
            if let deleted = playlistTombDates[name], deleted > updated {
                playlistsByName.removeValue(forKey: name)
            } else {
                playlistTombstones.removeValue(forKey: name)
            }
        }

        return LibrarySyncSnapshot(
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            playlists: playlistsByName.values.sorted { $0.name < $1.name },
            favorites: favorites.values.sorted { $0.addedAt > $1.addedAt },
            favoriteTombstones: favoriteTombstones,
            playlistTombstones: playlistTombstones
        )
    }

}

enum SyncError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

extension LibraryStore {
    /// 用同步文件覆盖/合并本机。下载记录不动；没有本地文件的平台歌仍可在线播放。
    func replace(with snapshot: LibrarySyncSnapshot, overwrite: Bool = false) {
        let parse: (String) -> Date = { ISO8601DateFormatter().date(from: $0) ?? Date(timeIntervalSince1970: 0) }
        let liked = snapshot.favorites.map { $0.track.song }
        let playlists = snapshot.playlists.map { item in
            CustomPlaylist(id: UUID(uuidString: item.id) ?? UUID(), name: item.name,
                           songs: item.tracks.map(\.song),
                           createdAt: parse(item.createdAt))
        }
        applySync(
            liked: liked,
            playlists: playlists,
            favoriteDates: snapshot.favorites.reduce(into: [:]) { $0[$1.key] = parse($1.addedAt) },
            playlistDates: snapshot.playlists.reduce(into: [:]) { $0[$1.id] = parse($1.updatedAt) },
            favoriteTombstones: snapshot.favoriteTombstones.mapValues(parse),
            playlistTombstones: snapshot.playlistTombstones.mapValues(parse),
            overwrite: overwrite
        )
    }
}
