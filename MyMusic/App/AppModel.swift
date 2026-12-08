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

        player.resolver = { [weak self] song in
            guard let self else { throw ProviderError.unavailable }
            let resolved = try await self.playbackResolver.resolve(
                song: song,
                quality: self.playbackQuality,
                allowFallback: self.autoSwitchSource
            )
            guard let url = URL(string: resolved.stream.url) else { throw ProviderError.badURL }
            return url
        }
        player.lyricsResolver = { song in
            let source = SourceCatalog.canonical(song.source)
            guard let provider = SourceRegistry.shared.provider(source) else {
                throw ProviderError.unsupported("歌词")
            }
            let cookie = UserDefaults.standard.string(forKey: "myMusic.cookie.\(source)") ?? ""
            return try await provider.lyrics(cookie: cookie, song: song)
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
        chartsLoading = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.chartsLoading = false }
            do {
                let items = try await NetEaseAPI.shared.topLists()
                self.charts = items
                self.chartsUpdated = "刚刚更新"
            } catch {
                self.showToast(error.localizedDescription)
            }
        }
    }

    func loadRecommended(force: Bool = false) {
        if recommendedLoading { return }
        if !recommended.isEmpty && !force { return }
        recommendedLoading = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.recommendedLoading = false }
            do {
                self.recommended = try await NetEaseAPI.shared.recommendedPlaylists()
            } catch {
                self.showToast(error.localizedDescription)
            }
        }
    }

    func loadCategories() {
        guard categories.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            self.categories = (try? await NetEaseAPI.shared.categories()) ?? []
        }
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
