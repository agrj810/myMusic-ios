import Foundation
import Combine

/// myMusic v3 同步文件的最小兼容实现：歌单 + 喜欢。
/// 不依赖 Gist / Gitee 的专有协议，先用 WebDAV 把同一份 JSON 放到用户自己的目录里。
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
    @Published var server: String {
        didSet { UserDefaults.standard.set(server, forKey: Keys.server) }
    }
    @Published var username: String {
        didSet { UserDefaults.standard.set(username, forKey: Keys.username) }
    }
    @Published var password: String {
        didSet { UserDefaults.standard.set(password, forKey: Keys.password) }
    }

    private enum Keys {
        static let enabled = "myMusic.sync.enabled"
        static let server = "myMusic.sync.server"
        static let username = "myMusic.sync.username"
        static let password = "myMusic.sync.password"
    }

    private init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Keys.enabled)
        server = defaults.string(forKey: Keys.server) ?? ""
        username = defaults.string(forKey: Keys.username) ?? ""
        password = defaults.string(forKey: Keys.password) ?? ""
    }

    var configured: Bool {
        !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var endpoint: URL? {
        var raw = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.hasSuffix("/") { raw += "/" }
        raw += "mymusic-library.json"
        return URL(string: raw)
    }

    private func request(method: String, url: URL, body: Data? = nil, contentType: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 25
        if let body {
            request.httpBody = body
            request.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        if !username.isEmpty || !password.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    @MainActor
    private func sync(library: LibraryStore, direction: SyncDirection = .merge) async {
        guard configured, let url = endpoint else {
            status = .failure("请先填写 WebDAV 目录")
            return
        }
        status = .working("正在同步…")
        do {
            switch direction {
            case .upload:
                let snapshot = makeSnapshot(library)
                try await put(snapshot, to: url)
                status = .success("已上传 \(snapshot.playlists.count) 个歌单、\(snapshot.favorites.count) 首喜欢")
            case .download, .merge:
                let remote = try await get(from: url)
                if direction == .download {
                    library.replace(with: remote)
                    status = .success("已用云端覆盖本机")
                } else {
                    let merged = merge(remote, with: makeSnapshot(library))
                    library.replace(with: merged)
                    try await put(merged, to: url)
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

    private func get(from url: URL) async throws -> LibrarySyncSnapshot {
        let (data, response) = try await URLSession.shared.data(for: request(method: "GET", url: url))
        guard let http = response as? HTTPURLResponse else { throw SyncError.message("服务器没有返回 HTTP 状态") }
        if http.statusCode == 404 { return LibrarySyncSnapshot() }
        guard (200..<300).contains(http.statusCode) else {
            throw SyncError.message("读取失败（HTTP \(http.statusCode)）")
        }
        do { return try JSONDecoder().decode(LibrarySyncSnapshot.self, from: data) }
        catch { throw SyncError.message("同步文件格式不正确：\(error.localizedDescription)") }
    }

    private func put(_ snapshot: LibrarySyncSnapshot, to url: URL) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(snapshot)
        let (_, response) = try await URLSession.shared.data(for: request(method: "PUT", url: url, body: data))
        guard let http = response as? HTTPURLResponse else { throw SyncError.message("服务器没有返回 HTTP 状态") }
        guard (200..<300).contains(http.statusCode) else {
            throw SyncError.message("上传失败（HTTP \(http.statusCode)），请确认目录存在且可写")
        }
    }

    @MainActor
    private func makeSnapshot(_ library: LibraryStore) -> LibrarySyncSnapshot {
        let now = ISO8601DateFormatter().string(from: Date())
        return LibrarySyncSnapshot(
            updatedAt: now,
            playlists: library.playlists.map { playlist in
                SyncPlaylistDTO(id: playlist.id.uuidString, name: playlist.name,
                                createdAt: ISO8601DateFormatter().string(from: playlist.createdAt),
                                updatedAt: now,
                                tracks: playlist.songs.map(SyncTrackDTO.init))
            },
            favorites: library.liked.map { SyncFavoriteDTO(key: $0.key, addedAt: now, track: SyncTrackDTO($0)) }
        )
    }

    private func merge(_ remote: LibrarySyncSnapshot, with local: LibrarySyncSnapshot) -> LibrarySyncSnapshot {
        var favorites: [String: SyncFavoriteDTO] = [:]
        for item in remote.favorites { favorites[item.key] = item }
        for item in local.favorites { favorites[item.key] = item }

        var playlistsByName: [String: SyncPlaylistDTO] = [:]
        for playlist in remote.playlists { playlistsByName[playlist.name] = playlist }
        for playlist in local.playlists {
            if var existing = playlistsByName[playlist.name] {
                var keys = Set(existing.tracks.map(\.key))
                for track in playlist.tracks where !keys.contains(track.key) {
                    existing.tracks.append(track)
                    keys.insert(track.key)
                }
                existing.updatedAt = ISO8601DateFormatter().string(from: Date())
                playlistsByName[playlist.name] = existing
            } else {
                playlistsByName[playlist.name] = playlist
            }
        }
        return LibrarySyncSnapshot(
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            playlists: playlistsByName.values.sorted { $0.name < $1.name },
            favorites: favorites.values.sorted { $0.addedAt > $1.addedAt }
        )
    }
}

enum SyncError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

extension LibraryStore {
    /// 用同步文件覆盖/合并本机。下载记录不动；没有本地文件的平台歌仍可在线播放。
    func replace(with snapshot: LibrarySyncSnapshot) {
        let liked = snapshot.favorites.map { $0.track.song }
        let playlists = snapshot.playlists.map { item in
            CustomPlaylist(id: UUID(uuidString: item.id) ?? UUID(), name: item.name,
                           songs: item.tracks.map(\.song),
                           createdAt: ISO8601DateFormatter().date(from: item.createdAt) ?? Date())
        }
        mergeFromSync(liked: liked, playlists: playlists)
    }
}
