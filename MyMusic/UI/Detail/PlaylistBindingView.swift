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
    @State private var loading = false
    @State private var message: String?
    @State private var linkText = ""
    @State private var resolving = false

    init(playlistID: UUID, initialProvider: String) {
        self.playlistID = playlistID
        _providerID = State(initialValue: initialProvider)
    }

    private var playlist: CustomPlaylist? { model.library.playlist(playlistID) }
    private var loggedIn: Bool { model.isLoggedIn(providerID) }

    var body: some View {
        NavigationView {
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
                    .onChange(of: providerID) { _ in items = [] }
                }

                SettingsCard(title: "我的歌单") {
                    if !loggedIn {
                        Text("\(SourceCatalog.name(providerID)) 未登录，登录后可以读取账号里的歌单。")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    } else if loading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取…").font(.system(size: 12))
                        }
                    } else if items.isEmpty {
                        Text("没有读到歌单，可以粘贴链接绑定。")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(items.prefix(30)) { item in
                                Button {
                                    bind(item)
                                } label: {
                                    HStack(spacing: 10) {
                                        RemoteImage(url: item.cover)
                                            .frame(width: 40, height: 40)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                            Text("\(item.trackCount) 首 · \(item.creator)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                        }
                                        Spacer()
                                        Image(systemName: "link.badge.plus")
                                            .foregroundStyle(theme.palette.primary)
                                    }
                                    .padding(.vertical, 7)
                                }
                                .buttonStyle(.plain)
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
                                .disabled(!loggedIn || loading)
                        }
                        .font(.system(size: 13))
                    }
                }

                if let message {
                    Text(message).font(.system(size: 12)).foregroundStyle(.orange)
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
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

    private func boundCard(_ link: PlaylistLink) -> some View {
        SettingsCard(title: "已绑定") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    RemoteImage(url: link.cover.isEmpty ? nil : link.cover)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(SourceCatalog.name(link.provider)) · \(link.id)")
                            .font(.system(size: 13, weight: .semibold))
                        Text(link.syncedAt.map { "上次刷新 " + relative($0) } ?? "还没刷新过")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                }
                HStack(spacing: 10) {
                    Button("刷新曲目") { refresh(link) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!loggedIn || loading)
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

    private func load() {
        guard loggedIn, !loading else { return }
        loading = true
        Task {
            defer { loading = false }
            guard let provider = SourceRegistry.shared.provider(providerID) else { return }
            do {
                items = try await provider.userPlaylists(cookie: model.cookie(for: providerID), page: 1, limit: 100)
            } catch {
                message = "读取歌单失败：\(error.localizedDescription)"
            }
        }
    }

    private func bind(_ item: PlaylistItem) {
        model.library.bind(playlistID, to: PlaylistLink(provider: item.source.isEmpty ? providerID : item.source,
                                                       id: item.id, cover: item.cover))
        model.showToast("已绑定「\(item.name)」")
        refresh()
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
                    model.library.bind(playlistID, to: PlaylistLink(provider: source, id: parsed.id, cover: songs.first?.cover ?? ""))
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
        guard let target, target.bound else { return }
        loading = true
        Task {
            defer { loading = false }
            let id = SourceCatalog.canonical(target.provider)
            guard let provider = SourceRegistry.shared.provider(id) else { return }
            do {
                let songs = try await provider.playlistSongs(cookie: model.cookie(for: id), id: target.id)
                let added = model.library.mergePlatformTracks(songs, into: playlistID)
                model.showToast(added > 0 ? "已并入 \(added) 首新歌" : "已是最新，没有新增曲目")
                dismiss()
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
