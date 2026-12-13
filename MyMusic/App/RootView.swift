import SwiftUI
import Combine

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var preferred: ColorScheme? {
        switch model.settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if sizeClass == .regular && geo.size.width >= 820 {
                    tabletLayout
                } else if geo.size.width >= 600 {
                    // iPad 分屏 / Slide Over 展开：没有侧栏，但右侧仍给播放窗格留位置。
                    splitLayout(narrow: geo.size.width < 700)
                } else {
                    phoneLayout
                }
            }
            .environment(\.appTheme, model.theme(for: systemScheme))
            .transaction { transaction in
                if model.settings.reduceMotion { transaction.animation = nil }
            }
        }
        .preferredColorScheme(preferred)
        .overlay(alignment: .bottom) {
            if let text = model.toastText {
                ToastView(text: text)
                    .padding(.bottom, 118)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
        }
        .animation(model.settings.reduceMotion ? nil : .easeOut(duration: 0.2), value: model.toastText)
        .fullScreenCover(isPresented: $model.showPlayer) {
            PlayerView()
                .environmentObject(model)
                .environment(\.appTheme, model.playerTheme)
        }
        .sheet(item: $model.pendingAddSong) { song in
            AddToPlaylistSheet(song: song)
                .environmentObject(model)
                .environment(\.appTheme, model.theme(for: systemScheme))
        }
        .sheet(item: $model.loginTarget) { target in
            SourceLoginView(sourceID: target.id)
                .environmentObject(model)
                .environment(\.appTheme, model.theme(for: systemScheme))
        }
        .onReceive(NotificationCenter.default.publisher(for: .myMusicLanCommand)) { note in
            guard let command = note.userInfo?["command"] as? String else { return }
            switch command {
            case "play": if !model.player.isPlaying { model.player.togglePlay() }
            case "pause": if model.player.isPlaying { model.player.togglePlay() }
            case "next": model.player.next()
            case "previous": model.player.previous()
            case "request":
                let query = (note.userInfo?["payload"] as? [String: String])?["query"] ?? ""
                guard !query.isEmpty else { return }
                Task { @MainActor in
                    guard let provider = SourceRegistry.shared.provider(model.sourceID),
                          provider.info.search else { return }
                    do {
                        let page = try await provider.searchSongs(cookie: model.cookie(for: model.sourceID),
                                                                 keyword: query, page: 1, limit: 1)
                        if let song = page.songs.first {
                            model.play([song])
                            model.showToast("点歌：\(song.name)")
                        } else {
                            model.showToast("没有找到「\(query)」")
                        }
                    } catch {
                        model.showToast("点歌失败：\(error.localizedDescription)")
                    }
                }
            case "state":
                let payload = note.userInfo?["payload"] as? [String: String] ?? [:]
                let sender = note.userInfo?["sender"] as? String ?? "另一台设备"
                let title = payload["title"] ?? "当前曲目"
                let artist = payload["artist"] ?? ""
                model.showToast("\(sender)：\(title)\(artist.isEmpty ? "" : " · \(artist)")")
            default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .myMusicLanFile)) { note in
            guard let path = note.userInfo?["path"] as? String else { return }
            model.showToast("已接收文件：\((path as NSString).lastPathComponent)")
            model.tab = .library
        }
    }

    // MARK: - 手机布局

    private var phoneLayout: some View {
        NavigationStack(path: $model.path) {
            tabContent
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { destination($0) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomChrome()
        }
        .tint(model.theme(for: systemScheme).palette.primary)
    }

    // MARK: - 平板布局：左侧导航 + 内容 + 右侧播放窗格

    private var tabletLayout: some View {
        HStack(spacing: 0) {
            SideRail()
            NavigationStack(path: $model.path) {
                tabContent
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(for: Route.self) { destination($0) }
            }
            .tint(model.theme(for: systemScheme).palette.primary)
            NowPlayingPane()
                .frame(width: 360)
        }
        .ignoresSafeArea(.keyboard)
    }

    /// 中等宽度：内容 + 右侧播放窗格。窄一点时播放窗格收窄到 268。
    private func splitLayout(narrow: Bool) -> some View {
        HStack(spacing: 0) {
            NavigationStack(path: $model.path) {
                tabContent
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(for: Route.self) { destination($0) }
            }
            .tint(model.theme(for: systemScheme).palette.primary)
            NowPlayingPane()
                .frame(width: narrow ? 268 : 320)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomChrome()
        }
        .ignoresSafeArea(.keyboard)
    }

    // MARK: - Tab 内容

    @ViewBuilder
    private var tabContent: some View {
        switch model.tab {
        case .charts: ChartsView()
        case .playlists: PlaylistsView()
        case .search: SearchView()
        case .library: LibraryView()
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .playlist(let item):
            PlaylistDetailView(item: item)
        case .chart(let item):
            PlaylistDetailView(item: item, isChart: true)
        case .liked:
            SongCollectionView(
                title: "我喜欢的音乐",
                subtitle: "本机收藏 · \(model.library.liked.count) 首",
                songs: model.library.liked,
                emptyTitle: "还没有喜欢的歌",
                emptyMessage: "在播放页点爱心，或长按列表里的歌"
            )
        case .recent:
            SongCollectionView(
                title: "最近播放",
                subtitle: "本机记录 · \(model.library.recent.count) 首",
                songs: model.library.recent,
                emptyTitle: "还没有播放记录",
                emptyMessage: "从榜单、歌单或搜索里播一首就会记下来"
            )
        case .downloads:
            SongCollectionView(
                title: "下载",
                subtitle: "保存在 Documents/Downloads",
                songs: model.library.downloaded,
                emptyTitle: "还没有下载",
                emptyMessage: "在歌曲菜单里选「下载到本机」"
            )
        case .localMusic:
            LocalMusicView()
        case .album(let album):
            AlbumDetailView(album: album)
        case .artist(let artist):
            ArtistDetailView(artist: artist)
        case .customPlaylist(let id):
            if let playlist = model.library.playlist(id) {
                SongCollectionView(
                    title: playlist.name,
                    subtitle: (playlist.link?.bound == true ? "已绑定平台歌单 · " : "自建歌单 · ")
                        + "\(playlist.songs.count) 首",
                    songs: playlist.songs,
                    emptyTitle: "歌单还是空的",
                    emptyMessage: "在歌曲菜单里选「加入歌单」，或点右上角绑定平台歌单",
                    playlistID: id
                )
            } else {
                EmptyStateView(icon: "questionmark.folder", title: "歌单不存在", message: "可能已经被删除了")
            }
        case .settingsRoot:
            SettingsView()
        case .settingsSection(let section):
            SettingsDetailView(section: section)
        case .lxSources:
            LxSourceView()
        }
    }
}

// MARK: - 平板左侧导航

struct SideRail: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    model.select(tab)
                } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(model.tab == tab ? theme.palette.primaryContainer : Color.clear)
                                .frame(width: 52, height: 34)
                            Image(systemName: tab.icon)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(model.tab == tab ? theme.palette.onPrimaryContainer : theme.palette.onSurfaceVariant)
                        }
                        Text(tab.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(model.tab == tab ? theme.palette.primary : theme.palette.onSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button {
                model.openSettings()
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 52, height: 34)
                    Text("设置")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 18)
        }
        .padding(.top, 24)
        .frame(width: 92)
        .frame(maxHeight: .infinity)
        .background(theme.palette.surface)
        .overlay(alignment: .trailing) {
            Rectangle().fill(theme.palette.outlineVariant.opacity(0.35)).frame(width: 0.5)
        }
    }
}

// MARK: - 平板右侧播放窗格

struct NowPlayingPane: View {
    @EnvironmentObject private var model: AppModel

    private var theme: AppTheme { model.playerTheme }
    private var player: AudioPlayer { model.player }

    var body: some View {
        ZStack {
            Color(hex: 0x0A1412)
            if let song = player.current {
                VStack(spacing: 0) {
                    Button {
                        model.showPlayer = true
                    } label: {
                        RemoteImage(url: song.cover)
                            .frame(width: 232, height: 232)
                            .clipShape(CookieShape(petals: 9, amplitude: 0.06))
                            .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 46)

                    Text(song.name)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.top, 34)
                    Text(song.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.accent)
                        .lineLimit(1)
                        .padding(.top, 2)

                    VStack(spacing: 6) {
                        Text(player.lyrics.line(at: player.activeLyricIndex)?.text ?? "暂无歌词")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(player.lyrics.line(at: player.activeLyricIndex + 1)?.text ?? "")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.4))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 26)

                    Spacer(minLength: 12)

                    VStack(spacing: 5) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.2))
                                Capsule().fill(theme.palette.accent)
                                    .frame(width: proxy.size.width * CGFloat(player.progress))
                            }
                        }
                        .frame(height: 4)
                        HStack {
                            Text(Int(player.position).secondsMMSS)
                            Spacer()
                            Text(Int(player.duration).secondsMMSS)
                        }
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 24)

                    HStack(spacing: 26) {
                        Button { player.previous() } label: {
                            Image(systemName: "backward.fill").font(.system(size: 17))
                        }
                        Button { player.togglePlay() } label: {
                            ZStack {
                                Circle().fill(.white)
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0x0A1412))
                            }
                            .frame(width: 54, height: 54)
                        }
                        Button { player.next() } label: {
                            Image(systemName: "forward.fill").font(.system(size: 17))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.top, 18)

                    HStack(spacing: 26) {
                        Button { model.showQueue = true } label: { Image(systemName: "list.bullet") }
                        Button { model.showPlayer = true } label: { Image(systemName: "quote.bubble") }
                        Button {
                            model.toggleLike(song)
                        } label: {
                            Image(systemName: model.library.isLiked(song) ? "heart.fill" : "heart")
                        }
                        Button { model.openSettings(.player) } label: { Image(systemName: "slider.horizontal.3") }
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.top, 20)
                    .padding(.bottom, 26)
                }
            } else {
                VStack(spacing: 12) {
                    ZStack {
                        Circle().fill(theme.palette.primary)
                        Image(systemName: "music.note")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(theme.palette.onPrimary)
                    }
                    .frame(width: 92, height: 92)
                    Text("还没有在播放")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("从榜单、歌单或搜索结果开始，播放器会一直留在这里。")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
            }
        }
    }
}
