import Foundation
import Combine
import CryptoKit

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
/// 本地文件的线索。`hash` 是首尾各 64KB + 大小的 SHA-256，和 key 去掉 `local:sha256:` 一致。
/// 不放路径：路径只在那台设备上有意义。
struct SyncLocalRef: Codable, Hashable {
    var hash: String = ""
    var fileName: String = ""
    var fileSize: Int64 = 0
    var device: String = ""

    var isEmpty: Bool { hash.isEmpty && fileName.isEmpty && fileSize <= 0 && device.isEmpty }
}

/// 云端副本的位置：provider 是 `webdav` / `netease_cloud` / `qq_cloud`。
/// 只记位置，不记播放地址与账号；另一台设备用自己登录的账号去取。
struct SyncRemoteRef: Codable, Hashable {
    var provider: String
    var id: String
    var playableId: String = ""
    var status: String = "ready"
    var uploadedAt: String = ""
}

/// 匹配结果：只记平台和 ID，另一台设备按它现取封面和歌词。
/// 用户点「不匹配」也要同步（`method = none`），否则别的设备快照里的旧匹配会被合并“复活”。
struct SyncMatchRef: Codable, Hashable {
    static let rejected = "none"
    static let manual = "manual"
    static let tag = "tag"

    var provider: String
    var id: String
    var confidence: Float = 0
    var method: String = ""
    var matchedAt: String = ""

    var isRejected: Bool { method == Self.rejected }
}

struct SyncTrackDTO: Codable, Hashable {
    var key: String
    var provider: String
    var id: String
    var title: String
    var artist: String
    var album: String
    var durationSec: Int
    var cover: String
    /// Subsonic 的 coverArt / mbid / isrc 等；其它源为空，不写进文件。
    var extra: [String: String]? = nil
    var ext: String? = nil
    var local: SyncLocalRef? = nil
    var remote: SyncRemoteRef? = nil
    var match: SyncMatchRef? = nil

    private enum CodingKeys: String, CodingKey {
        case key, provider, id, title, artist, album, durationSec, cover
        case extra, ext, local, remote, match
    }

    init(_ song: Song, local: SyncLocalRef? = nil, remote: SyncRemoteRef? = nil, match: SyncMatchRef? = nil) {
        key = song.key
        provider = song.source
        id = song.nativeID
        title = song.name
        artist = song.artist
        album = song.album
        durationSec = max(0, song.durationMS / 1000)
        cover = song.cover
        self.extra = song.extra.isEmpty ? nil : song.extra
        self.ext = song.ext.isEmpty ? nil : song.ext
        self.local = local
        self.remote = remote
        self.match = match
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decode(String.self, forKey: .key)) ?? ""
        provider = (try? c.decode(String.self, forKey: .provider)) ?? ""
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        album = (try? c.decode(String.self, forKey: .album)) ?? ""
        durationSec = (try? c.decode(Int.self, forKey: .durationSec)) ?? 0
        cover = (try? c.decode(String.self, forKey: .cover)) ?? ""
        extra = try? c.decodeIfPresent([String: String].self, forKey: .extra)
        ext = try? c.decodeIfPresent(String.self, forKey: .ext)
        local = try? c.decodeIfPresent(SyncLocalRef.self, forKey: .local)
        remote = try? c.decodeIfPresent(SyncRemoteRef.self, forKey: .remote)
        match = try? c.decodeIfPresent(SyncMatchRef.self, forKey: .match)
        if key.isEmpty, !provider.isEmpty, !id.isEmpty { key = provider + ":" + id }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(provider, forKey: .provider)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(artist, forKey: .artist)
        try c.encode(album, forKey: .album)
        try c.encode(durationSec, forKey: .durationSec)
        try c.encode(cover, forKey: .cover)
        try c.encodeIfPresent(extra, forKey: .extra)
        try c.encodeIfPresent(ext, forKey: .ext)
        try c.encodeIfPresent(local, forKey: .local)
        try c.encodeIfPresent(remote, forKey: .remote)
        try c.encodeIfPresent(match, forKey: .match)
    }

    var song: Song {
        var item = Song(id: key, source: provider, nativeID: id, name: title, artist: artist,
                        album: album, cover: cover, durationMS: durationSec * 1000)
        if let extra { item.extra = extra }
        if let ext { item.ext = ext }
        return item
    }

    /// 合并时是否该被另一份覆盖：用户手选/拒绝的匹配优先，其次是时间更新的。
    func newerMatch(than other: SyncMatchRef?) -> Bool {
        guard let match else { return false }
        guard let other else { return true }
        if match.isRejected != other.isRejected { return match.isRejected }
        if (match.method == SyncMatchRef.manual) != (other.method == SyncMatchRef.manual) {
            return match.method == SyncMatchRef.manual
        }
        return Self.date(match.matchedAt) >= Self.date(other.matchedAt)
    }

    static func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value) ?? Date(timeIntervalSince1970: 0)
    }
}

/// 平台歌单绑定；刷新时间是每台设备自己的节流，不进同步文件。
struct SyncLinkDTO: Codable, Hashable {
    var provider: String
    var id: String
    var cover: String = ""
    /// 上游只有歌单；iOS 端多了榜单绑定，同步时带上，旧端会忽略。
    var kind: String = "playlist"
    var bound: Bool { !provider.isEmpty && !id.isEmpty }
}

/// 平台账号 Cookie 的同步条目；`deletedAt` 非空表示退出登录的墓碑。
struct SyncCookieDTO: Codable, Hashable {
    var provider: String
    var value: String = ""
    var updatedAt: String
    var deletedAt: String? = nil

    func changeDate() -> Date {
        let formatter = ISO8601DateFormatter()
        return max(formatter.date(from: updatedAt) ?? Date(timeIntervalSince1970: 0),
                   formatter.date(from: deletedAt ?? "") ?? Date(timeIntervalSince1970: 0))
    }
}

/// 洛雪自定义音源。脚本正文一起同步：本机导入的脚本没有地址，丢了只能重新导入。
struct SyncLxSourceDTO: Codable, Hashable {
    var id: String
    var name: String = ""
    var description: String = ""
    var version: String = ""
    var author: String = ""
    var homepage: String = ""
    var sourceUrl: String = ""
    var scriptHash: String = ""
    var script: String = ""
    var enabled: Bool = true
    var position: Int = 0
    var updatedAt: String
    var deletedAt: String? = nil

    func changeDate() -> Date {
        let formatter = ISO8601DateFormatter()
        return max(formatter.date(from: updatedAt) ?? Date(timeIntervalSince1970: 0),
                   formatter.date(from: deletedAt ?? "") ?? Date(timeIntervalSince1970: 0))
    }
}

struct SyncPlaylistDTO: Codable, Hashable {
    var id: String
    var name: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String? = nil
    var tracks: [SyncTrackDTO]
    /// 绑定的平台歌单（v3 起随歌单同步），nil 表示没绑定。
    var link: SyncLinkDTO? = nil

    private enum CodingKeys: String, CodingKey {
        case id, name, createdAt, updatedAt, deletedAt, tracks, link
    }

    init(id: String, name: String, createdAt: String, updatedAt: String,
         deletedAt: String? = nil, tracks: [SyncTrackDTO], link: SyncLinkDTO? = nil) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.tracks = tracks
        self.link = link
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        createdAt = (try? c.decode(String.self, forKey: .createdAt)) ?? ""
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? ""
        deletedAt = try? c.decodeIfPresent(String.self, forKey: .deletedAt)
        tracks = (try? c.decode([SyncTrackDTO].self, forKey: .tracks)) ?? []
        link = try? c.decodeIfPresent(SyncLinkDTO.self, forKey: .link)
    }
}

struct SyncFavoriteDTO: Codable, Hashable {
    var key: String
    var addedAt: String
    /// 上游 v3 的取消收藏墓碑：`deletedAt` 非空表示这条是“删除记录”，不是收藏。
    var deletedAt: String? = nil
    var track: SyncTrackDTO? = nil

    var song: Song? { track?.song }

    private enum CodingKeys: String, CodingKey {
        case key, addedAt, deletedAt, track
    }

    init(key: String, addedAt: String, deletedAt: String? = nil, track: SyncTrackDTO? = nil) {
        self.key = key
        self.addedAt = addedAt
        self.deletedAt = deletedAt
        self.track = track
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decode(String.self, forKey: .key)) ?? ""
        addedAt = (try? c.decode(String.self, forKey: .addedAt)) ?? ""
        deletedAt = try? c.decodeIfPresent(String.self, forKey: .deletedAt)
        track = try? c.decodeIfPresent(SyncTrackDTO.self, forKey: .track)
    }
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
    /// 平台账号 Cookie（含退出登录墓碑）。写入 Keychain 是本机的事，文件里是明文，方便换机。
    var cookies: [SyncCookieDTO] = []
    /// 洛雪自定义音源，连脚本正文一起同步。
    var lxSources: [SyncLxSourceDTO] = []
    /// 汽水的整套登录设备身份；老文件没有这一项（nil），本机保持自己那份。
    var sodaIdentity: SodaIdentity? = nil
    /// 网易云播放上报的设备号；和 Cookie 是同一套凭据。
    var neteaseIdentity: NeteaseIdentity? = nil

    private enum CodingKeys: String, CodingKey {
        case schema, version, deviceId, updatedAt, playlists, favorites, favoriteTombstones, playlistTombstones
        case cookies, lxSources, sodaIdentity, neteaseIdentity
    }

    init() {}

    init(updatedAt: String, playlists: [SyncPlaylistDTO], favorites: [SyncFavoriteDTO],
         favoriteTombstones: [String: String] = [:], playlistTombstones: [String: String] = [:],
         cookies: [SyncCookieDTO] = [], lxSources: [SyncLxSourceDTO] = [],
         sodaIdentity: SodaIdentity? = nil, neteaseIdentity: NeteaseIdentity? = nil) {
        self.updatedAt = updatedAt
        self.playlists = playlists
        self.favorites = favorites
        self.favoriteTombstones = favoriteTombstones
        self.playlistTombstones = playlistTombstones
        self.cookies = cookies
        self.lxSources = lxSources
        self.sodaIdentity = sodaIdentity
        self.neteaseIdentity = neteaseIdentity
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
        cookies = (try? c.decode([SyncCookieDTO].self, forKey: .cookies)) ?? []
        lxSources = (try? c.decode([SyncLxSourceDTO].self, forKey: .lxSources)) ?? []
        sodaIdentity = try? c.decodeIfPresent(SodaIdentity.self, forKey: .sodaIdentity)
        neteaseIdentity = try? c.decodeIfPresent(NeteaseIdentity.self, forKey: .neteaseIdentity)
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
    /// 是否把平台 Cookie、洛雪脚本和设备身份一起写进同步文件（与上游 v3 一致，默认开）。
    @Published var syncCredentials: Bool {
        didSet { UserDefaults.standard.set(syncCredentials, forKey: Keys.syncCredentials) }
    }
    /// 上次合并时「只存在于其它设备」的本地歌数量。
    @Published private(set) var skippedLocalCount = 0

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
        static let syncCredentials = "myMusic.sync.credentials"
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
        syncCredentials = defaults.object(forKey: Keys.syncCredentials) as? Bool ?? true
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
                    skippedLocalCount = library.adoptLocalTracks(merged)
                    try await writeRemote(merged)
                    var text = "已合并：\(merged.playlists.count) 个歌单、\(merged.favorites.count) 首喜欢"
                    if skippedLocalCount > 0 { text += "，\(skippedLocalCount) 首本地歌只在其它设备上" }
                    if !merged.cookies.isEmpty { text += "，\(merged.cookies.count) 个平台登录态" }
                    status = .success(text)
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

    // MARK: - 凭据回写

    /// 把同步文件里的平台 Cookie、洛雪脚本和设备身份落回本机。
    /// Cookie 进 Keychain、脚本进 Application Support；本机时间更新的那份不会被覆盖。
    @MainActor
    func applyCredentials(_ snapshot: LibrarySyncSnapshot) {
        let defaults = UserDefaults.standard
        let formatter = ISO8601DateFormatter()
        for cookie in snapshot.cookies where !cookie.provider.isEmpty {
            let id = SourceCatalog.canonical(cookie.provider)
            let updated = formatter.date(from: cookie.updatedAt) ?? Date(timeIntervalSince1970: 0)
            let deleted = cookie.deletedAt.flatMap { formatter.date(from: $0) }
            if let deleted, deleted > updated {
                SecretStore.remove(key: "cookie-\(id)", defaultsKey: "myMusic.cookie.\(id)")
                defaults.set(cookie.deletedAt, forKey: "myMusic.cookie.deleted.\(id)")
                defaults.removeObject(forKey: "myMusic.cookie.stamp.\(id)")
            } else if !cookie.value.isEmpty {
                let local = (defaults.string(forKey: "myMusic.cookie.stamp.\(id)").flatMap { formatter.date(from: $0) })
                    ?? defaults.object(forKey: "myMusic.cookie.\(id)").map { _ in Date(timeIntervalSince1970: 0) }
                if local == nil || local! <= updated {
                    SecretStore.set(cookie.value, for: "cookie-\(id)")
                    defaults.set(cookie.updatedAt, forKey: "myMusic.cookie.stamp.\(id)")
                    defaults.removeObject(forKey: "myMusic.cookie.deleted.\(id)")
                }
            }
        }

        var scripts: [LXJSScript] = []
        for source in snapshot.lxSources where !source.script.isEmpty && source.deletedAt == nil {
            var item = LXJSScript(id: source.id, name: source.name, script: source.script,
                                  sourceURL: source.sourceUrl.isEmpty ? nil : source.sourceUrl,
                                  enabled: source.enabled)
            item.summary = source.description
            item.version = source.version
            item.author = source.author
            if let date = formatter.date(from: source.updatedAt) { item.importedAt = date }
            scripts.append(item)
        }
        if !scripts.isEmpty {
            LXJSSourceStore.shared.applySynced(scripts)
        }
        for source in snapshot.lxSources where source.deletedAt != nil {
            let tomb = LXJSSourceStore.tombstones[source.id]
            let remoteDeleted = formatter.date(from: source.deletedAt ?? "") ?? Date(timeIntervalSince1970: 0)
            let localTomb = tomb.flatMap { formatter.date(from: $0) } ?? Date(timeIntervalSince1970: 0)
            if remoteDeleted >= localTomb {
                LXJSSourceStore.shared.remove(source.id)
            }
        }

        DeviceIdentityStore.shared.apply(soda: snapshot.sodaIdentity, netease: snapshot.neteaseIdentity)

        // Cookie 与身份改动后，聚合搜索/换源要重新读凭据。
        NotificationCenter.default.post(name: .libraryCredentialsDidChange, object: nil)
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
        let deviceName = SyncDeviceName.current
        let lx = LXJSSourceStore.shared.scripts
        return LibrarySyncSnapshot(
            updatedAt: now,
            playlists: library.playlists.map { playlist in
                SyncPlaylistDTO(id: playlist.id.uuidString, name: playlist.name,
                                createdAt: ISO8601DateFormatter().string(from: playlist.createdAt),
                                updatedAt: stamp(meta.playlistDates[playlist.id.uuidString]),
                                tracks: playlist.songs.map { trackDTO($0, deviceName: deviceName) },
                                link: playlist.link.map {
                                    SyncLinkDTO(provider: $0.provider, id: $0.id, cover: $0.cover, kind: $0.kind)
                                })
            } + meta.playlistTombstones.map { name, value in
                SyncPlaylistDTO(id: LegacyTombstoneID.playlist(name), name: name,
                                createdAt: stamp(value), updatedAt: stamp(value),
                                deletedAt: stamp(value), tracks: [])
            },
            favorites: library.liked.map {
                SyncFavoriteDTO(key: $0.key, addedAt: stamp(meta.favoriteDates[$0.key]),
                                track: trackDTO($0, deviceName: deviceName))
            } + meta.favoriteTombstones.map { key, value in
                SyncFavoriteDTO(key: key, addedAt: stamp(value), deletedAt: stamp(value))
            },
            favoriteTombstones: meta.favoriteTombstones.mapValues { stamp($0) },
            playlistTombstones: meta.playlistTombstones.mapValues { stamp($0) },
            cookies: syncCredentials ? cookieDTOs() : [],
            lxSources: syncCredentials ? lx.enumerated().map { index, item in
                SyncLxSourceDTO(id: item.id, name: item.name, description: item.summary,
                                version: item.version, author: item.author,
                                sourceUrl: item.sourceURL ?? "", script: item.script,
                                enabled: item.enabled, position: index,
                                updatedAt: ISO8601DateFormatter().string(from: item.importedAt))
            } : [],
            sodaIdentity: syncCredentials ? DeviceIdentityStore.shared.soda : nil,
            neteaseIdentity: syncCredentials ? DeviceIdentityStore.shared.netease : nil
        )
    }

    /// 一首歌的同步条目：本地歌补文件线索、云端副本与匹配；平台歌原样。
    @MainActor
    private func trackDTO(_ song: Song, deviceName: String) -> SyncTrackDTO {
        var local: SyncLocalRef? = nil
        var remote: SyncRemoteRef? = nil
        var match: SyncMatchRef? = nil
        var key = song.key
        if let path = song.localPath {
            if let signature = LocalSignatureCache.shared.signature(for: path) {
                key = LocalFileSignature.key(hash: signature.hash)
                local = SyncLocalRef(hash: signature.hash,
                                     fileName: URL(fileURLWithPath: path).lastPathComponent,
                                     fileSize: signature.size, device: deviceName)
            } else {
                key = "local:" + path
                local = SyncLocalRef(hash: "", fileName: URL(fileURLWithPath: path).lastPathComponent,
                                     fileSize: Int64(song.size), device: deviceName)
            }
            let cloud = CloudUploadStore.shared
            if let name = cloud.uploaded[song.id] {
                remote = SyncRemoteRef(provider: "webdav", id: name,
                                       status: "ready", uploadedAt: ISO8601DateFormatter().string(from: Date()))
            } else if let name = cloud.neteaseUploaded[song.id] {
                remote = SyncRemoteRef(provider: "netease_cloud", id: name,
                                       status: "ready", uploadedAt: ISO8601DateFormatter().string(from: Date()))
            }
            if let matched = LocalMatchStore.shared.matches[song.id] {
                match = SyncMatchRef(provider: matched.source, id: matched.nativeID, confidence: 1,
                                     method: SyncMatchRef.manual,
                                     matchedAt: ISO8601DateFormatter().string(from: Date()))
            }
        }
        var dto = SyncTrackDTO(song, local: local, remote: remote, match: match)
        dto.key = key
        return dto
    }

    /// 本机各平台 Cookie：从 Keychain 读，时间戳与退出登录墓碑从 UserDefaults 读。
    private func cookieDTOs() -> [SyncCookieDTO] {
        let defaults = UserDefaults.standard
        var result: [SyncCookieDTO] = []
        for descriptor in SourceCatalog.all {
            let id = descriptor.id
            guard id != "local" else { continue }
            let cookie = SecretStore.migrate(key: "cookie-\(id)", from: "myMusic.cookie.\(id)") ?? ""
            let stamp = defaults.string(forKey: "myMusic.cookie.stamp.\(id)") ?? ""
            let deleted = defaults.string(forKey: "myMusic.cookie.deleted.\(id)")
            if cookie.isEmpty, deleted == nil { continue }
            result.append(SyncCookieDTO(provider: id,
                                        value: deleted == nil ? cookie : "",
                                        updatedAt: stamp.isEmpty ? ISO8601DateFormatter().string(from: Date()) : stamp,
                                        deletedAt: deleted))
        }
        return result
    }

    private func merge(_ incomingRemote: LibrarySyncSnapshot, with incomingLocal: LibrarySyncSnapshot) -> LibrarySyncSnapshot {
        let parse: (String) -> Date = { value in
            ISO8601DateFormatter().date(from: value) ?? Date(timeIntervalSince1970: 0)
        }
        // 上游 v3 把墓碑写成 favorites/playlists 里 deletedAt 非空的条目；
        // 先统一转成本机的墓碑字典，后面的合并只处理“活”的条目。
        var remote = incomingRemote
        var local = incomingLocal
        for item in remote.favorites where item.deletedAt != nil {
            guard let deletedAt = item.deletedAt else { continue }
            let existing = remote.favoriteTombstones[item.key].flatMap { ISO8601DateFormatter().date(from: $0) }
                ?? Date(timeIntervalSince1970: 0)
            let incoming = ISO8601DateFormatter().date(from: deletedAt) ?? Date(timeIntervalSince1970: 0)
            if incoming >= existing { remote.favoriteTombstones[item.key] = deletedAt }
        }
        remote.favorites.removeAll { $0.deletedAt != nil }
        for item in local.favorites where item.deletedAt != nil {
            if let deletedAt = item.deletedAt { local.favoriteTombstones[item.key] = deletedAt }
        }
        local.favorites.removeAll { $0.deletedAt != nil }
        for item in remote.playlists where item.deletedAt != nil {
            if let deletedAt = item.deletedAt { remote.playlistTombstones[item.name] = deletedAt }
        }
        remote.playlists.removeAll { $0.deletedAt != nil }
        for item in local.playlists where item.deletedAt != nil {
            if let deletedAt = item.deletedAt { local.playlistTombstones[item.name] = deletedAt }
        }
        local.playlists.removeAll { $0.deletedAt != nil }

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
                var indexByKey: [String: Int] = [:]
                for (index, track) in existing.tracks.enumerated() where indexByKey[track.key] == nil {
                    indexByKey[track.key] = index
                }
                for track in playlist.tracks {
                    if let index = indexByKey[track.key] {
                        existing.tracks[index] = mergeTrack(existing.tracks[index], track)
                    } else {
                        indexByKey[track.key] = existing.tracks.count
                        existing.tracks.append(track)
                    }
                }
                // 绑定信息两边都有时按歌单更新时间取新的；只有一边有就沿用有的那份。
                let remoteUpdated = parse(existing.updatedAt)
                let localUpdated = parse(playlist.updatedAt)
                if let link = playlist.link, existing.link == nil || localUpdated >= remoteUpdated {
                    existing.link = link
                }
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

        // Cookie：同一平台按 updatedAt / deletedAt 取较新的；一边从来没登录就不算冲突。
        var cookies: [String: SyncCookieDTO] = [:]
        for cookie in remote.cookies { cookies[cookie.provider] = cookie }
        for cookie in local.cookies {
            if let existing = cookies[cookie.provider] {
                if cookie.changeDate() >= existing.changeDate() { cookies[cookie.provider] = cookie }
            } else {
                cookies[cookie.provider] = cookie
            }
        }

        // 洛雪脚本：按 id 取较新，带 deletedAt 的墓碑同样生效。
        var lxSources: [String: SyncLxSourceDTO] = [:]
        for source in remote.lxSources { lxSources[source.id] = source }
        for source in local.lxSources {
            if let existing = lxSources[source.id] {
                if source.changeDate() >= existing.changeDate() { lxSources[source.id] = source }
            } else {
                lxSources[source.id] = source
            }
        }
        let lxAlive = lxSources.values.filter { $0.deletedAt == nil }
            .sorted { $0.position < $1.position }
        var lxOrdered = Array(lxAlive.prefix(60))
        for index in lxOrdered.indices { lxOrdered[index].position = index }

        // 设备身份：都不是本机生成，取较新的那份；没有就不写（让本机保持自己那份）。
        let soda = newerIdentity(remote.sodaIdentity, local.sodaIdentity, date: { $0.updatedAt })
        let netease = newerIdentity(remote.neteaseIdentity, local.neteaseIdentity, date: { $0.updatedAt })

        return LibrarySyncSnapshot(
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            playlists: playlistsByName.values.sorted { $0.name < $1.name },
            favorites: favorites.values.sorted { $0.addedAt > $1.addedAt },
            favoriteTombstones: favoriteTombstones,
            playlistTombstones: playlistTombstones,
            cookies: cookies.values.sorted { $0.provider < $1.provider },
            lxSources: lxOrdered,
            sodaIdentity: soda,
            neteaseIdentity: netease
        )
    }

    /// 同一首歌在两份快照里：曲目信息取一边有的，线索按优先级合并。
    private func mergeTrack(_ lhs: SyncTrackDTO, _ rhs: SyncTrackDTO) -> SyncTrackDTO {
        var result = lhs
        if result.title.isEmpty { result.title = rhs.title }
        if result.artist.isEmpty { result.artist = rhs.artist }
        if result.album.isEmpty { result.album = rhs.album }
        if result.cover.isEmpty { result.cover = rhs.cover }
        if result.durationSec == 0 { result.durationSec = rhs.durationSec }
        if result.extra == nil { result.extra = rhs.extra }
        if result.ext == nil { result.ext = rhs.ext }
        if result.provider.isEmpty { result.provider = rhs.provider }
        if result.id.isEmpty { result.id = rhs.id }
        if result.local == nil || result.local?.isEmpty == true { result.local = rhs.local ?? result.local }
        if result.remote == nil { result.remote = rhs.remote }
        if rhs.newerMatch(than: result.match) { result.match = rhs.match }
        return result
    }

    private func newerIdentity<T: Equatable>(_ lhs: T?, _ rhs: T?, date: (T) -> String) -> T? {
        guard let rhs else { return lhs }
        guard let lhs else { return rhs }
        let formatter = ISO8601DateFormatter()
        let left = formatter.date(from: date(lhs)) ?? Date(timeIntervalSince1970: 0)
        let right = formatter.date(from: date(rhs)) ?? Date(timeIntervalSince1970: 0)
        return left >= right ? lhs : rhs
    }

}

enum SyncError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

extension LibraryStore {
    /// 用同步文件覆盖/合并本机。下载记录不动；没有本地文件的平台歌仍可在线播放。
    /// `local:sha256:` 的歌会先在本机按文件指纹找同一个文件，找到就落回真实路径。
    @MainActor
    func replace(with snapshot: LibrarySyncSnapshot, overwrite: Bool = false) {
        let parse: (String) -> Date = { ISO8601DateFormatter().date(from: $0) ?? Date(timeIntervalSince1970: 0) }

        func resolve(_ track: SyncTrackDTO) -> Song {
            var song = track.song
            guard track.key.hasPrefix("local:sha256:"), let local = track.local else { return song }
            guard let path = LocalSignatureCache.shared.path(forHash: local.hash) else { return song }
            song.localPath = path
            song.id = "local:" + path
            song.source = "local"
            song.nativeID = ""
            if song.ext.isEmpty { song.ext = URL(fileURLWithPath: path).pathExtension }
            return song
        }

        let liked = snapshot.favorites.compactMap { item -> Song? in
            guard item.deletedAt == nil, let track = item.track else { return nil }
            return resolve(track)
        }
        let playlists = snapshot.playlists.map { item in
            CustomPlaylist(id: UUID(uuidString: item.id) ?? UUID(), name: item.name,
                           songs: item.tracks.map(resolve),
                           createdAt: parse(item.createdAt),
                           link: item.link.map {
                               PlaylistLink(provider: $0.provider, id: $0.id, cover: $0.cover, kind: $0.kind)
                           })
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
        Task { @MainActor in LibrarySyncStore.shared.applyCredentials(snapshot) }
    }

    /// 统计合并后「只存在于其它设备」的本地歌，调用方用来提示。
    @MainActor
    func adoptLocalTracks(_ snapshot: LibrarySyncSnapshot) -> Int {
        var missing = 0
        for playlist in snapshot.playlists {
            for track in playlist.tracks where track.key.hasPrefix("local:sha256:") {
                if track.local.flatMap({ LocalSignatureCache.shared.path(forHash: $0.hash) }) == nil {
                    missing += 1
                }
            }
        }
        return missing
    }
}

/// 歌单名没有 UUID，重建墓碑条目时需要一个稳定 id。用名字的 SHA-256 前 32 位拼成 UUID 形式，
/// 同一台设备重建同一个歌单名会得到同一个值。
enum LegacyTombstoneID {
    static func playlist(_ name: String) -> String {
        let digest = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        let chars = Array(digest)
        func slice(_ start: Int, _ length: Int) -> String {
            String(chars[start..<min(chars.count, start + length)])
        }
        return [slice(0, 8), slice(8, 4), slice(12, 4), slice(16, 4), slice(20, 12)].joined(separator: "-")
    }
}
