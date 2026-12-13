import Foundation

/// 与上游 `NativeProviders` 对应的音源注册表。
///
/// 未移植的平台先用 `UnavailableProvider` 注册，设置页能看到、能解释缺口，
/// 但不会在聚合搜索里冒充可用。移植一个平台时只替换这里的工厂。
@MainActor
final class SourceRegistry {
    static let shared = SourceRegistry()

    private var providers: [String: MusicSourceProvider] = [:]
    private var order: [String] = []
    private let enabledKey = "myMusic.enabledSources"
    private let orderKey = "myMusic.sourceOrder"

    private init() {
        registerDefaults()
        applySavedOrder()
    }

    /// 恢复用户调整过的音源顺序；新注册的平台自动追加到末尾。
    private func applySavedOrder() {
        guard let saved = UserDefaults.standard.stringArray(forKey: orderKey) else { return }
        let known = saved.filter { order.contains($0) }
        guard !known.isEmpty else { return }
        order = known + order.filter { !known.contains($0) }
    }

    private func registerDefaults() {
        let hub = MHubProvider()
        register(NeteaseProvider())
        register(hub)
        for provider in MHubPlatforms.providers(hub: hub) { register(provider) }
        // 原生 QQ 协议覆盖 music.op.wiki 的 tencent 包装；搜索/取流/歌词/个人歌单走 CodaCore。
        register(QQProvider())
        register(YouTubeMusicProvider())
        register(BilibiliProvider())
        register(KuwoProvider())
        register(KugouProvider())
        // 原生酷狗协议覆盖公开接口版，保留原 Provider 作为内部兜底。
        register(KugouNativeProvider())
        register(BodianProvider())
        register(FivesingProvider())
        register(YuntingProvider())
        register(JamendoProvider())
        register(QianqianProvider())
        register(JooxProvider())
        register(SpotifyProvider())
        register(SodaProvider())
        register(QishuiNativeProvider())
        register(MiguProvider())
        register(SubsonicProvider())
        register(LXProvider())

        for info in Self.placeholderInfos where providers[SourceCatalog.canonical(info.id)] == nil {
            register(UnavailableProvider(info: info, reason: "iOS 端尚未移植"))
        }
    }

    func register(_ provider: MusicSourceProvider) {
        let id = SourceCatalog.canonical(provider.info.id)
        if providers[id] == nil { order.append(id) }
        providers[id] = provider
    }

    func unregister(_ id: String) {
        let id = SourceCatalog.canonical(id)
        providers[id] = nil
        order.removeAll { $0 == id }
    }

    func provider(_ id: String) -> MusicSourceProvider? {
        providers[SourceCatalog.canonical(id)]
    }

    func all() -> [MusicSourceProvider] {
        order.compactMap { providers[$0] }
    }

    func infos() -> [ProviderInfo] {
        all().map(\.info)
    }

    /// 设置页顺序；未知 id 排到最后。
    func orderedInfos() -> [ProviderInfo] {
        order.compactMap { provider($0)?.info }
    }

    func isAvailable(_ id: String) -> Bool {
        guard let provider = provider(id) else { return false }
        return !(provider is UnavailableProvider)
    }

    var enabledIDs: [String] {
        get {
            if let saved = UserDefaults.standard.stringArray(forKey: enabledKey) {
                return saved.filter { provider($0) != nil }
            }
            return order
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
        }
    }

    /// 全部音源的完整顺序（包含被关闭的），设置页排序用。
    var allIDs: [String] { order }

    func isEnabled(_ id: String) -> Bool {
        let canonical = SourceCatalog.canonical(id)
        if canonical == "lx" && !LxScriptStore.shared.hasEnabledScripts { return false }
        return enabledIDs.contains(canonical)
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        let canonical = SourceCatalog.canonical(id)
        guard provider(canonical) != nil else { return }
        var ids = enabledIDs
        if enabled {
            if !ids.contains(canonical) { ids.append(canonical) }
        } else {
            ids.removeAll { $0 == canonical }
        }
        enabledIDs = ids
    }

    /// 只调整完整顺序，再按当前启用集合保存启用顺序。
    func moveSources(from offsets: IndexSet, to destination: Int) {
        var ids = order
        let moving = offsets.compactMap { ids.indices.contains($0) ? ids[$0] : nil }
        var target = destination
        for index in offsets where index < destination { target -= 1 }
        for index in offsets.sorted(by: >) where ids.indices.contains(index) { ids.remove(at: index) }
        ids.insert(contentsOf: moving, at: max(0, min(target, ids.count)))
        order = ids
        UserDefaults.standard.set(ids, forKey: orderKey)
        let enabled = Set(enabledIDs)
        enabledIDs = ids.filter { enabled.contains($0) }
    }

    func moveSource(_ id: String, by offset: Int) {
        let canonical = SourceCatalog.canonical(id)
        guard let index = order.firstIndex(of: canonical), offset != 0 else { return }
        let target = max(0, min(order.count - 1, index + offset))
        guard target != index else { return }
        moveSources(from: IndexSet(integer: index), to: target > index ? target + 1 : target)
    }

    func enabledProviders() -> [MusicSourceProvider] {
        enabledIDs.compactMap { provider($0) }
    }

    func providerName(_ id: String) -> String {
        provider(id)?.info.name ?? SourceCatalog.name(id)
    }

    // MARK: - 占位定义

    /// 能力字段按上游 `ProviderInfo` 抄录；只有实际移植后才把 provider 从占位替换掉。
    static let placeholderInfos: [ProviderInfo] = [
        ProviderInfo(id: "qq", name: "QQ 音乐", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, qrLogin: true, playlistCategories: true,
                     topLists: true, topListSongs: true, hotSongs: true,
                     listeningModes: true, playlistWrite: true, playlistReorder: true,
                     comments: true),
        ProviderInfo(id: "kugou", name: "酷狗音乐", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, qrLogin: true, playlistCategories: true,
                     topLists: true, topListSongs: true, hotSongs: true,
                     listeningModes: true, playlistWrite: true, playlistReorder: true,
                     comments: true),
        ProviderInfo(id: "kuwo", name: "酷我音乐", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, qrLogin: true, playlistCategories: true,
                     topLists: true, topListSongs: true, hotSongs: true,
                     listeningModes: true, playlistWrite: true, playlistReorder: true,
                     comments: true),
        ProviderInfo(id: "migu", name: "咪咕音乐", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, qrLogin: true, playlistCategories: true,
                     topLists: true, topListSongs: true, hotSongs: true,
                     listeningModes: true, playlistWrite: true, playlistReorder: true,
                     comments: true),
        ProviderInfo(id: "apple", name: "Apple Music", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, playlistCategories: true, topLists: true,
                     topListSongs: true, hotSongs: true, listeningModes: true,
                     comments: true, loginRequired: true),
        ProviderInfo(id: "joox", name: "JOOX", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, qrLogin: true, playlistCategories: true,
                     topLists: true, topListSongs: true, hotSongs: true,
                     listeningModes: true, comments: true),
        ProviderInfo(id: "qianqian", name: "千千音乐", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     playlistCategories: true, topLists: true, topListSongs: true,
                     hotSongs: true),
        ProviderInfo(id: "bilibili", name: "Bilibili", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, playlistSongs: true,
                     parsePlaylist: true, searchAlbum: true, searchArtist: true,
                     albumSongs: true, parseAlbum: true, userPlaylists: true,
                     qrLogin: true, topLists: true, hotSongs: true, comments: true),
        ProviderInfo(id: "fivesing", name: "5sing", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, qrLogin: true, playlistCategories: true,
                     topLists: true, topListSongs: true, hotSongs: true, comments: true),
        ProviderInfo(id: "jamendo", name: "Jamendo", search: true, download: true, lyrics: true,
                     searchPlaylist: true, recommendedPlaylists: true, playlistSongs: true,
                     searchAlbum: true, searchArtist: true, albumSongs: true,
                     topLists: true, hotSongs: true, listeningModes: true,
                     loginRequired: false),
        ProviderInfo(id: "spotify", name: "Spotify", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, playlistCategories: true, topLists: true,
                     topListSongs: true, hotSongs: true, listeningModes: true,
                     playlistWrite: true, playlistReorder: true, comments: true),
        ProviderInfo(id: "youtubemusic", name: "YouTube Music", search: true, download: true,
                     lyrics: true, parseSong: true, searchPlaylist: true,
                     recommendedPlaylists: true, playlistSongs: true, parsePlaylist: true,
                     searchAlbum: true, searchArtist: true, albumSongs: true,
                     parseAlbum: true, userPlaylists: true, topLists: true,
                     hotSongs: true, listeningModes: true, comments: true,
                     loginRequired: false),
        ProviderInfo(id: "mhub", name: "music.op.wiki", search: true, download: true, lyrics: true,
                     parseSong: true, recommendedPlaylists: true, playlistSongs: true,
                     parsePlaylist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, passwordLogin: true, playlistCategories: true,
                     hotSongs: true, playlistWrite: true, playlistReorder: true,
                     note: "多平台兜底源；登录后同步并修改自己的歌单"),
        ProviderInfo(id: "soda", name: "汽水音乐", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, recommendedPlaylists: true,
                     playlistSongs: true, parsePlaylist: true, searchAlbum: true,
                     searchArtist: true, albumSongs: true, parseAlbum: true,
                     userPlaylists: true, qrLogin: true, playlistCategories: true,
                     topLists: true, topListSongs: true, hotSongs: true,
                     listeningModes: true, playlistWrite: true, playlistReorder: true,
                     comments: true),
        ProviderInfo(id: "yunting", name: "云听", recommendedPlaylists: true,
                     playlistSongs: true, playlistCategories: true, topLists: true,
                     topListSongs: true, hotSongs: true, listeningModes: true,
                     loginRequired: false, note: "电台直播"),
        ProviderInfo(id: "subsonic", name: "Subsonic", search: true, download: true,
                     lyrics: true, searchPlaylist: true, playlistSongs: true,
                     searchAlbum: true, searchArtist: true, albumSongs: true,
                     userPlaylists: true, topLists: true, hotSongs: true,
                     playlistWrite: true, playlistReorder: true, comments: true),
        ProviderInfo(id: "lx", name: "洛雪音源", search: true, download: true, lyrics: true,
                     parseSong: true, searchPlaylist: true, playlistSongs: true,
                     parsePlaylist: true, searchAlbum: true, searchArtist: true,
                     albumSongs: true, parseAlbum: true, topLists: true,
                     hotSongs: true, listeningModes: true, loginRequired: false,
                     note: "用户导入的落雪脚本；仅保存在本机"),
    ]
}
