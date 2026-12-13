import SwiftUI

struct SearchView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case song = "单曲"
        case playlist = "歌单"
        case album = "专辑"
        case artist = "歌手"

        var id: String { rawValue }
        var type: SearchType {
            switch self {
            case .song: return .song
            case .playlist: return .playlist
            case .album: return .album
            case .artist: return .artist
            }
        }
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var keyword = ""
    @State private var tab: Tab = .song
    @State private var results: SearchResults?
    @State private var searching = false
    @State private var hasSearched = false
    @State private var loadedTabs: Set<Tab> = []
    @State private var loadingTabs: Set<Tab> = []
    @State private var searchGeneration = UUID()
    @State private var searchTask: Task<Void, Never>?
    @State private var showVoiceSearch = false
    @State private var showRecognition = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                searchField
                    .padding(.horizontal, 20)
                    .padding(.top, 18)

                tabBar
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                if hasSearched {
                    resultsContent
                        .padding(.top, 16)
                } else {
                    introContent
                        .padding(.top, 20)
                }
            }
            .padding(.bottom, 30)
        }
        .background(theme.palette.surface)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showVoiceSearch) {
            VoiceSearchView { text in
                keyword = text
                submit()
            }
        }
        .sheet(isPresented: $showRecognition) {
            SongRecognitionView { text in
                keyword = text
                submit()
            }
        }
    }

    // MARK: - 搜索框

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(theme.palette.onSurfaceVariant)
            TextField("歌曲、歌单、专辑、歌手，或粘贴链接", text: $keyword)
                .focused($focused)
                .font(.system(size: 15))
                .submitLabel(.search)
                .onSubmit { submit() }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                    results = nil
                    hasSearched = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
            Menu {
                Button {
                    showVoiceSearch = true
                } label: { Label("语音搜索", systemImage: "mic.fill") }
                Button {
                    showRecognition = true
                } label: { Label("听歌识曲", systemImage: "waveform.badge.magnifyingglass") }
            } label: {
                Image(systemName: "waveform")
                    .font(.system(size: 17))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(theme.palette.surfaceContainerLow, in: Capsule())
        .overlay(Capsule().stroke(theme.palette.primary.opacity(focused ? 0.85 : 0.45), lineWidth: 1.6))
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            ForEach(Tab.allCases) { entry in
                Button {
                    tab = entry
                    loadCollection(entry)
                } label: {
                    Text(entry.rawValue)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tab == entry ? theme.palette.onPrimary : theme.palette.onSurfaceVariant)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: 21, style: .continuous)
                                .fill(tab == entry ? theme.palette.primary : theme.palette.surfaceContainerLow)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 未搜索时

    private var introContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !model.searchHistory.isEmpty {
                HStack {
                    Text("最近搜索").font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Button("清除") { model.clearSearchHistory() }
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.primary)
                }
                VStack(spacing: 8) {
                    ForEach(model.searchHistory, id: \.self) { word in
                        Button {
                            keyword = word
                            submit()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 14))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                                Text(word)
                                    .font(.system(size: 15))
                                    .foregroundStyle(theme.palette.onSurface)
                                Spacer()
                                Image(systemName: "arrow.up.left")
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.6))
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Text("搜索范围")
                .font(.system(size: 17, weight: .semibold))
                .padding(.top, model.searchHistory.isEmpty ? 0 : 8)

            Text("单曲、歌单、专辑、歌手同时搜索已启用的 \(SourceRegistry.shared.enabledIDs.count) 个音源；同一录音会合并成一条，并标出完整、试听、VIP、无音源。")
                .font(.system(size: 13))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)

            Text("支持粘贴网易云、QQ 音乐、酷狗、酷我、B 站、Spotify、Apple Music、YouTube Music 的分享链接直接打开。搜索历史只保存在本机。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.8))
                .lineSpacing(2)
        }
        .padding(.horizontal, 20)
    }

    // MARK: - 结果

    @ViewBuilder
    private var resultsContent: some View {
        if searching {
            LoadingRow()
        } else if let results {
            switch tab {
            case .song:
                if results.aggregatedSongs.isEmpty {
                    emptyResult
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(results.aggregatedSongs.enumerated()), id: \.element.id) { offset, item in
                            SongRow(
                                song: item.song,
                                index: offset + 1,
                                badges: item.sourceNames,
                                availability: item.bestStatus
                            ) {
                                if let variant = item.bestVariant {
                                    model.play([variant.song])
                                } else {
                                    model.showToast("这首在所有音源都没有可播放版本")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            case .playlist:
                if loadingTabs.contains(.playlist) && results.playlists.isEmpty {
                    LoadingRow()
                } else if results.playlists.isEmpty {
                    emptyResult
                } else {
                    VStack(spacing: 8) {
                        ForEach(results.playlists) { item in
                            PlaylistRow(item: item) { model.push(.playlist(item)) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            case .album:
                if loadingTabs.contains(.album) && results.albums.isEmpty {
                    LoadingRow()
                } else if results.albums.isEmpty {
                    emptyResult
                } else {
                    VStack(spacing: 8) {
                        ForEach(results.albums) { item in
                            PlaylistRow(item: PlaylistItem(
                                id: item.id, source: item.source, name: item.name,
                                cover: item.cover, trackCount: item.trackCount,
                                creator: item.artist, intro: item.intro
                            )) {
                                model.push(.album(item))
                            }
                        }                    }
                    .padding(.horizontal, 20)
                }
            case .artist:
                if loadingTabs.contains(.artist) && results.artists.isEmpty {
                    LoadingRow()
                } else if results.artists.isEmpty {
                    emptyResult
                } else {
                    VStack(spacing: 8) {
                        ForEach(results.artists) { item in
                            PlaylistRow(item: item) { model.push(.artist(item)) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            sourceSummary(results)
                .padding(.horizontal, 20)
                .padding(.top, 18)
        }
    }

    private var emptyResult: some View {
        EmptyStateView(icon: "magnifyingglass", title: "没有找到「\(keyword)」",
                       message: "换个关键词，或到设置里启用更多音源")
    }

    private func sourceSummary(_ results: SearchResults) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .semibold))
                Text(results.searchedSources.isEmpty
                     ? "没有启用任何可搜索的音源"
                     : "已搜索 \(results.searchedSources.count) 个音源：\(results.searchedSources.joined(separator: "、"))")
                    .font(.system(size: 11))
                    .lineLimit(3)
            }
            .foregroundStyle(theme.palette.onSurfaceVariant)

            if !results.errors.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(results.errors, id: \.self) { error in
                            Text(error).font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("\(results.failedSources.count) 个音源未返回结果，展开查看")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.palette.primary)
                }
            }
        }
    }

    // MARK: - 提交

    private func submit() {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        focused = false
        model.rememberSearch(trimmed)

        if let link = LinkParser.parse(trimmed) {
            open(link)
            return
        }

        hasSearched = true
        searching = true
        loadedTabs = []
        loadingTabs = []
        let generation = UUID()
        searchGeneration = generation
        searchTask?.cancel()
        searchTask = Task { @MainActor in
            let engine = AggregateSearchEngine(cookieProvider: { source in
                model.cookie(for: source)
            })
            // 首次只查单曲；歌单/专辑/歌手等用户切到对应 Tab 再查，
            // 避免一次提交把 20 个音源的 4 类接口全部打一遍。
            let aggregated = await engine.search(keyword: trimmed, limit: 30, includeCollections: false)
            guard generation == searchGeneration else { return }
            var value = SearchResults()
            value.aggregatedSongs = aggregated.songs
            value.songs = aggregated.songs.map(\.song)
            value.playlists = aggregated.playlists
            value.albums = aggregated.albums
            value.artists = aggregated.artists
            value.errors = aggregated.errors
            value.searchedSources = aggregated.searchedSources
            value.failedSources = aggregated.failedSources
            results = value
            searching = false
        }
    }

    @MainActor
    private func loadCollection(_ entry: Tab) {
        guard entry != .song, hasSearched, let current = results else { return }
        guard !loadedTabs.contains(entry), !loadingTabs.contains(entry) else { return }
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        loadingTabs.insert(entry)
        let generation = searchGeneration
        Task { @MainActor in
            let engine = AggregateSearchEngine(cookieProvider: { source in
                model.cookie(for: source)
            })
            switch entry {
            case .song:
                break
            case .playlist:
                let value = await engine.searchPlaylists(keyword: trimmed, limit: 30)
                guard generation == searchGeneration else { loadingTabs.remove(entry); return }
                results?.playlists = value
            case .album:
                let value = await engine.searchAlbums(keyword: trimmed, limit: 30)
                guard generation == searchGeneration else { loadingTabs.remove(entry); return }
                results?.albums = value
            case .artist:
                let value = await engine.searchArtists(keyword: trimmed, limit: 30)
                guard generation == searchGeneration else { loadingTabs.remove(entry); return }
                results?.artists = value
            }
            loadedTabs.insert(entry)
            loadingTabs.remove(entry)
        }
    }

    @MainActor
    private func open(_ link: MusicLink) {
        hasSearched = false
        results = nil
        switch link.kind {
        case .song:
            guard let provider = SourceRegistry.shared.provider(link.source),
                  SourceRegistry.shared.isEnabled(link.source) else {
                model.showToast("\(SourceCatalog.name(link.source)) 已关闭或不支持")
                return
            }
            Task {
                do {
                    let song = try await provider.parseSong(cookie: model.cookie(for: link.source),
                                                            link: link.url)
                    model.play([song])
                } catch {
                    model.showToast("链接解析失败：\(error.localizedDescription)")
                }
            }
        case .playlist:
            model.push(.playlist(PlaylistItem(
                id: link.id, source: link.source,
                name: "\(SourceCatalog.name(link.source)) 歌单", cover: "",
                trackCount: 0, link: link.url
            )))
        case .album:
            model.push(.album(AlbumSummary(
                id: link.id, name: "\(SourceCatalog.name(link.source)) 专辑",
                source: link.source, cover: "", artist: "", releaseDate: "",
                intro: "", trackCount: 0
            )))
        case .artist:
            model.push(.artist(PlaylistItem(
                id: link.id, source: link.source,
                name: "\(SourceCatalog.name(link.source)) 歌手", cover: "",
                trackCount: 0, link: link.url
            )))
        }
    }
}

private extension AggregatedSong {
    var bestStatus: AvailabilityStatus {
        if variants.contains(where: { $0.status == .full }) { return .full }
        if variants.contains(where: { $0.status == .preview }) { return .preview }
        if variants.contains(where: { $0.status == .vip }) { return .vip }
        return .unavailable
    }

    var bestVariant: SourceVariant? {
        variants.first(where: { $0.status == .full })
            ?? variants.first(where: { $0.status == .preview })
            ?? variants.first(where: { $0.status == .vip })
    }

    var sourceNames: [String] {
        variants.map { SourceCatalog.name($0.source) }
    }
}
