import SwiftUI

enum BrowseMode: String, CaseIterable, Identifiable {
    case recommend = "推荐"
    case category = "分类"
    case listening = "听歌模式"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .recommend: return "sparkles"
        case .category: return "square.grid.2x2"
        case .listening: return "headphones"
        }
    }
}

struct PlaylistsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var mode: BrowseMode = .recommend
    @State private var selectedCategory: String?
    @State private var categoryItems: [PlaylistItem] = []
    @State private var loadingCategory = false
    @State private var loadingRandom = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageHeader(title: "歌单", subtitle: "\(SourceRegistry.shared.providerName(model.sourceID)) · 为你推荐") {
                    CircleIconButton(icon: "magnifyingglass") {
                        model.select(.search)
                    }
                }
                .padding(.top, 4)

                SourceChips(scope: .playlists).padding(.top, 14)

                HStack(spacing: 8) {
                    ForEach(BrowseMode.allCases) { entry in
                        ModePill(title: entry.rawValue, icon: entry.icon, selected: mode == entry) {
                            withAnimation(.easeOut(duration: 0.2)) { mode = entry }
                            if entry == .category { model.loadCategories() }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Group {
                    switch mode {
                    case .recommend: recommendContent
                    case .category: categoryContent
                    case .listening: listeningContent
                    }
                }
                .padding(.top, 18)
                .padding(.bottom, 30)
            }
        }
        .background(theme.palette.surface)
        .task(id: model.sourceRevision) {
            model.loadRecommended()
            model.loadCategories()
            model.loadListeningModes()
        }
        .onChange(of: model.sourceID) { _ in
            selectedCategory = nil
            categoryItems = []
            model.listeningModes = []
            model.loadListeningModes(force: true)
        }
    }

    // MARK: - 推荐

    @ViewBuilder
    private var recommendContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            randomListenBanner
                .padding(.horizontal, 20)

            HStack {
                Text("编辑推荐").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button {
                    model.loadRecommended(force: true)
                } label: {
                    HStack(spacing: 4) {
                        Text("换一批")
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.palette.primary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)

            if model.recommendedLoading && model.recommended.isEmpty {
                LoadingRow()
            } else if model.recommended.isEmpty {
                EmptyStateView(icon: "sparkles", title: "这个音源暂时没有推荐歌单",
                              message: "可以在上方切换到网易云、云听、Subsonic 等支持歌单的音源")
            } else if let featured = model.recommended.first {
                FeaturedPlaylistCard(item: featured) {
                    model.push(.playlist(featured))
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
            }

            Text("为你推荐")
                .font(.system(size: 18, weight: .semibold))
                .padding(.horizontal, 20)
                .padding(.top, 26)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 16
            ) {
                ForEach(model.recommended.dropFirst()) { item in
                    PlaylistCard(item: item) { model.push(.playlist(item)) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
    }

    private var randomListenBanner: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(theme.palette.onPrimaryContainer.opacity(0.12))
                Image(systemName: "headphones")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(theme.palette.onPrimaryContainer)
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text("随便听听").font(.system(size: 20, weight: .semibold))
                Text("按当前平台的听歌模式直接开播")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onPrimaryContainer.opacity(0.78))
            }
            Spacer(minLength: 4)
            Button {
                randomListen()
            } label: {
                ZStack {
                    Circle().fill(theme.palette.primary)
                    if loadingRandom {
                        ProgressView().tint(theme.palette.onPrimary)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.palette.onPrimary)
                    }
                }
                .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .disabled(loadingRandom)
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [theme.palette.primaryContainer, theme.palette.secondaryContainer],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: - 分类

    @ViewBuilder
    private var categoryContent: some View {
        if model.categories.isEmpty {
            EmptyStateView(icon: "square.grid.2x2", title: "这个音源没有分类",
                          message: "当前音源未提供歌单分类，切换到网易云或云听试试")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(model.categories) { category in
                    Button {
                        selectedCategory = category.name
                        loadCategory(category.name, group: category.group)
                    } label: {
                        Text(category.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(selectedCategory == category.name
                                              ? theme.palette.onPrimary
                                              : theme.palette.onSurfaceVariant)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .fill(selectedCategory == category.name
                                          ? theme.palette.primary
                                          : theme.palette.surfaceContainerLow)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)

            if loadingCategory {
                LoadingRow()
            } else if categoryItems.isEmpty {
                EmptyStateView(icon: "square.grid.2x2", title: "选择一个分类", message: "点上面的分类，看看大家都在听什么")
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 16
                ) {
                    ForEach(categoryItems) { item in
                        PlaylistCard(item: item) { model.push(.playlist(item)) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
            }
        }
    }

    // MARK: - 听歌模式

    private var listeningContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.currentListeningProvider == nil {
                EmptyStateView(
                    icon: "headphones",
                    title: "当前音源没有听歌模式",
                    message: "上游的听歌模式来自咪咕、汽水与 QQ 电台。咪咕已接入，切换过去即可按场景直接起播。"
                )
                PlayAllChip(title: "切换到咪咕音乐") { model.selectSource("migu") }
                    .padding(.horizontal, 20)
            } else if model.listeningLoading {
                LoadingRow()
                    .padding(.horizontal, 20)
            } else if let error = model.listeningError, model.listeningModes.isEmpty {
                EmptyStateView(icon: "headphones", title: "没有拿到听歌模式", message: error)
                HStack(spacing: 10) {
                    PlayAllChip(title: "重试") { model.loadListeningModes(force: true) }
                    if model.sourceID == "migu" {
                        PlayAllChip(title: "登录咪咕") { model.push(.settingsSection(.sources)) }
                    }
                }
                .padding(.horizontal, 20)
            } else {
                ForEach(groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group)
                            .font(.system(size: 18, weight: .semibold))
                            .padding(.horizontal, 20)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                                  spacing: 14) {
                            ForEach(model.listeningModes.filter { $0.group == group }) { mode in
                                Button { model.playListeningMode(mode) } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ZStack(alignment: .bottomTrailing) {
                                            RemoteImage(url: mode.cover)
                                                .frame(maxWidth: .infinity)
                                                .frame(height: 106)
                                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(theme.palette.onPrimary)
                                                .frame(width: 34, height: 34)
                                                .background(Circle().fill(theme.palette.primary))
                                                .padding(8)
                                        }
                                        Text(mode.name)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(theme.palette.onSurface)
                                            .lineLimit(1)
                                        Text(mode.subtitle.isEmpty ? "直接开播推荐流" : mode.subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
        }
    }

    private var groups: [String] {
        var order: [String] = []
        for mode in model.listeningModes where !order.contains(mode.group) {
            order.append(mode.group)
        }
        return order
    }

    // MARK: - 动作

    private func loadCategory(_ name: String, group: String = "") {
        loadingCategory = true
        categoryItems = []
        Task { @MainActor in
            defer { loadingCategory = false }
            categoryItems = await model.loadCategory(name, group: group)
            if categoryItems.isEmpty { model.showToast("这个分类暂时没有内容") }
        }
    }

    private func randomListen() {
        guard !loadingRandom else { return }
        loadingRandom = true
        Task { @MainActor in
            defer { loadingRandom = false }
            let pool = model.recommended
            guard let pick = pool.randomElement(),
                  let songs = try? await model.playlistSongs(for: pick),
                  !songs.isEmpty else {
                model.showToast("暂时没有拿到可播放的歌单")
                return
            }
            model.playAll(songs)
        }
    }
}

// MARK: - 小控件

struct ModePill: View {
    let title: String
    let icon: String
    let selected: Bool
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(selected ? theme.palette.onPrimary : theme.palette.onSurfaceVariant)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(selected ? theme.palette.primary : theme.palette.surfaceContainerLow)
            )
        }
        .buttonStyle(.plain)
    }
}

struct FeaturedPlaylistCard: View {
    let item: PlaylistItem
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: item.cover)
                    .frame(maxWidth: .infinity)
                    .frame(height: 186)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.12), .black.opacity(0.62)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("编辑推荐 · \(item.playCountText) 次播放")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.82))
                    Text(item.name)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
                .padding(16)
            }
            .frame(height: 186)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
