import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 歌单 / 榜单详情

struct PlaylistDetailView: View {
    let item: PlaylistItem
    var isChart: Bool = false
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var songs: [Song] = []
    @State private var detail: PlaylistItem?
    @State private var loading = true
    @State private var failed = false
    @State private var errorText: String?
    @State private var tint: Color?
    @State private var showPosterWall = false
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var showBatchAdd = false

    private var displayItem: PlaylistItem { detail ?? item }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                topBar
                header
                    .padding(.top, 6)
                actionRow
                    .padding(.horizontal, 20)
                    .padding(.top, 18)

                if loading {
                    LoadingRow().padding(.top, 16)
                } else if failed || songs.isEmpty {
                    EmptyStateView(icon: "music.note", title: "没有拿到歌曲",
                                   message: errorText ?? "网络或接口暂时不可用，稍后重试")
                } else {
                    ForEach(songs.indices, id: \.self) { index in
                        SongRow(
                            song: songs[index],
                            index: isChart ? index + 1 : nil,
                            selecting: selecting,
                            selected: selected.contains(songs[index].id),
                            onTap: {
                                if selecting {
                                    if selected.contains(songs[index].id) { selected.remove(songs[index].id) }
                                    else { selected.insert(songs[index].id) }
                                } else {
                                    model.play(songs, startAt: index)
                                }
                            }
                        )
                        .padding(.vertical, 4)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, 30)
        }
        .background(background)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .task { await loadTint() }
        .sheet(isPresented: $showPosterWall) {
            PosterWallView(title: displayItem.name, songs: songs)
        }
        .sheet(isPresented: $showBatchAdd) {
            AddToPlaylistSheet(songs: songs.filter { selected.contains($0.id) })
                .environmentObject(model)
                .environment(\.appTheme, theme)
        }
        .overlay(alignment: .bottom) {
            if selecting {
                multiSelectBar
            }
        }
    }

    // MARK: - 头部

    private var topBar: some View {
        HStack {
            CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
            Spacer()
            CircleIconButton(icon: selecting ? "checkmark.circle.fill" : "checklist") {
                selecting.toggle()
                selected.removeAll()
            }
            CircleIconButton(icon: "square.grid.2x2") {
                showPosterWall = true
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            Group {
                if isChart {
                    RemoteImage(url: displayItem.cover)
                        .clipShape(ArchShape(bottomCorner: 24))
                } else {
                    RemoteImage(url: displayItem.cover)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
            }
            .frame(width: 128, height: 148)
            .shadow(color: .black.opacity(0.12), radius: 14, y: 5)

            VStack(alignment: .leading, spacing: 6) {
                Text(displayItem.name)
                    .font(.system(size: 23, weight: .semibold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(SourceCatalog.name(displayItem.source)) · \(displayItem.updateFrequency.isEmpty ? "刚刚更新" : displayItem.updateFrequency) / \(displayItem.trackCount) 首")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .lineLimit(2)
                Text("\(songs.count) 首 · 按聚合策略播放")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                Button {
                    model.playAll(songs)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill").font(.system(size: 13, weight: .semibold))
                        Text("播放全部").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(theme.palette.onPrimary)
                    .padding(.horizontal, 20)
                    .frame(height: 46)
                }
                .buttonStyle(.plain)
                Rectangle()
                    .fill(theme.palette.onPrimary.opacity(0.22))
                    .frame(width: 1, height: 46)
                Menu {
                    Button {
                        model.player.repeatMode = .shuffle
                        model.playAll(songs)
                    } label: { Label("随机播放全部", systemImage: "shuffle") }
                    Button {
                        model.player.repeatMode = .sequence
                        model.playAll(songs)
                    } label: { Label("顺序播放全部", systemImage: "list.number") }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.palette.onPrimary)
                        .frame(width: 42, height: 46)
                }
            }
            .background(theme.palette.primary)
            .clipShape(Capsule())

            Button {
                UIPasteboard.general.string = shareLink
                model.showToast("链接已复制")
            } label: {
                Image(systemName: "link")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.palette.onPrimaryContainer)
                    .frame(width: 44, height: 44)
                    .background(theme.palette.primaryContainer, in: Circle())
            }
            .buttonStyle(.plain)

            Button {
                let id = model.library.createPlaylist(named: isChart ? "\(displayItem.name) · 榜单" : displayItem.name)
                model.library.add(songs, to: id)
                model.showToast("已保存到自建歌单")
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.palette.onPrimaryContainer)
                    .frame(width: 44, height: 44)
                    .background(theme.palette.primaryContainer, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(songs.isEmpty)
            Button {
                selecting.toggle()
                selected.removeAll()
            } label: {
                Image(systemName: selecting ? "checkmark.circle.fill" : "checklist")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.palette.onPrimaryContainer)
                    .frame(width: 44, height: 44)
                    .background(theme.palette.primaryContainer, in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()
        }
    }

    private var multiSelectBar: some View {
        HStack(spacing: 10) {
            Button {
                if selected.count == songs.count { selected.removeAll() }
                else { selected = Set(songs.map(\.id)) }
            } label: {
                Text(selected.count == songs.count ? "取消全选" : "全选")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)

            Spacer()
            Text("\(selected.count) 首").font(.system(size: 12)).foregroundStyle(theme.palette.onSurfaceVariant)

            Button {
                let chosen = songs.filter { selected.contains($0.id) }
                for song in chosen { model.library.download(song) }
                model.showToast("已开始下载 \(chosen.count) 首")
                selecting = false
                selected.removeAll()
            } label: {
                Label("下载", systemImage: "arrow.down.circle")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)

            Button {
                showBatchAdd = true
            } label: {
                Label("加入歌单", systemImage: "text.badge.plus")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    private var background: some View {
        ZStack(alignment: .top) {
            theme.palette.surface
            LinearGradient(
                colors: [(tint ?? theme.palette.primary).opacity(0.38), theme.palette.surface.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 420)
        }
        .ignoresSafeArea()
    }

    private var source: String { SourceCatalog.canonical(displayItem.source) }

    private var rawID: String {
        displayItem.id.components(separatedBy: ":").last ?? displayItem.id
    }

    private var shareLink: String {
        switch source {
        case "netease": return "https://music.163.com/#/playlist?id=\(rawID)"
        case "kuwo": return "https://www.kuwo.cn/playlist_detail/\(rawID)"
        case "kugou": return "https://www.kugou.com/yy/special/single/\(rawID).html"
        case "subsonic":
            let server = UserDefaults.standard.string(forKey: "myMusic.subsonic.server") ?? ""
            return "\(server)/rest/getPlaylist.view?id=\(rawID)"
        default: return displayItem.link.isEmpty ? "myMusic://playlist/\(displayItem.id)" : displayItem.link
        }
    }

    @MainActor
    private func load() async {
        loading = true
        failed = false
        let cookie = model.cookie(for: source)
        errorText = nil
        let providerID = ["mhub", "soda", "bodian"].contains(source) ? displayItem.id : rawID
        if isChart || item.extra["kind"] == "toplist" || item.extra["kind"] == "hot" {
            do {
                let value = try await model.chartSongs(for: displayItem)
                if !value.isEmpty {
                    songs = value
                    failed = false
                    loading = false
                    return
                }
                AppLog.shared.warning("榜单", "榜单歌曲为空：source=\(source) id=\(displayItem.id)")
            } catch {
                AppLog.shared.error("榜单", "榜单歌曲加载失败：source=\(source) id=\(displayItem.id)", error)
            }
        }
        if let provider = SourceRegistry.shared.provider(source), provider.info.playlistSongs {
            do {
                let value = try await provider.playlistSongs(cookie: cookie, id: providerID)
                if !value.isEmpty {
                    songs = value
                    failed = false
                } else {
                    errorText = "\(SourceCatalog.name(source)) 返回空列表：歌单可能已删除，或接口被风控"
                }
            } catch {
                errorText = explain(error)
                AppLog.shared.error("详情", "歌单曲目加载失败：source=\(source) id=\(displayItem.id)", error)
            }
        }
        if songs.isEmpty, source == "netease",
                  let result = try? await NetEaseAPI.shared.playlistDetail(id: rawID) {
            let fallbackCover = result.item.cover
            songs = result.songs.map { song in
                var copy = song
                if copy.cover.isEmpty { copy.cover = fallbackCover }
                return copy
            }
            detail = result.item
            failed = songs.isEmpty
        } else if songs.isEmpty {
            failed = true
            if errorText == nil { errorText = "网络或接口暂时不可用，稍后重试" }
        }
        if songs.isEmpty {
            AppLog.shared.error("详情", "没有拿到歌曲：source=\(source) id=\(displayItem.id) kind=\(displayItem.extra["kind"] ?? "-")")
        }
        loading = false
    }

    /// 把底层错误翻成能照着做的提示：登录过期、风控、空列表各有不同处理方式。
    private func explain(_ error: Error) -> String {
        if let providerError = error as? ProviderError {
            switch providerError {
            case .notLoggedIn, .loginRequired:
                return "登录已失效，请在账号页重新登录 \(SourceCatalog.name(source))"
            case .empty:
                return "接口返回空列表：歌单可能已删除，或需要登录后才能查看"
            case .api(let message) where message.contains("风控") || message.contains("403"):
                return "被平台风控拦了：\(message)，过一会儿再试"
            case .api(let message):
                return message
            case .unsupported(let feature):
                return "这个平台不支持读取\(feature)"
            default:
                return providerError.localizedDescription
            }
        }
        return error.localizedDescription
    }

    @MainActor
    private func loadTint() async {
        guard !item.cover.isEmpty else { return }
        guard let image = await ImageStore.shared.image(for: item.cover),
              let color = ColorExtractor.dominantColor(from: image) else { return }
        tint = color
    }
}

// MARK: - 收藏 / 最近 / 下载 / 自建歌单

struct SongCollectionView: View {
    let title: String
    let subtitle: String
    let songs: [Song]
    var emptyTitle = "这里还是空的"
    var emptyMessage = "去榜单或歌单里挑几首吧"
    /// 自建歌单详情传这个，标题栏才会出现「绑定平台歌单」。
    var playlistID: UUID? = nil
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var showBinding = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
                    if let playlistID {
                        CircleIconButton(icon: model.library.playlist(playlistID)?.link?.bound == true
                                         ? "link.circle.fill" : "link", size: 44) {
                            showBinding = true
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 32, weight: .bold))
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                if !songs.isEmpty {
                    HStack {
                        PlayAllChip(title: "播放全部") { model.playAll(songs) }
                        Text("\(songs.count) 首")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                }

                if songs.isEmpty {
                    EmptyStateView(icon: "heart", title: emptyTitle, message: emptyMessage)
                } else {
                    ForEach(songs.indices, id: \.self) { index in
                        SongRow(song: songs[index]) {
                            model.play(songs, startAt: index)
                        }
                        .padding(.vertical, 4)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                }
            }
            .padding(.bottom, 30)
        }
        .background(theme.palette.surface)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showBinding) {
            if let playlistID {
                PlaylistBindingView(playlistID: playlistID, initialProvider: model.sourceID)
                    .environmentObject(model)
                    .environment(\.appTheme, theme)
            }
        }
    }
}

// MARK: - 本地音乐

struct LocalMusicView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @ObservedObject private var matches = LocalMatchStore.shared
    @State private var songs: [Song] = []
    @State private var scanning = false
    @State private var showImporter = false
    @State private var matchingIDs: Set<String> = []
    @State private var matchAllCount = 0
    @State private var matchingAll = false
    @State private var duplicates: [LocalAudioFingerprint.DuplicateGroup] = []
    @State private var checkingDuplicates = false
    @State private var metrics: [String: LocalAudioMetrics] = [:]
    @State private var analyzingAll = false
    @State private var lastDiff: LocalLibrary.ScanDiff?

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
                    CircleIconButton(icon: "square.and.arrow.down") { showImporter = true }
                    CircleIconButton(icon: "sparkles") { autoMatchAll() }
                    CircleIconButton(icon: "waveform.path.ecg") { analyzeAll() }
                    CircleIconButton(icon: "doc.on.doc") { checkDuplicates() }
                    CircleIconButton(icon: "arrow.clockwise") { rescan() }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                VStack(alignment: .leading, spacing: 6) {
                    Text("本地音乐").font(.system(size: 32, weight: .bold))
                    Text("扫描 Music 与 Downloads · \(songs.count) 首")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                    if matchingAll {
                        Text("正在匹配 \(matchAllCount)/\(songs.count)…")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.palette.primary)
                    }
                    if analyzingAll {
                        Text("正在分析响度与节拍…")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.palette.primary)
                    }
                    if let diff = lastDiff, !diff.added.isEmpty || !diff.removed.isEmpty {
                        Text("本次扫描 +\(diff.added.count) / −\(diff.removed.count)，未变 \(diff.unchangedCount)")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Text("可直接从「文件」导入音频；同名 .lrc 会作为歌词。点「匹配平台歌曲」会在已启用音源里按歌名和歌手找对应版本，匹配只改显示与同步引用，不修改文件。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .lineSpacing(3)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                if checkingDuplicates {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text("正在分析本地音频指纹…")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }

                if !duplicates.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("发现 \(duplicates.count) 组重复录音")
                            .font(.system(size: 14, weight: .semibold))
                        ForEach(duplicates) { group in
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(group.songs) { song in
                                    HStack {
                                        Text(song.name).font(.system(size: 12)).lineLimit(1)
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: song.size, countStyle: .file))
                                            .font(.system(size: 10))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                        Button {
                                            deleteLocal(song)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.red)
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                }

                if scanning {
                    LoadingRow()
                } else if songs.isEmpty {
                    EmptyStateView(icon: "folder", title: "还没有本地音乐", message: "点右上角导入，或用「文件」App 把歌放进 myMusic/Music")
                } else {
                    VStack(spacing: 10) {
                        ForEach(songs.indices, id: \.self) { index in
                            let song = songs[index]
                            VStack(alignment: .leading, spacing: 4) {
                                SongRow(song: song) {
                                    model.play(songs, startAt: index)
                                }
                                HStack(spacing: 8) {
                                    if matchingIDs.contains(song.id) {
                                        ProgressView().controlSize(.mini)
                                        Text("正在匹配…").font(.system(size: 10)).foregroundStyle(theme.palette.onSurfaceVariant)
                                    } else if let match = matches.matched(for: song) {
                                        Image(systemName: "link").font(.system(size: 10))
                                            .foregroundStyle(theme.palette.primary)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("已匹配 · \(SourceCatalog.name(match.source)) · \(match.name)")
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(theme.palette.primary)
                                                .lineLimit(1)
                                            Text("\(match.artist) · \(match.album)")
                                                .font(.system(size: 9))
                                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Button("取消匹配") { matches.set(nil, for: song) }
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                    } else {
                                        Image(systemName: "questionmark.circle").font(.system(size: 10))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                        Text("未匹配平台歌曲").font(.system(size: 10))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                        Spacer()
                                        Button("匹配平台歌曲") { autoMatch(song) }
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(theme.palette.primary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.bottom, 3)
                                if let metric = metrics[song.id] {
                                    Text(metric.summary)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(theme.palette.primary)
                                        .padding(.horizontal, 12)
                                        .padding(.bottom, 2)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                }
            }
            .padding(.bottom, 30)
        }
        .background(theme.palette.surface)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.audio],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): model.showToast("导入失败：\(error.localizedDescription)")
            }
        }
        .task { rescan() }
    }

    private func checkDuplicates() {
        guard !checkingDuplicates else { return }
        checkingDuplicates = true
        let list = songs
        Task { @MainActor in
            duplicates = await Task.detached(priority: .utility) {
                LocalAudioFingerprint.duplicateGroups(list)
            }.value
            checkingDuplicates = false
            model.showToast(duplicates.isEmpty ? "没有发现重复录音" : "发现 \(duplicates.count) 组重复录音")
        }
    }

    private func deleteLocal(_ song: Song) {
        guard let path = song.localPath else { return }
        try? FileManager.default.removeItem(atPath: path)
        duplicates = duplicates.compactMap { group in
            var next = group
            next.songs.removeAll { $0.id == song.id }
            return next.songs.count > 1 ? next : nil
        }
        rescan()
    }

    @MainActor
    private func rescan() {
        scanning = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            let diff = LocalLibrary.scanWithDiff(previous: songs)
            songs = diff.songs
            lastDiff = diff
            var cached: [String: LocalAudioMetrics] = [:]
            for song in diff.songs {
                if let metric = LocalAudioAnalyzer.cachedMetrics(for: song) { cached[song.id] = metric }
            }
            metrics = cached
            scanning = false
        }
    }

    private func analyzeAll() {
        guard !analyzingAll, !songs.isEmpty else { return }
        analyzingAll = true
        let list = songs
        Task { @MainActor in
            for song in list {
                guard !Task.isCancelled else { break }
                if let metric = try? await Task.detached(priority: .utility, operation: {
                    try LocalAudioAnalyzer.analyze(song: song)
                }).value {
                    metrics[song.id] = metric
                }
            }
            analyzingAll = false
            model.showToast("已完成 \(metrics.count)/\(list.count) 首响度与节拍分析")
        }
    }

    private func importFiles(_ urls: [URL]) {
        LocalLibrary.ensureDirectories()
        var imported = 0
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension
            guard !ext.isEmpty else { continue }
            let base = url.deletingPathExtension().lastPathComponent
            var target = LocalLibrary.musicDirectory.appendingPathComponent(
                LocalLibrary.safeFileName(base, ext: ext)
            )
            if FileManager.default.fileExists(atPath: target.path) {
                target = LocalLibrary.musicDirectory.appendingPathComponent(
                    LocalLibrary.safeFileName("\(base)-\(UUID().uuidString.prefix(6))", ext: ext)
                )
            }
            do {
                try FileManager.default.copyItem(at: url, to: target)
                imported += 1
            } catch {
                model.showToast("导入 \(base) 失败：\(error.localizedDescription)")
            }
        }
        if imported > 0 {
            model.showToast("已导入 \(imported) 首本地音乐")
            rescan()
        }
    }

    private func autoMatch(_ song: Song) {
        guard !matchingIDs.contains(song.id) else { return }
        matchingIDs.insert(song.id)
        Task { @MainActor in
            let matched = await matches.autoMatch(song, cookieProvider: { model.cookie(for: $0) })
            matchingIDs.remove(song.id)
            if let matched {
                model.showToast("已匹配：\(matched.name) · \(matched.artist)")
            } else {
                model.showToast("没有找到可靠匹配，可先补全标签")
            }
        }
    }

    private func autoMatchAll() {
        guard !matchingAll else { return }
        matchingAll = true
        matchAllCount = 0
        Task { @MainActor in
            for song in songs where matches.matched(for: song) == nil {
                matchAllCount += 1
                _ = await matches.autoMatch(song, cookieProvider: { model.cookie(for: $0) })
            }
            matchingAll = false
            model.showToast("匹配完成：\(matches.matches.count) 首已关联")
        }
    }
}
