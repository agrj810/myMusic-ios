import SwiftUI
import Combine

enum AppTab: String, CaseIterable, Identifiable {
    case charts
    case playlists
    case search
    case library

    var id: String { rawValue }
    var label: String {
        switch self {
        case .charts: return "榜单"
        case .playlists: return "歌单"
        case .search: return "搜索"
        case .library: return "我的"
        }
    }
    var icon: String {
        switch self {
        case .charts: return "chart.line.uptrend.xyaxis"
        case .playlists: return "music.note.list"
        case .search: return "magnifyingglass"
        case .library: return "square.stack"
        }
    }
}

enum ColorSource: String, Codable, CaseIterable, Identifiable {
    case cover = "跟随封面"
    case brand = "品牌松绿"
    var id: String { rawValue }
}

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"
    var id: String { rawValue }
}

struct LoginTarget: Identifiable, Hashable {
    var id: String
}

struct AppSettings: Codable, Equatable {
    var colorSource: ColorSource = .cover
    var appearance: AppearanceMode = .system
    var reduceMotion = false
    var coverPetals: Int = 9
}

/// 全局状态：导航、主题种子、榜单/歌单数据、搜索历史、设置。
@MainActor
final class AppModel: ObservableObject {
    /// App 与 CarPlay 场景共用同一个状态与播放器。
    static let shared = AppModel()

    @Published var tab: AppTab = .charts
    @Published var path: [Route] = []
    @Published var showPlayer = false
    @Published var showQueue = false
    @Published var toastText: String?

    @Published var charts: [PlaylistItem] = []
    @Published var chartsUpdated = "刚刚更新"
    @Published var chartsLoading = false
    @Published var recommended: [PlaylistItem] = []
    @Published var recommendedLoading = false
    @Published var categories: [PlaylistCategory] = []
    @Published var searchHistory: [String] = []

    @Published var seedColor: Color = Brand.seed
    @Published var settings: AppSettings
    @Published var sourceID: String = "netease"
    @Published var sourceOrder: [String] = []
    @Published var sourceRevision = 0
    @Published var playbackQuality: AudioQuality = .auto
    @Published var autoSwitchSource = true
    @Published var loginTarget: LoginTarget?
    @Published var accounts: [String: ProviderAccount] = [:]
    @Published var pendingAddSong: Song?

    let player = AudioPlayer()
    let library = LibraryStore()
    private let playbackResolver = PlaybackResolver()

    private var loaded = false
    private var toastToken = UUID()
    private let settingsKey = "myMusic.settings"
    private let searchKey = "myMusic.searchHistory"

    init() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let value = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = value
        } else {
            settings = AppSettings()
        }
        searchHistory = UserDefaults.standard.stringArray(forKey: searchKey) ?? []
        sourceOrder = SourceRegistry.shared.allIDs

        player.resolver = { [weak self] song in
            guard let self else { throw ProviderError.unavailable }
            let remembered = UserDefaults.standard.string(forKey: "myMusic.songSource.\(song.id)")
            let resolved = try await self.playbackResolver.resolve(
                song: song,
                preferredSource: remembered,
                quality: self.playbackQuality,
                allowFallback: self.autoSwitchSource
            )
            guard let url = URL(string: resolved.stream.url) else { throw ProviderError.badURL }
            if resolved.didSwitch {
                UserDefaults.standard.set(resolved.providerID,
                                          forKey: "myMusic.songSource.\(song.id)")
            }
            return AudioPlayer.ResolvedTrack(song: resolved.song, url: url)
        }
        player.lyricsResolver = { song in
            let source = SourceCatalog.canonical(song.source)
            let cookieFor = { (id: String) in
                UserDefaults.standard.string(forKey: "myMusic.cookie.\(SourceCatalog.canonical(id))") ?? ""
            }
            if let provider = SourceRegistry.shared.provider(source),
               let value = try? await provider.lyrics(cookie: cookieFor(source), song: song) {
                return value
            }
            if let origin = song.extra["origin_source"], origin != source,
               let provider = SourceRegistry.shared.provider(origin) {
                var copy = song
                copy.source = origin
                copy.nativeID = song.extra["origin_id"] ?? song.nativeID
                copy.id = "\(origin):\(copy.nativeID)"
                return try await provider.lyrics(cookie: cookieFor(origin), song: copy)
            }
            throw ProviderError.unsupported("歌词")
        }
        player.onSongChange = { [weak self] song in
            guard let self else { return }
            self.library.addRecent(song)
            self.updateSeed(for: song)
        }
    }

    // MARK: - 主题

    func theme(for systemScheme: ColorScheme) -> AppTheme {
        let isDark: Bool
        switch settings.appearance {
        case .system: isDark = systemScheme == .dark
        case .light: isDark = false
        case .dark: isDark = true
        }
        let seed = settings.colorSource == .cover ? seedColor : Brand.seed
        return AppTheme(seed: seed, isDark: isDark)
    }

    var playerTheme: AppTheme {
        AppTheme(seed: seedColor, isDark: true, vivid: true)
    }

    private func updateSeed(for song: Song) {
        guard settings.colorSource == .cover, !song.cover.isEmpty else {
            seedColor = Brand.seed
            return
        }
        Task { [weak self] in
            guard let image = await ImageStore.shared.image(for: song.cover),
                  let color = ColorExtractor.dominantColor(from: image) else { return }
            self?.seedColor = color
        }
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var copy = settings
        mutate(&copy)
        settings = copy
        saveSettings()
    }

    func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    // MARK: - 数据

    func loadInitial() {
        guard !loaded else { return }
        loaded = true
        refreshCharts()
        loadRecommended()
    }

    func refreshCharts() {
        let source = SourceCatalog.canonical(sourceID)
        guard let provider = SourceRegistry.shared.provider(source),
              SourceRegistry.shared.isEnabled(source),
              !(provider is UnavailableProvider) else {
            charts = []
            chartsUpdated = "\(SourceCatalog.name(source)) · 未启用"
            return
        }
        chartsLoading = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.chartsLoading = false }
            do {
                if provider.info.topLists {
                    let lists = try await provider.topLists(cookie: self.cookie(for: source))
                    self.charts = lists.map {
                        PlaylistItem(id: $0.id, source: $0.source, name: $0.name, cover: $0.cover,
                                     trackCount: $0.trackCount, playCount: $0.playCount,
                                     updateFrequency: $0.updateFrequency,
                                     extra: ["kind": "toplist"])
                    }
                } else if provider.info.hotSongs {
                    // 很多平台没有公开榜单接口，用该平台的热门单曲作为一张榜。
                    self.charts = [PlaylistItem(
                        id: "\(source):hot", source: source, name: "\(provider.info.name) 热门单曲",
                        cover: "", trackCount: 50, playCount: 0,
                        intro: "来自 \(provider.info.name) 的热门单曲",
                        updateFrequency: "实时", extra: ["kind": "hot"]
                    )]
                } else {
                    self.charts = []
                }
                self.chartsUpdated = self.charts.isEmpty
                    ? "\(provider.info.name) · 暂无榜单"
                    : "\(provider.info.name) · 刚刚更新"
            } catch {
                self.charts = []
                self.chartsUpdated = "\(provider.info.name) · 加载失败"
                self.showToast(error.localizedDescription)
            }
        }
    }

    func loadRecommended(force: Bool = false) {
        let source = SourceCatalog.canonical(sourceID)
        guard let provider = SourceRegistry.shared.provider(source),
              SourceRegistry.shared.isEnabled(source),
              provider.info.recommendedPlaylists else {
            recommended = []
            return
        }
        if recommendedLoading { return }
        if !recommended.isEmpty && !force { return }
        recommendedLoading = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.recommendedLoading = false }
            do {
                self.recommended = try await provider.recommendedPlaylists(cookie: self.cookie(for: source))
            } catch {
                self.recommended = []
                self.showToast(error.localizedDescription)
            }
        }
    }

    func loadCategories() {
        let source = SourceCatalog.canonical(sourceID)
        guard let provider = SourceRegistry.shared.provider(source),
              SourceRegistry.shared.isEnabled(source),
              provider.info.playlistCategories else {
            categories = []
            return
        }
        if !categories.isEmpty && categories.first?.source == source { return }
        Task { [weak self] in
            guard let self else { return }
            self.categories = (try? await provider.categories(cookie: self.cookie(for: source))) ?? []
        }
    }

    func loadCategory(_ name: String, page: Int = 1) async -> [PlaylistItem] {
        let source = SourceCatalog.canonical(sourceID)
        guard let provider = SourceRegistry.shared.provider(source),
              SourceRegistry.shared.isEnabled(source),
              provider.info.playlistCategories else { return [] }
        return (try? await provider.categoryPlaylists(cookie: cookie(for: source), id: name,
                                                       page: page, limit: 30)) ?? []
    }

    func chartSongs(for chart: PlaylistItem) async throws -> [Song] {
        let source = SourceCatalog.canonical(chart.source)
        guard let provider = SourceRegistry.shared.provider(source),
              SourceRegistry.shared.isEnabled(source) else { throw ProviderError.unavailable }
        let cookie = cookie(for: source)
        if chart.extra["kind"] == "hot" {
            return try await provider.hotSongs(cookie: cookie, limit: 50)
        }
        let rawID = chart.id.split(separator: ":").last.map(String.init) ?? chart.id
        if provider.info.topListSongs {
            return try await provider.topListSongs(cookie: cookie, id: rawID)
        }
        if provider.info.playlistSongs {
            return try await provider.playlistSongs(cookie: cookie, id: rawID)
        }
        throw ProviderError.unavailable
    }

    func playlistSongs(for item: PlaylistItem) async throws -> [Song] {
        let source = SourceCatalog.canonical(item.source)
        guard let provider = SourceRegistry.shared.provider(source),
              SourceRegistry.shared.isEnabled(source),
              provider.info.playlistSongs else { throw ProviderError.unavailable }
        let providerID = source == "mhub" ? item.id
            : (item.id.split(separator: ":").last.map(String.init) ?? item.id)
        return try await provider.playlistSongs(cookie: cookie(for: source), id: providerID)
    }

    // MARK: - 音源选择 / 启停 / 排序

    var enabledSourceIDs: [String] {
        sourceOrder.filter { SourceRegistry.shared.isEnabled($0) && SourceRegistry.shared.isAvailable($0) }
    }

    var chartSourceIDs: [String] {
        enabledSourceIDs.filter {
            guard let info = SourceRegistry.shared.provider($0)?.info else { return false }
            return info.topLists || info.hotSongs
        }
    }

    var playlistSourceIDs: [String] {
        enabledSourceIDs.filter {
            guard let info = SourceRegistry.shared.provider($0)?.info else { return false }
            return info.recommendedPlaylists || info.playlistCategories
        }
    }

    func setBrowseSource(_ id: String) { selectSource(id) }

    func selectSource(_ id: String) {
        let canonical = SourceCatalog.canonical(id)
        guard SourceRegistry.shared.isEnabled(canonical) else {
            showToast("\(SourceCatalog.name(canonical)) 已在设置里关闭")
            return
        }
        guard sourceID != canonical else { return }
        sourceID = canonical
        charts = []
        recommended = []
        categories = []
        refreshCharts()
        loadRecommended(force: true)
        loadCategories()
    }

    func reloadSourceOrder() {
        sourceOrder = SourceRegistry.shared.allIDs
        sourceRevision += 1
        if !SourceRegistry.shared.isEnabled(sourceID) {
            sourceID = enabledSourceIDs.first ?? "netease"
        }
        refreshCharts()
        loadRecommended(force: true)
        loadCategories()
    }

    func setSourceEnabled(_ id: String, _ enabled: Bool) {
        SourceRegistry.shared.setEnabled(id, enabled)
        reloadSourceOrder()
    }

    func moveSource(_ id: String, offset: Int) {
        SourceRegistry.shared.moveSource(id, by: offset)
        reloadSourceOrder()
    }

    // MARK: - 播放

    func play(_ songs: [Song], startAt: Int = 0) {
        guard !songs.isEmpty else { return }
        player.play(songs: songs, startAt: startAt)
    }

    func playAll(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        player.play(songs: songs, startAt: 0)
        showToast("正在播放 \(songs.count) 首")
    }

    // MARK: - 导航

    func select(_ tab: AppTab) {
        if self.tab != tab { self.tab = tab; path.removeAll() }
    }

    func push(_ route: Route) {
        path.append(route)
    }

    func pop() {
        if !path.isEmpty { path.removeLast() }
    }

    func openSettings(_ section: SettingsSection? = nil) {
        push(.settingsRoot)
        if let section { push(.settingsSection(section)) }
    }

    // MARK: - 搜索历史

    func rememberSearch(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchHistory.removeAll(where: { $0 == trimmed })
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > 12 { searchHistory.removeLast(searchHistory.count - 12) }
        UserDefaults.standard.set(searchHistory, forKey: searchKey)
    }

    func clearSearchHistory() {
        searchHistory = []
        UserDefaults.standard.set([], forKey: searchKey)
    }

    // MARK: - 提示

    func showToast(_ text: String) {
        toastText = text
        let token = UUID()
        toastToken = token
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard let self, self.toastToken == token else { return }
            self.toastText = nil
        }
    }

    // MARK: - 音源账号

    func cookie(for source: String) -> String {
        UserDefaults.standard.string(forKey: "myMusic.cookie.\(SourceCatalog.canonical(source))") ?? ""
    }

    func isLoggedIn(_ source: String) -> Bool {
        !cookie(for: source).isEmpty
    }

    func startLogin(_ source: String) {
        loginTarget = LoginTarget(id: SourceCatalog.canonical(source))
    }

    func saveCookie(_ cookie: String, for source: String) {
        let id = SourceCatalog.canonical(source)
        UserDefaults.standard.set(cookie, forKey: "myMusic.cookie.\(id)")
        Task { [weak self] in
            guard let self, let provider = SourceRegistry.shared.provider(id) else { return }
            self.accounts[id] = try? await provider.accountInfo(cookie: cookie)
        }
    }

    func logout(_ source: String) {
        let id = SourceCatalog.canonical(source)
        UserDefaults.standard.removeObject(forKey: "myMusic.cookie.\(id)")
        accounts.removeValue(forKey: id)
        Task { await SourceRegistry.shared.provider(id)?.logout() }
        showToast("已退出 \(SourceCatalog.name(id))")
    }

    func refreshAccount(_ source: String) {
        let id = SourceCatalog.canonical(source)
        let value = cookie(for: id)
        guard !value.isEmpty, let provider = SourceRegistry.shared.provider(id) else { return }
        Task { [weak self] in
            self?.accounts[id] = try? await provider.accountInfo(cookie: value)
        }
    }

    // MARK: - 收藏

    func toggleLike(_ song: Song) {
        library.toggleLike(song)
        showToast(library.isLiked(song) ? "已加入喜欢" : "已取消喜欢")
    }
}
