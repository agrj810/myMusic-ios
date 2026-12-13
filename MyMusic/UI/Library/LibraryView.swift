import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var showCreate = false
    @State private var exportDocument: PlaylistTransferDocument?
    @State private var showExporter = false
    @State private var newName = ""
    @State private var localCount = 0
    @State private var platformPlaylists: [PlaylistItem] = []
    @State private var loadingPlatform = false

    private var platformLoggedIn: Bool {
        guard model.isLoggedIn(model.sourceID),
              let info = SourceRegistry.shared.provider(model.sourceID)?.info else { return false }
        return info.userPlaylists
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageHeader(title: "我的", subtitle: "本机音乐库 · 未连接同步") {
                    HStack(spacing: 2) {
                        CircleIconButton(icon: "cloud") {
                            model.push(.settingsSection(.sync))
                        }
                        CircleIconButton(icon: "gearshape") {
                            model.openSettings()
                        }
                    }
                }
                .padding(.top, 4)

                bento
                    .padding(.horizontal, 20)
                    .padding(.top, 18)

                VStack(spacing: 10) {
                    LibraryRow(icon: "music.note", title: "本地音乐", subtitle: "扫描设备里的歌，优先读同名 .lrc 歌词") {
                        model.push(.localMusic)
                    }
                    LibraryRow(icon: "gift", title: "汽水天天送会员", subtitle: "登录汽水音乐后可查询与领取当天 VIP") {
                        model.push(.settingsSection(.accounts))
                    }
                    LibraryRow(icon: "icloud.and.arrow.up", title: "把音乐库同步到云端", subtitle: "WebDAV / Gist / Gitee 同步自建歌单与喜欢") {
                        model.push(.settingsSection(.sync))
                    }
                    LibraryRow(icon: "externaldrive.badge.icloud", title: "云端副本", subtitle: "把本机下载的音频上传到 WebDAV") {
                        model.push(.settingsSection(.cloud))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)

                if platformLoggedIn {
                    HStack {
                        Text("\(SourceCatalog.name(model.sourceID))歌单").font(.system(size: 18, weight: .semibold))
                        Spacer()
                        if loadingPlatform {
                            ProgressView().controlSize(.mini)
                        } else {
                            Button {
                                Task { await loadPlatformPlaylists() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)

                    if platformPlaylists.isEmpty {
                        Text(loadingPlatform ? "正在读取账号歌单…" : "没有读到\(SourceCatalog.name(model.sourceID))歌单，点刷新重试")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(platformPlaylists) { playlist in
                                Button {
                                    model.push(.playlist(playlist))
                                } label: {
                                    HStack(spacing: 12) {
                                        RemoteImage(url: playlist.cover)
                                            .frame(width: 52, height: 52)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(playlist.name)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(theme.palette.onSurface)
                                                .lineLimit(1)
                                            Text("\(playlist.trackCount) 首 · \(playlist.creator.isEmpty ? "网易云" : playlist.creator)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.6))
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        let id = model.library.createPlaylist(named: playlist.name)
                                        let provider = SourceRegistry.shared.provider("netease")
                                        let cookie = model.cookie(for: "netease")
                                        Task { @MainActor in
                                            guard let provider,
                                                  let songs = try? await provider.playlistSongs(cookie: cookie,
                                                                                                id: playlist.id) else {
                                                model.showToast("已建歌单，但歌曲读取失败")
                                                return
                                            }
                                            model.library.add(songs, to: id)
                                            model.showToast("已保存到自建歌单「\(playlist.name)」")
                                        }
                                    } label: { Label("保存到自建歌单", systemImage: "text.badge.plus") }
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    }
                }

                HStack {
                    Text("自建歌单").font(.system(size: 18, weight: .semibold))
                    Spacer()
                    Button {
                        showCreate = true
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(theme.palette.primaryContainer)
                            Image(systemName: "plus")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(theme.palette.onPrimaryContainer)
                        }
                        .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)

                if model.library.playlists.isEmpty {
                    EmptyStateView(icon: "music.note.list", title: "还没有自建歌单", message: "点右上角的 + 建一个，再把喜欢的歌加进来")
                } else {
                    VStack(spacing: 8) {
                        ForEach(model.library.playlists) { playlist in
                            Button {
                                model.push(.customPlaylist(playlist.id))
                            } label: {
                                HStack(spacing: 12) {
                                    PlaylistCollageView(covers: playlist.songs.prefix(4).map(\.cover))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(playlist.name)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(theme.palette.onSurface)
                                        Text("\(playlist.songs.count) 首 · 自建")
                                            .font(.system(size: 12))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.6))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { exportPlaylist(playlist) } label: {
                                    Label("导出这个歌单", systemImage: "square.and.arrow.up")
                                }
                                Button(role: .destructive) {
                                    model.library.deletePlaylist(playlist.id)
                                } label: { Label("删除歌单", systemImage: "trash") }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                }

                HStack(spacing: 6) {
                    Image(systemName: "internaldrive")
                    Text("本地文件 \(localCount) 个 · 播放缓存可在设置里清理")
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.75))
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 30)
            }
        }
        .background(theme.palette.surface)
        .task {
            localCount = LocalLibrary.scan().count
            await loadPlatformPlaylists()
        }
        .onChange(of: model.sourceID) { _ in
            platformPlaylists = []
            Task { await loadPlatformPlaylists() }
        }
        .fileExporter(isPresented: $showExporter, document: exportDocument,
                      contentType: .json, defaultFilename: "myMusic-playlist.json") { result in
            switch result {
            case .success: model.showToast("歌单已导出")
            case .failure(let error): model.showToast("导出失败：\(error.localizedDescription)")
            }
        }
        .alert("新建歌单", isPresented: $showCreate) {
            TextField("歌单名称", text: $newName)
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                model.library.createPlaylist(named: name)
                newName = ""
                model.showToast("已新建「\(name)」")
            }
            Button("取消", role: .cancel) { newName = "" }
        } message: {
            Text("歌单只保存在本机，后续可接入同步。")
        }
    }

    private func exportPlaylist(_ playlist: CustomPlaylist) {
        do {
            let data = try PlaylistTransfer.exportJSON(liked: [], playlists: [playlist])
            exportDocument = PlaylistTransferDocument(data: data)
            showExporter = true
        } catch {
            model.showToast("导出失败：\(error.localizedDescription)")
        }
    }

    private func loadPlatformPlaylists() async {
        guard platformLoggedIn, !loadingPlatform else { return }
        loadingPlatform = true
        defer { loadingPlatform = false }
        guard let provider = SourceRegistry.shared.provider(model.sourceID) else { return }
        do {
            platformPlaylists = try await provider.userPlaylists(cookie: model.cookie(for: model.sourceID),
                                                                 page: 1, limit: 100)
        } catch {
            model.showToast("读取\(SourceCatalog.name(model.sourceID))歌单失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Bento

    private var bento: some View {
        HStack(spacing: 10) {
            Button {
                model.push(.liked)
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack {
                        Circle().fill(theme.palette.primary)
                        Image(systemName: "heart.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(theme.palette.onPrimary)
                    }
                    .frame(width: 58, height: 58)
                    Spacer(minLength: 4)
                    Text("\(model.library.liked.count)")
                        .font(.system(size: 42, weight: .bold))
                        .foregroundStyle(theme.palette.onPrimaryContainer)
                        .monospacedDigit()
                    Text("首喜欢的歌")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.onPrimaryContainer.opacity(0.85))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 196)
                .background(theme.palette.primaryContainer.opacity(0.78))
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(spacing: 10) {
                Button {
                    model.push(.recent)
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("最近播放")
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        Text("今天 \(model.library.todayRecentCount) 首")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 93)
                    .background(theme.palette.secondaryContainer.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    model.push(.downloads)
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("下载")
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        Text(model.library.downloaded.isEmpty ? "还没有下载" : "\(model.library.downloaded.count) 首")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 93)
                    .background(theme.palette.surfaceContainerHigh.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct LibraryRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(theme.palette.primaryContainer.opacity(0.9))
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(theme.palette.onPrimaryContainer)
                }
                .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.palette.onSurface)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.6))
            }
            .padding(14)
            .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
