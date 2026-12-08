import SwiftUI
import UIKit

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
                    EmptyStateView(icon: "music.note", title: "没有拿到歌曲", message: "网络或接口暂时不可用，稍后重试")
                } else {
                    VStack(spacing: 8) {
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
                        }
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
        let providerID = source == "mhub" ? item.id : rawID
        if item.extra["kind"] == "hot",
           let value = try? await model.chartSongs(for: item), !value.isEmpty {
            songs = value
            failed = false
        } else if let provider = SourceRegistry.shared.provider(source),
           provider.info.playlistSongs,
           let value = try? await provider.playlistSongs(cookie: cookie, id: providerID),
           !value.isEmpty {
            songs = value
            failed = false
        } else if source == "netease",
                  let result = try? await NetEaseAPI.shared.playlistDetail(id: rawID) {
            let fallbackCover = result.item.cover
            songs = result.songs.map { song in
                var copy = song
                if copy.cover.isEmpty { copy.cover = fallbackCover }
                return copy
            }
            detail = result.item
            failed = songs.isEmpty
        } else {
            failed = true
        }
        loading = false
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
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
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
                    VStack(spacing: 8) {
                        ForEach(songs.indices, id: \.self) { index in
                            SongRow(song: songs[index]) {
                                model.play(songs, startAt: index)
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
    }
}

// MARK: - 本地音乐

struct LocalMusicView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var songs: [Song] = []
    @State private var scanning = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
                    CircleIconButton(icon: "arrow.clockwise") { rescan() }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                VStack(alignment: .leading, spacing: 6) {
                    Text("本地音乐").font(.system(size: 32, weight: .bold))
                    Text("扫描「文件」App 中 myMusic/Music 与 Downloads 目录 · \(songs.count) 首")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Text("把 mp3 / m4a / flac / wav 放进 Documents/Music；同名 .lrc 会作为歌词。标题、歌手优先读文件标签。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .lineSpacing(3)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                if scanning {
                    LoadingRow()
                } else if songs.isEmpty {
                    EmptyStateView(icon: "folder", title: "还没有本地音乐", message: "用「文件」App 打开 myMusic 文件夹，把歌拖进 Music 目录，再点右上角刷新")
                } else {
                    VStack(spacing: 8) {
                        ForEach(songs.indices, id: \.self) { index in
                            SongRow(song: songs[index]) {
                                model.play(songs, startAt: index)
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
        .task { rescan() }
    }

    @MainActor
    private func rescan() {
        scanning = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            songs = LocalLibrary.scan()
            scanning = false
        }
    }
}
