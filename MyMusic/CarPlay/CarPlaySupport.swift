import CarPlay
import Combine
import UIKit
import AVFoundation

/// CarPlay 生命周期桥接。Info.plist 的 CPTemplateApplicationSceneSessionRoleApplication
/// 会实例化这个 delegate；真正的模板逻辑在 CarPlayManager。
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let keychain = SecretStore.selfCheck() ? "ok" : "fail"
        AppLog.shared.info("CarPlay", "scene willConnect role=\(session.role.rawValue) version=\(version) build=\(build) keychain=\(keychain)")
    }

    func templateApplicationScene(
        _ scene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        AppLog.shared.info("CarPlay", "didConnect 回调到达")
        // 同步建根模板并调用 setRootTemplate：CarPlay 要求 didConnect 返回前
        // 就有根模板，之前用 Task 延后一拍，部分车机会先停在纯白页。
        CarPlayManager.shared.connect(interfaceController)
    }

    func templateApplicationScene(
        _ scene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController
    ) {
        AppLog.shared.info("CarPlay", "didDisconnect 回调到达")
        CarPlayManager.shared.disconnect()
    }
}

/// CarPlay 音频 App 的模板层：榜单 / 歌单 / 我的，选中歌曲后交给同一个 AudioPlayer。
/// 数据与手机端共享，不另起一套播放器；CarPlay 只负责车机上的列表和点击。
@MainActor
final class CarPlayManager: NSObject, CPInterfaceControllerDelegate {
    static let shared = CarPlayManager()

    private weak var interfaceController: CPInterfaceController?
    private var tabBar: CPTabBarTemplate?
    private var chartsTemplate: CPListTemplate?
    private var playlistsTemplate: CPListTemplate?
    private var libraryTemplate: CPListTemplate?
    private var cancellables = Set<AnyCancellable>()
    private var nowPlayingPushed = false

    private override init() {
        super.init()
    }

    // MARK: - 生命周期

    func connect(_ controller: CPInterfaceController) {
        interfaceController = controller
        controller.delegate = self
        nowPlayingPushed = false
        AppLog.shared.info("CarPlay", "connect 开始，interfaceController 已就绪")

        // CarPlay 音频 App 如果还没有激活 AVAudioSession，部分车机会把模板场景
        // 当成后台音频页，setRootTemplate 不报错但一直白屏。先激活再建模板。
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            AppLog.shared.warning("CarPlay", "音频会话激活失败：\(error.localizedDescription)")
        }

        let charts = CPListTemplate(title: "榜单", sections: [])
        charts.tabImage = UIImage(systemName: "chart.line.uptrend.xyaxis")
        charts.emptyViewTitleVariants = ["正在加载榜单…"]

        let playlists = CPListTemplate(title: "歌单", sections: [])
        playlists.tabImage = UIImage(systemName: "music.note.list")
        playlists.emptyViewTitleVariants = ["正在加载歌单…"]

        let library = CPListTemplate(title: "我的", sections: [])
        library.tabImage = UIImage(systemName: "square.stack")
        library.emptyViewTitleVariants = ["还没有收藏或最近播放"]

        chartsTemplate = charts
        playlistsTemplate = playlists
        libraryTemplate = library

        // 根模板里先放一行“正在加载”，不要给车机三个全空的列表：
        // 部分车机对“三个空 CPListTemplate 的 TabBar”会直接画白屏，
        // 等数据回来 updateSections 也救不回来。先有可见内容，后续再替换。
        charts.updateSections([CPListSection(items: [loadingItem("正在加载榜单…")])])
        playlists.updateSections([CPListSection(items: [loadingItem("正在加载歌单…")])])
        library.updateSections([CPListSection(items: [loadingItem("正在加载…")])])

        let root = CPTabBarTemplate(templates: [charts, playlists, library])
        tabBar = root
        configureNowPlaying()

        // 与 Coda 上游一致：只设置一次根模板，不在 1.2 秒后反复 setRootTemplate。
        // 之前的看门狗依赖 `controller.templates`，这个属性在部分车机上始终返回空，
        // 导致模板被重复替换，反而更容易停在纯白页。
        controller.setRootTemplate(root, animated: true) { [weak self] ok, error in
            let detail = error.map { " error=\($0.localizedDescription)" } ?? ""
            AppLog.shared.info("CarPlay", "setRootTemplate ok=\(ok)\(detail)")
            guard !ok else { return }
            self?.installFallbackRoot(controller)
        }

        Task { @MainActor in
            await Task.yield()
            self.observeModel()
            AppModel.shared.loadInitial()
            self.refreshAll()
            AppLog.shared.info("CarPlay", "首屏数据装载完成")
        }
    }

    private func installFallbackRoot(_ controller: CPInterfaceController) {
        guard interfaceController === controller else { return }
        let fallback = fallbackRootTemplate()
        AppLog.shared.warning("CarPlay", "TabBar 根模板失败，降级为单列表")
        controller.setRootTemplate(fallback, animated: true, completion: nil)
    }

    /// TabBar 模板在部分车机上无法作为根模板显示时的兜底：一个列表把三块内容串起来。
    private func fallbackRootTemplate() -> CPListTemplate {
        let model = AppModel.shared
        var sections: [CPListSection] = []
        if !model.charts.isEmpty {
            let items = model.charts.prefix(20).map { chart -> CPListItem in
                let item = CPListItem(text: chart.name, detailText: "\(chart.creator) · \(chart.trackCount) 首")
                item.handler = { [weak self] _, completion in
                    self?.openPlaylist(chart)
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: items, header: "排行榜", sectionIndexTitle: nil))
        }
        if !model.recommended.isEmpty {
            let items = model.recommended.prefix(20).map { playlist -> CPListItem in
                let item = CPListItem(text: playlist.name, detailText: "\(playlist.trackCount) 首")
                item.handler = { [weak self] _, completion in
                    self?.openPlaylist(playlist)
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: items, header: "推荐歌单", sectionIndexTitle: nil))
        }
        if !model.library.liked.isEmpty {
            sections.append(songSection(title: "我喜欢的音乐", songs: model.library.liked, limit: 40))
        }
        if sections.isEmpty {
            sections.append(CPListSection(items: [loadingItem("正在加载…")]))
        }
        return CPListTemplate(title: "myMusic", sections: sections)
    }

    func disconnect() {
        cancellables.removeAll()
        interfaceController = nil
        tabBar = nil
        chartsTemplate = nil
        playlistsTemplate = nil
        libraryTemplate = nil
        nowPlayingPushed = false
    }

    private func configureNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.isUpNextButtonEnabled = false
        nowPlaying.isAlbumArtistButtonEnabled = true
    }

    private func refreshAll() {
        refreshCharts()
        refreshPlaylists()
        refreshLibrary()
    }

    // MARK: - 订阅手机端状态

    private func observeModel() {
        cancellables.removeAll()
        let model = AppModel.shared

        model.$charts
            .sink { [weak self] _ in self?.refreshCharts() }
            .store(in: &cancellables)
        model.$recommended
            .sink { [weak self] _ in self?.refreshPlaylists() }
            .store(in: &cancellables)
        model.library.$liked
            .sink { [weak self] _ in self?.refreshLibrary() }
            .store(in: &cancellables)
        model.library.$recent
            .sink { [weak self] _ in self?.refreshLibrary() }
            .store(in: &cancellables)
        model.library.$downloaded
            .sink { [weak self] _ in self?.refreshLibrary() }
            .store(in: &cancellables)
        model.library.$playlists
            .sink { [weak self] _ in
                self?.refreshLibrary()
                self?.refreshPlaylists()
            }
            .store(in: &cancellables)
    }

    // MARK: - 榜单

    private func refreshCharts() {
        guard let template = chartsTemplate else { return }
        let model = AppModel.shared
        guard !model.charts.isEmpty else {
            template.updateSections([CPListSection(items: [loadingItem("正在加载榜单…")])])
            return
        }
        let items = model.charts.prefix(20).map { chart in
            let item = CPListItem(text: chart.name, detailText: "\(chart.creator) · \(chart.trackCount) 首")
            item.setImage(UIImage(systemName: "chart.bar"))
            item.handler = { [weak self] _, completion in
                self?.openPlaylist(chart)
                completion()
            }
            return item
        }
        template.updateSections([CPListSection(items: items, header: "排行榜", sectionIndexTitle: nil)])
    }

    // MARK: - 歌单

    private func refreshPlaylists() {
        guard let template = playlistsTemplate else { return }
        var sections: [CPListSection] = []
        let model = AppModel.shared

        if !model.recommended.isEmpty {
            let items = model.recommended.prefix(30).map { playlist in
                let item = CPListItem(text: playlist.name, detailText: playlist.playCountText.isEmpty ? "\(playlist.trackCount) 首" : "\(playlist.playCountText) 次播放")
                item.setImage(UIImage(systemName: "music.note.list"))
                item.handler = { [weak self] _, completion in
                    self?.openPlaylist(playlist)
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: items, header: "推荐歌单", sectionIndexTitle: nil))
        }

        if !model.library.playlists.isEmpty {
            let items = model.library.playlists.map { playlist in
                let item = CPListItem(text: playlist.name, detailText: "自建歌单 · \(playlist.songs.count) 首")
                item.setImage(UIImage(systemName: "music.note.house"))
                item.handler = { [weak self] _, completion in
                    self?.pushSongs(title: playlist.name, songs: playlist.songs)
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: items, header: "我的歌单", sectionIndexTitle: nil))
        }

        if sections.isEmpty {
            sections.append(CPListSection(items: [loadingItem("正在加载歌单…")]))
        }
        template.updateSections(sections)
    }

    // MARK: - 我的

    private func refreshLibrary() {
        guard let template = libraryTemplate else { return }
        var sections: [CPListSection] = []
        let library = AppModel.shared.library

        if !library.liked.isEmpty {
            sections.append(songSection(title: "我喜欢的音乐", songs: library.liked, limit: 60))
        }
        if !library.recent.isEmpty {
            sections.append(songSection(title: "最近播放", songs: library.recent, limit: 40))
        }
        if !library.downloaded.isEmpty {
            sections.append(songSection(title: "已下载", songs: library.downloaded, limit: 40))
        }
        if !library.playlists.isEmpty {
            let items = library.playlists.map { playlist in
                let item = CPListItem(text: playlist.name, detailText: "\(playlist.songs.count) 首")
                item.setImage(UIImage(systemName: "music.note.list"))
                item.handler = { [weak self] _, completion in
                    self?.pushSongs(title: playlist.name, songs: playlist.songs)
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: items, header: "自建歌单", sectionIndexTitle: nil))
        }

        if sections.isEmpty {
            sections.append(CPListSection(items: [loadingItem("还没有收藏或最近播放")]))
        }
        template.updateSections(sections)
    }

    // MARK: - 歌单详情

    private func openPlaylist(_ playlist: PlaylistItem) {
        guard let controller = interfaceController else { return }
        let loading = CPListTemplate(title: playlist.name, sections: [CPListSection(items: [loadingItem("正在加载歌曲…")])])
        loading.tabImage = UIImage(systemName: "music.note.list")
        controller.pushTemplate(loading, animated: true, completion: nil)

        Task { @MainActor in
            do {
                let songs = try await AppModel.shared.playlistSongs(for: playlist)
                loading.updateSections([
                    self.playAllSection(songs),
                    self.songSection(title: "歌曲", songs: songs, limit: 80)
                ])
            } catch {
                loading.updateSections([CPListSection(items: [loadingItem("加载失败：\(error.localizedDescription)")])])
            }
        }
    }

    private func pushSongs(title: String, songs: [Song]) {
        guard let controller = interfaceController else { return }
        guard !songs.isEmpty else {
            let empty = CPListTemplate(title: title, sections: [CPListSection(items: [loadingItem("这个歌单还没有歌曲")])])
            controller.pushTemplate(empty, animated: true, completion: nil)
            return
        }
        let template = CPListTemplate(
            title: title,
            sections: [playAllSection(songs), songSection(title: "歌曲", songs: songs, limit: 80)]
        )
        template.tabImage = UIImage(systemName: "music.note.list")
        controller.pushTemplate(template, animated: true, completion: nil)
    }

    // MARK: - 行构造

    private func songSection(title: String, songs: [Song], limit: Int) -> CPListSection {
        let capped = Array(songs.prefix(limit))
        let items = capped.enumerated().map { index, song in
            let item = CPListItem(text: song.name, detailText: song.artist)
            item.setImage(UIImage(systemName: "music.note"))
            item.handler = { [weak self] _, completion in
                self?.play(songs, index: index)
                completion()
            }
            return item
        }
        return CPListSection(items: items, header: "\(title) · \(songs.count) 首", sectionIndexTitle: nil)
    }

    private func playAllSection(_ songs: [Song]) -> CPListSection {
        let item = CPListItem(text: "播放全部 · \(songs.count) 首", detailText: nil)
        item.setImage(UIImage(systemName: "play.fill"))
        item.handler = { [weak self] _, completion in
            self?.play(songs, index: 0)
            completion()
        }
        return CPListSection(items: [item])
    }

    private func loadingItem(_ text: String) -> CPListItem {
        let item = CPListItem(text: text, detailText: nil)
        item.isEnabled = false
        return item
    }

    // MARK: - 播放

    private func play(_ songs: [Song], index: Int) {
        guard !songs.isEmpty else { return }
        AppModel.shared.play(songs, startAt: min(max(0, index), songs.count - 1))
        showNowPlaying()
    }

    private func showNowPlaying() {
        guard let controller = interfaceController else { return }
        let nowPlaying = CPNowPlayingTemplate.shared
        guard !controller.templates.contains(where: { $0 === nowPlaying }) else { return }
        controller.pushTemplate(nowPlaying, animated: true, completion: nil)
    }
}


// MARK: - CPInterfaceControllerDelegate

extension CarPlayManager {
    func templateWillAppear(_ template: CPTemplate, animated: Bool) {
        AppLog.shared.info("CarPlay", "模板将出现：\(type(of: template))")
    }

    func templateDidAppear(_ template: CPTemplate, animated: Bool) {
        AppLog.shared.info("CarPlay", "模板已出现：\(type(of: template))")
    }

    func templateWillDisappear(_ template: CPTemplate, animated: Bool) {
        AppLog.shared.info("CarPlay", "模板将消失：\(type(of: template))")
    }

    func templateDidDisappear(_ template: CPTemplate, animated: Bool) {
        AppLog.shared.info("CarPlay", "模板已消失：\(type(of: template))")
    }
}
