import Foundation
import Combine
import Network

/// 平台歌单绑定。只记 provider / id / cover；刷新时间与节流各设备自己管，不进同步文件。
struct PlaylistLink: Codable, Hashable {
    var provider: String
    var id: String
    var cover: String = ""
    /// `playlist` 是平台歌单，`toplist` 是平台榜单（部分平台没有公开歌单接口，用榜单兜底绑定）。
    var kind: String = "playlist"
    /// 本机上次从平台刷新的时间（不参与同步）。
    var syncedAt: Date? = nil

    var bound: Bool { !provider.isEmpty && !id.isEmpty }

    init(provider: String, id: String, cover: String = "", kind: String = "playlist",
         syncedAt: Date? = nil) {
        self.provider = provider
        self.id = id
        self.cover = cover
        self.kind = kind
        self.syncedAt = syncedAt
    }

    private enum CodingKeys: String, CodingKey { case provider, id, cover, kind, syncedAt }

    // 旧版歌单文件里没有 `kind`，解码时按歌单处理，不能因为缺字段把整个歌单读丢。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decode(String.self, forKey: .provider)
        id = try container.decode(String.self, forKey: .id)
        cover = (try? container.decodeIfPresent(String.self, forKey: .cover)) ?? ""
        kind = (try? container.decodeIfPresent(String.self, forKey: .kind)) ?? "playlist"
        syncedAt = try? container.decodeIfPresent(Date.self, forKey: .syncedAt)
    }
}

struct CustomPlaylist: Identifiable, Hashable, Codable {
    var id: UUID = UUID()
    var name: String
    var songs: [Song] = []
    var createdAt: Date = Date()
    /// 绑定的平台歌单；nil 表示纯本地歌单（不参与平台刷新）。
    var link: PlaylistLink? = nil
}

private struct LibrarySnapshot: Codable {
    var liked: [Song] = []
    var recent: [Song] = []
    var playlists: [CustomPlaylist] = []
    var downloaded: [Song] = []
}

/// 同步用的时间戳与墓碑，单独存一份，避免改 `library.json` 的旧结构。
struct LibrarySyncMeta: Codable {
    var favoriteDates: [String: Double] = [:]
    var favoriteTombstones: [String: Double] = [:]
    var playlistDates: [String: Double] = [:]
    var playlistTombstones: [String: Double] = [:]
}

enum DownloadStatus: String, Codable, Sendable {
    case queued
    case resolving
    case downloading
    case paused
    case failed
    case cancelled
    case completed

    var label: String {
        switch self {
        case .queued: return "排队中"
        case .resolving: return "解析地址"
        case .downloading: return "下载中"
        case .paused: return "等待 Wi-Fi"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        case .completed: return "已完成"
        }
    }
}

struct DownloadState: Identifiable, Equatable, Sendable {
    var id: String { song.id }
    var song: Song
    var status: DownloadStatus
    var progress: Double = 0
    var receivedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var message: String = ""
    var updatedAt: Date = Date()

    var isActive: Bool {
        status == .queued || status == .resolving || status == .downloading
    }

    var canRetry: Bool {
        status == .failed || status == .cancelled || status == .paused
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var liked: [Song] = []
    @Published private(set) var recent: [Song] = []
    @Published private(set) var playlists: [CustomPlaylist] = []
    @Published private(set) var downloaded: [Song] = []
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var downloadStates: [String: DownloadState] = [:]
    @Published var downloadWiFiOnly: Bool = true {
        didSet {
            UserDefaults.standard.set(downloadWiFiOnly, forKey: Self.downloadWiFiKey)
            if !downloadWiFiOnly { resumePausedDownloads() }
        }
    }

    private static let downloadWiFiKey = "myMusic.download.wifiOnly"
    private var downloadQueue: [Song] = []
    private let downloadCenter = BackgroundDownloadCenter.shared
    private var resolvingDownloads: Set<String> = []
    private let wifiMonitor = NWPathMonitor()
    private var wifiAvailable = false
    private var didStartWifiMonitor = false
    private let maxConcurrentDownloads = 2

    private var snapshotURL: URL {
        LocalLibrary.documents.appendingPathComponent("library.json")
    }
    private var metaURL: URL {
        LocalLibrary.documents.appendingPathComponent("library-sync-meta.json")
    }
    private(set) var syncMeta = LibrarySyncMeta()

    init() {
        if let saved = UserDefaults.standard.object(forKey: Self.downloadWiFiKey) as? Bool {
            downloadWiFiOnly = saved
        }
        load()
        loadMeta()
        startWifiMonitor()
        configureDownloadCenter()
        restoreBackgroundDownloads()
    }

    private func configureDownloadCenter() {
        downloadCenter.onProgress = { [weak self] song, received, expected in
            Task { @MainActor in
                guard let self, self.downloadStates[song.id]?.status == .downloading else { return }
                var state = self.downloadStates[song.id] ?? DownloadState(song: song, status: .downloading)
                state.receivedBytes = max(0, received)
                state.totalBytes = max(0, expected)
                state.progress = expected > 0 ? min(1, Double(received) / Double(expected)) : 0
                state.updatedAt = Date()
                self.downloadStates[song.id] = state
            }
        }
        downloadCenter.onComplete = { [weak self] song, target in
            Task { @MainActor in self?.completeDownload(song: song, target: target) }
        }
        downloadCenter.onFailure = { [weak self] song, message in
            Task { @MainActor in self?.failDownload(song: song, message: message) }
        }
    }

    /// 上次运行留下的后台任务：恢复进度显示并从 resumeData 续传。
    private func restoreBackgroundDownloads() {
        let jobs = downloadCenter.allJobs
        guard !jobs.isEmpty else { return }
        for job in jobs where downloadStates[job.song.id]?.status != .cancelled {
            var state = DownloadState(song: job.song, status: .downloading)
            state.receivedBytes = job.receivedBytes
            state.totalBytes = job.totalBytes
            state.progress = job.totalBytes > 0 ? min(1, Double(job.receivedBytes) / Double(job.totalBytes)) : 0
            state.message = "正在后台下载"
            downloadStates[job.song.id] = state
            downloading.insert(job.song.id)
        }
        downloadCenter.resumePending()
    }

    // MARK: - 喜欢

    func isLiked(_ song: Song) -> Bool { liked.contains(where: { $0.id == song.id }) }

    func toggleLike(_ song: Song) {
        let now = Date().timeIntervalSince1970
        if let index = liked.firstIndex(where: { $0.id == song.id }) {
            liked.remove(at: index)
            syncMeta.favoriteDates[song.key] = nil
            syncMeta.favoriteTombstones[song.key] = now
        } else {
            liked.insert(song, at: 0)
            syncMeta.favoriteDates[song.key] = now
            syncMeta.favoriteTombstones[song.key] = nil
        }
        save()
        saveMeta()
    }

    func favoriteAddedAt(_ song: Song) -> Date {
        let stamp = syncMeta.favoriteDates[song.key]
        return stamp.map { Date(timeIntervalSince1970: $0) } ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: - 最近播放

    func addRecent(_ song: Song) {
        recent.removeAll(where: { $0.id == song.id })
        recent.insert(song, at: 0)
        if recent.count > 100 { recent.removeLast(recent.count - 100) }
        save()
    }

    var todayRecentCount: Int {
        // 只记录顺序，不做时间戳；这里用列表长度近似“今天听过”。
        min(recent.count, 99)
    }

    // MARK: - 自建歌单

    @discardableResult
    func createPlaylist(named name: String) -> UUID {
        let playlist = CustomPlaylist(name: name)
        playlists.append(playlist)
        syncMeta.playlistDates[playlist.id.uuidString] = Date().timeIntervalSince1970
        save()
        saveMeta()
        return playlist.id
    }

    func add(_ songs: [Song], to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        for song in songs where !playlists[index].songs.contains(where: { $0.id == song.id }) {
            playlists[index].songs.append(song)
        }
        syncMeta.playlistDates[playlistID.uuidString] = Date().timeIntervalSince1970
        save()
        saveMeta()
    }

    func remove(_ songID: String, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].songs.removeAll(where: { $0.id == songID })
        syncMeta.playlistDates[playlistID.uuidString] = Date().timeIntervalSince1970
        save()
        saveMeta()
    }

    func rename(_ playlistID: UUID, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].name = name
        syncMeta.playlistDates[playlistID.uuidString] = Date().timeIntervalSince1970
        save()
        saveMeta()
    }

    func deletePlaylist(_ playlistID: UUID) {
        if let removed = playlists.first(where: { $0.id == playlistID }) {
            syncMeta.playlistTombstones[removed.name] = Date().timeIntervalSince1970
        }
        syncMeta.playlistDates[playlistID.uuidString] = nil
        playlists.removeAll(where: { $0.id == playlistID })
        save()
        saveMeta()
    }

    func playlist(_ id: UUID) -> CustomPlaylist? {
        playlists.first(where: { $0.id == id })
    }

    // MARK: - 平台歌单绑定

    /// 绑定一个平台歌单。绑定后可以用「刷新」把平台曲目合并进来，编辑内容不会被冲掉。
    func bind(_ playlistID: UUID, to link: PlaylistLink) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].link = link
        syncMeta.playlistDates[playlistID.uuidString] = Date().timeIntervalSince1970
        save()
        saveMeta()
    }

    func unbind(_ playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].link = nil
        syncMeta.playlistDates[playlistID.uuidString] = Date().timeIntervalSince1970
        save()
        saveMeta()
    }

    /// 把平台曲目并入绑定歌单：按 song.id 去重，已在本地的保留本地版本。
    /// 返回新增数量；`replaced` 为 true 时按「平台为准」重排（本地额外曲目仍保留在末尾）。
    @discardableResult
    func mergePlatformTracks(_ songs: [Song], into playlistID: UUID, replaceOrder: Bool = false) -> Int {
        // 空结果一律当成“这次没读到”，不改歌单、也不刷新 syncedAt。
        // 否则接口风控/登录过期时会把“上次刷新”时间戳往前推，看着像刷新成功。
        guard !songs.isEmpty, let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return 0 }
        var existing = Set(playlists[index].songs.map(\.id))
        var added = 0
        for song in songs where !existing.contains(song.id) {
            playlists[index].songs.append(song)
            existing.insert(song.id)
            added += 1
        }
        if replaceOrder {
            let platform = songs
            let platformKeys = Set(platform.map(\.id))
            let extras = playlists[index].songs.filter { !platformKeys.contains($0.id) }
            playlists[index].songs = platform + extras
        }
        if let link = playlists[index].link {
            var updated = link
            updated.syncedAt = Date()
            playlists[index].link = updated
        }
        syncMeta.playlistDates[playlistID.uuidString] = Date().timeIntervalSince1970
        save()
        saveMeta()
        return added
    }

    // MARK: - 下载

    func isDownloaded(_ song: Song) -> Bool {
        if song.isLocal { return true }
        return downloaded.contains { item in
            item.id == song.id || item.extra["originID"] == song.id
        }
    }

    // MARK: - 下载队列

    var downloadItems: [DownloadState] {
        downloadStates.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func downloadState(for song: Song) -> DownloadState? {
        downloadStates[song.id]
    }

    /// 兼容原来的单首下载入口：统一进入可观察的下载队列。
    func download(_ song: Song) {
        enqueueDownload(song)
    }

    func enqueueDownload(_ song: Song) {
        guard !song.isLocal, !isDownloaded(song) else { return }
        if let existing = downloadStates[song.id] {
            if existing.isActive || existing.status == .completed { return }
        }
        downloadStates[song.id] = DownloadState(song: song, status: .queued)
        if !downloadQueue.contains(where: { $0.id == song.id }) {
            downloadQueue.append(song)
        }
        startWifiMonitor()
        pumpDownloads()
    }

    func cancelDownload(_ song: Song) {
        resolvingDownloads.remove(song.id)
        downloadQueue.removeAll { $0.id == song.id }
        downloadCenter.cancel(songID: song.id)
        downloading.remove(song.id)
        setDownloadState(song: song, status: .cancelled, message: "已取消")
        pumpDownloads()
    }

    func retryDownload(_ song: Song) {
        downloadStates[song.id] = nil
        enqueueDownload(song)
    }

    func clearDownloadHistory() {
        for (id, state) in downloadStates where !state.isActive {
            if state.status == .completed { continue }
            if !downloaded.contains(where: { $0.id == state.song.id }) {
                downloadStates[id] = nil
            }
        }
    }

    private func pumpDownloads() {
        startWifiMonitor()
        guard downloadCenter.activeCount + resolvingDownloads.count < maxConcurrentDownloads else { return }
        while downloadCenter.activeCount + resolvingDownloads.count < maxConcurrentDownloads, !downloadQueue.isEmpty {
            let song = downloadQueue.removeFirst()
            if isDownloaded(song) {
                downloadStates[song.id] = nil
                continue
            }
            if downloadWiFiOnly && !wifiAvailable {
                downloadQueue.insert(song, at: 0)
                setDownloadState(song: song, status: .paused, message: "仅 Wi-Fi 下载，等待网络切换")
                return
            }
            startDownload(song)
        }
    }

    private func startDownload(_ song: Song) {
        resolvingDownloads.insert(song.id)
        downloadStates[song.id] = DownloadState(song: song, status: .resolving)
        downloading.insert(song.id)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resolved = try await PlaybackResolver().resolve(song: song, quality: .high)
                guard let url = URL(string: resolved.stream.url) else { throw ProviderError.badURL }
                guard self.downloadStates[song.id]?.status == .resolving else { return }
                self.beginTransfer(song: song, streamURL: url, ext: resolved.stream.ext)
            } catch {
                self.failDownload(song: song, message: error.localizedDescription)
            }
        }
    }

    private func beginTransfer(song: Song, streamURL: URL, ext: String) {
        resolvingDownloads.remove(song.id)
        downloadStates[song.id] = DownloadState(song: song, status: .downloading, message: "正在下载")
        _ = downloadCenter.start(song: song, url: streamURL, ext: ext)
        pumpDownloads()
    }

    private func completeDownload(song: Song, target: URL) {
        guard downloadStates[song.id]?.status != .cancelled else {
            try? FileManager.default.removeItem(at: target)
            return
        }
        resolvingDownloads.remove(song.id)
        downloading.remove(song.id)
        var local = LocalLibrary.makeSong(url: target)
        local.fee = 0
        local.extra["originID"] = song.id
        local.extra["originSource"] = song.source
        downloaded.removeAll(where: { $0.id == song.id || $0.extra["originID"] == song.id || $0.localPath == local.localPath })
        downloaded.insert(local, at: 0)
        downloadStates[song.id] = DownloadState(song: song, status: .completed, progress: 1,
                                                  message: "已保存到 Documents/Downloads")
        save()
        pumpDownloads()
    }

    private func failDownload(song: Song, message: String) {
        resolvingDownloads.remove(song.id)
        if downloadStates[song.id]?.status == .cancelled { return }
        downloading.remove(song.id)
        setDownloadState(song: song, status: .failed, message: message)
        pumpDownloads()
    }

    private func setDownloadState(song: Song, status: DownloadStatus, message: String = "") {
        var state = downloadStates[song.id] ?? DownloadState(song: song, status: status)
        state.status = status
        state.message = message
        state.updatedAt = Date()
        if status == .completed { state.progress = 1 }
        downloadStates[song.id] = state
    }

    private func resumePausedDownloads() {
        guard !downloadWiFiOnly || wifiAvailable else { return }
        for state in downloadStates.values where state.status == .paused {
            if !downloadQueue.contains(where: { $0.id == state.song.id }) {
                downloadQueue.append(state.song)
            }
            downloadStates[state.song.id] = DownloadState(song: state.song, status: .queued)
        }
        pumpDownloads()
    }

    private func startWifiMonitor() {
        guard !didStartWifiMonitor else { return }
        didStartWifiMonitor = true
        wifiMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in
                self?.wifiAvailable = wifi
                if wifi { self?.resumePausedDownloads() }
            }
        }
        wifiMonitor.start(queue: DispatchQueue(label: "myMusic.download.network"))
    }

    func deleteDownload(_ song: Song) {
        resolvingDownloads.remove(song.id)
        downloadCenter.cancel(songID: song.id)
        downloading.remove(song.id)
        downloadQueue.removeAll { $0.id == song.id }
        downloadStates[song.id] = nil
        if let path = song.localPath { try? FileManager.default.removeItem(atPath: path) }
        downloaded.removeAll(where: { $0.id == song.id })
        save()
    }


    // MARK: - 同步

    /// 同步落地：可覆盖或合并，并按墓碑删除已经失效的喜欢/歌单。
    func applySync(liked incomingLiked: [Song], playlists incomingPlaylists: [CustomPlaylist],
                   favoriteDates: [String: Date], playlistDates: [String: Date],
                   favoriteTombstones: [String: Date], playlistTombstones: [String: Date],
                   overwrite: Bool) {
        let now = Date()
        if overwrite {
            liked = incomingLiked
            playlists = incomingPlaylists
            syncMeta = LibrarySyncMeta()
        } else {
            mergeFromSync(liked: incomingLiked, playlists: incomingPlaylists)
        }

        for (key, date) in favoriteDates { syncMeta.favoriteDates[key] = date.timeIntervalSince1970 }
        for (key, date) in playlistDates { syncMeta.playlistDates[key] = date.timeIntervalSince1970 }
        for (key, date) in favoriteTombstones {
            let old = syncMeta.favoriteTombstones[key].map { Date(timeIntervalSince1970: $0) } ?? .distantPast
            if date >= old { syncMeta.favoriteTombstones[key] = date.timeIntervalSince1970 }
        }
        for (key, date) in playlistTombstones {
            let old = syncMeta.playlistTombstones[key].map { Date(timeIntervalSince1970: $0) } ?? .distantPast
            if date >= old { syncMeta.playlistTombstones[key] = date.timeIntervalSince1970 }
        }

        // 旧数据没有时间戳时按“刚刚”处理，避免被任何历史墓碑误删。
        for song in liked where syncMeta.favoriteDates[song.key] == nil {
            syncMeta.favoriteDates[song.key] = now.timeIntervalSince1970
        }
        for playlist in playlists where syncMeta.playlistDates[playlist.id.uuidString] == nil {
            syncMeta.playlistDates[playlist.id.uuidString] = now.timeIntervalSince1970
        }

        liked.removeAll { song in
            guard let stamp = syncMeta.favoriteTombstones[song.key] else { return false }
            return Date(timeIntervalSince1970: stamp) > favoriteAddedAt(song)
        }
        playlists.removeAll { playlist in
            guard let stamp = syncMeta.playlistTombstones[playlist.name] else { return false }
            let updated = syncMeta.playlistDates[playlist.id.uuidString].map { Date(timeIntervalSince1970: $0) } ?? .distantPast
            return Date(timeIntervalSince1970: stamp) > updated
        }
        save()
        saveMeta()
    }

    func mergeFromSync(liked incomingLiked: [Song], playlists incomingPlaylists: [CustomPlaylist]) {
        var likedKeys = Set(liked.map { $0.id })
        for song in incomingLiked where !likedKeys.contains(song.id) {
            liked.append(song)
            likedKeys.insert(song.id)
        }
        let now = Date().timeIntervalSince1970
        for song in incomingLiked where syncMeta.favoriteDates[song.key] == nil {
            syncMeta.favoriteDates[song.key] = now
        }
        for incoming in incomingPlaylists {
            if syncMeta.playlistDates[incoming.id.uuidString] == nil {
                syncMeta.playlistDates[incoming.id.uuidString] = now
            }
            if let index = playlists.firstIndex(where: { $0.name == incoming.name }) {
                var keys = Set(playlists[index].songs.map { $0.id })
                for song in incoming.songs where !keys.contains(song.id) {
                    playlists[index].songs.append(song)
                    keys.insert(song.id)
                }
            } else {
                playlists.append(incoming)
            }
        }
        save()
        saveMeta()
    }

    // MARK: - 持久化

    private func load() {
        LocalLibrary.ensureDirectories()
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: data) else { return }
        liked = snapshot.liked
        recent = snapshot.recent
        playlists = snapshot.playlists
        downloaded = snapshot.downloaded
    }

    private func save() {
        let snapshot = LibrarySnapshot(liked: liked, recent: recent, playlists: playlists, downloaded: downloaded)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: snapshotURL, options: .atomic)
    }

    private func loadMeta() {
        guard let data = try? Data(contentsOf: metaURL),
              let value = try? JSONDecoder().decode(LibrarySyncMeta.self, from: data) else { return }
        syncMeta = value
    }

    private func saveMeta() {
        guard let data = try? JSONEncoder().encode(syncMeta) else { return }
        try? data.write(to: metaURL, options: .atomic)
    }

    /// 同步合并后回写时间戳/墓碑，并清理已经失效的墓碑。
    func updateSyncMeta(_ mutate: (inout LibrarySyncMeta) -> Void) {
        mutate(&syncMeta)
        let now = Date().timeIntervalSince1970
        let cutoff = now - 60 * 60 * 24 * 365 * 2
        syncMeta.favoriteTombstones = syncMeta.favoriteTombstones.filter { $0.value > cutoff }
        syncMeta.playlistTombstones = syncMeta.playlistTombstones.filter { $0.value > cutoff }
        saveMeta()
    }
}
