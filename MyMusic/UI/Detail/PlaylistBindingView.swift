import SwiftUI

/// 自建歌单的「绑定平台歌单」面板：拉取账号里的歌单直接绑定，或者粘贴链接解析后绑定。
/// 绑定只记 provider / id / cover，曲目不复制平台数据；点「刷新」才把平台曲目并进来。
struct PlaylistBindingView: View {
    let playlistID: UUID
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var providerID: String
    @State private var items: [PlaylistItem] = []
    @State private var boards: [TopList] = []
    @State private var boardHint: String?
    @State private var loadingMine = false
    @State private var loadingBoards = false
    @State private var linkText = ""
    @State private var resolving = false
    @State private var message: String?

    init(playlistID: UUID, initialProvider: String) {
        self.playlistID = playlistID
        _providerID = State(initialValue: initialProvider)
    }

    private var playlist: CustomPlaylist? { model.library.playlist(playlistID) }
    private var loggedIn: Bool { model.isLoggedIn(providerID) }
    private var providerName: String { SourceCatalog.name(providerID) }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    if let link = playlist?.link, link.bound {
                        boundCard(link)
                    }

                    SettingsCard(title: "选择平台") {
                        Picker("音源", selection: $providerID) {
                            ForEach(SourceCatalog.all.filter { $0.id != "local" }) { item in
                                Text(item.name).tag(item.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: providerID) { _ in
                            items = []
                            boards = []
                            boardHint = nil
                            message = nil
                            load()
                        }
                    }

                    SettingsCard(title: "我的歌单") {
                        if loadingMine {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在读取…").font(.system(size: 12))
                            }
                        } else if items.isEmpty {
                            Text(loggedIn
                                 ? "\(providerName) 没有返回账号歌单，可以绑定下面的平台榜单，或粘贴链接。"
                                 : "\(providerName) 未登录，登录后可以读取账号里的歌单；也可以直接绑定平台榜单。")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(items.prefix(30)) { item in
                                    bindRow(name: item.name, cover: item.cover,
                                            subtitle: "\(item.trackCount) 首 · \(item.creator)") {
                                        bindPlaylist(item)
                                    }
                                }
                            }
                        }
                    }

                    if !boards.isEmpty || loadingBoards {
                        SettingsCard(title: "平台榜单（可直接绑定）") {
                            if loadingBoards {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("正在读取榜单…").font(.system(size: 12))
                                }
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(boards.prefix(20)) { board in
                                        bindRow(name: board.name, cover: board.cover,
                                                subtitle: board.updateFrequency.isEmpty ? "平台榜单" : board.updateFrequency) {
                                            bindBoard(board)
                                        }
                                    }
                                }
                                if let boardHint {
                                    Text(boardHint)
                                        .font(.system(size: 11))
                                        .foregroundStyle(theme.palette.onSurfaceVariant)
                                        .padding(.top, 6)
                                }
                            }
                        }
                    }

                    SettingsCard(title: "粘贴歌单链接") {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("https://music.163.com/playlist?id=…", text: $linkText)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            HStack {
                                Button(resolving ? "解析中…" : "解析并绑定") { resolveLink() }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(linkText.trimmingCharacters(in: .whitespaces).isEmpty || resolving)
                                Button("读取我的歌单") { load() }
                                    .buttonStyle(.bordered)
                                    .disabled(loadingMine)
                            }
                            .font(.system(size: 13))
                        }
                    }

                    if let message {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                    }

                    Spacer(minLength: 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .navigationTitle("绑定平台歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { load() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(playlist?.name ?? "自建歌单")
                .font(.system(size: 18, weight: .bold))
            Text("绑定后可以随时刷新平台曲目，本地编辑不会被冲掉")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
        }
    }

    private func bindRow(name: String, cover: String, subtitle: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RemoteImage(url: cover.isEmpty ? nil : cover)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
                Spacer()
                Image(systemName: "link.badge.plus")
                    .foregroundStyle(theme.palette.primary)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func boundCard(_ link: PlaylistLink) -> some View {
        SettingsCard(title: "已绑定") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    RemoteImage(url: link.cover.isEmpty ? nil : link.cover)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(SourceCatalog.name(link.provider)) · \(link.kind == "toplist" ? "榜单" : "歌单") \(link.id)")
                            .font(.system(size: 13, weight: .semibold))
                        Text(link.syncedAt.map { "上次刷新 " + relative($0) } ?? "还没刷新过")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                }
                HStack(spacing: 10) {
                    Button("刷新曲目") { refresh(link) }
                        .buttonStyle(.borderedProminent)
                        .disabled(loadingMine)
                    Button("解除绑定") {
                        model.library.unbind(playlistID)
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                }
                .font(.system(size: 13))
            }
        }
    }

    // MARK: - 数据

    private func load() {
        guard !loadingMine else { return }
        loadingMine = true
        boards = []
        boardHint = nil
        Task { @MainActor in
            defer { loadingMine = false }
            guard let provider = SourceRegistry.shared.provider(providerID) else {
                message = "这个平台的适配器没有注册"
                return
            }
            if loggedIn {
                do {
                    items = try await provider.userPlaylists(cookie: model.cookie(for: providerID),
                                                             page: 1, limit: 100)
                    if items.isEmpty { items = [] }
                } catch {
                    items = []
                    message = "读取账号歌单失败：\(error.localizedDescription)"
                }
            } else {
                items = []
            }
            loadBoards(provider: provider)
        }
    }

    /// 账号歌单读不到时，榜单是最稳的兜底：酷我/咪咕/酷狗都有公开榜单接口，
    /// 而且榜单 id 能直接喂给 topListSongs 拿真实曲目。
    private func loadBoards(provider: MusicSourceProvider) {
        guard provider.info.topLists else { return }
        loadingBoards = true
        Task { @MainActor in
            defer { loadingBoards = false }
            do {
                boards = try await provider.topLists(cookie: model.cookie(for: providerID))
                if boards.isEmpty { boardHint = "\(providerName) 暂时没有返回可绑定的榜单" }
            } catch {
                boards = []
                boardHint = "榜单读取失败：\(error.localizedDescription)"
            }
        }
    }

    private func bindPlaylist(_ item: PlaylistItem) {
        model.library.bind(playlistID, to: PlaylistLink(provider: item.source.isEmpty ? providerID : item.source,
                                                       id: item.id, cover: item.cover, kind: "playlist"))
        model.showToast("已绑定「\(item.name)」，正在拉取曲目")
        refresh(playlist?.link)
        dismiss()
    }

    private func bindBoard(_ board: TopList) {
        model.library.bind(playlistID, to: PlaylistLink(provider: board.source.isEmpty ? providerID : board.source,
                                                       id: board.id, cover: board.cover, kind: "toplist"))
        model.showToast("已绑定榜单「\(board.name)」，正在拉取曲目")
        refresh(playlist?.link)
        dismiss()
    }

    private func resolveLink() {
        let text = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        resolving = true
        Task {
            defer { resolving = false }
            // 先用通用链接识别：网易云/QQ/酷我/咪咕/酷狗的歌单链接都能直接拿到 platform + id，
            // 不必依赖各 provider 自己的 parsePlaylist（多数平台没实现那个方法）。
            if let parsed = LinkParser.parse(text), parsed.kind == .playlist {
                let source = SourceCatalog.canonical(parsed.source)
                guard let provider = SourceRegistry.shared.provider(source) else {
                    message = "这个平台不支持歌单"
                    return
                }
                do {
                    let songs = try await provider.playlistSongs(cookie: model.cookie(for: source), id: parsed.id)
                    guard !songs.isEmpty else {
                        message = "这个歌单没有拿到曲目，可能已删除或需要登录"
                        return
                    }
                    model.library.bind(playlistID, to: PlaylistLink(provider: source, id: parsed.id,
                                                                    cover: songs.first?.cover ?? ""))
                    model.library.mergePlatformTracks(songs, into: playlistID, replaceOrder: true)
                    model.showToast("已绑定并导入 \(songs.count) 首")
                    dismiss()
                } catch {
                    message = "读取歌单失败：\(error.localizedDescription)"
                }
                return
            }
            guard let provider = SourceRegistry.shared.provider(providerID) else { return }
            do {
                let result = try await provider.parsePlaylist(cookie: model.cookie(for: providerID), link: text)
                guard let item = result.playlist else { throw ProviderError.unsupported("这个链接不是歌单") }
                model.library.bind(playlistID, to: PlaylistLink(provider: item.source.isEmpty ? providerID : item.source,
                                                               id: item.id, cover: item.cover))
                model.library.mergePlatformTracks(result.songs, into: playlistID, replaceOrder: true)
                model.showToast("已绑定并导入 \(result.songs.count) 首")
                dismiss()
            } catch {
                message = "解析失败：\(error.localizedDescription)"
            }
        }
    }

    private func refresh(_ link: PlaylistLink? = nil) {
        let target = link ?? playlist?.link
        guard let target, target.bound, !loadingMine else { return }
        loadingMine = true
        Task { @MainActor in
            defer { loadingMine = false }
            let id = SourceCatalog.canonical(target.provider)
            guard let provider = SourceRegistry.shared.provider(id) else { return }
            do {
                let songs: [Song]
                if target.kind == "toplist", provider.info.topListSongs {
                    songs = try await provider.topListSongs(cookie: model.cookie(for: id), id: target.id)
                } else {
                    songs = try await provider.playlistSongs(cookie: model.cookie(for: id), id: target.id)
                }
                guard !songs.isEmpty else {
                    message = "没有拿到曲目：歌单可能已删除，或登录态/接口被风控。已保留原有曲目。"
                    return
                }
                let added = model.library.mergePlatformTracks(songs, into: playlistID)
                model.showToast(added > 0 ? "已并入 \(added) 首新歌" : "已是最新，共 \(songs.count) 首")
            } catch {
                message = "刷新失败：\(error.localizedDescription)"
            }
        }
    }

    private func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
