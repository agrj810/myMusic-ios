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
            Button {
                model.showToast("语音搜索在 iOS 版尚未接入")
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
                    if hasSearched, !keyword.isEmpty { submit() }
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

            Text("单曲搜索已接入网易云 + music.op.wiki 聚合；其余平台仍在逐项移植。歌单、专辑、歌手目前仍走网易云公开接口。")
                .font(.system(size: 13))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)

            Text("搜索历史只保存在本机，不上传，也不参与歌单同步。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.8))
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
                if results.songs.isEmpty {
                    emptyResult
                } else {
                    VStack(spacing: 8) {
                        ForEach(results.songs.indices, id: \.self) { index in
                            SongRow(song: results.songs[index]) {
                                model.play(results.songs, startAt: index)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            case .playlist:
                if results.playlists.isEmpty {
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
                if results.albums.isEmpty {
                    emptyResult
                } else {
                    VStack(spacing: 8) {
                        ForEach(results.albums) { item in
                            PlaylistRow(item: item) {
                                model.push(.album(AlbumSummary(
                                    id: item.id, name: item.name, source: item.source,
                                    cover: item.cover, artist: item.creator,
                                    releaseDate: "", intro: item.intro,
                                    trackCount: item.trackCount
                                )))
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            case .artist:
                if results.artists.isEmpty {
                    emptyResult
                } else {
                    VStack(spacing: 8) {
                        ForEach(results.artists) { item in
                            PlaylistRow(item: item) {
                                model.push(.artist(item))
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private var emptyResult: some View {
        EmptyStateView(icon: "magnifyingglass", title: "没有找到「\(keyword)」", message: "换个关键词，或切换上面的类型再试")
    }

    // MARK: - 提交

    private func submit() {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        focused = false
        model.rememberSearch(trimmed)
        hasSearched = true
        searching = true
        let type = tab.type
        Task { @MainActor in
            defer { searching = false }
            if type == .song {
                let aggregated = await AggregateSearchEngine().search(keyword: trimmed, limit: 30)
                var value = SearchResults()
                value.songs = aggregated.songs.map(\.song)
                results = value
            } else {
                results = try? await NetEaseAPI.shared.search(keyword: trimmed, type: type)
            }
        }
    }
}
