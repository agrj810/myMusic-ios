import SwiftUI

/// 专辑详情：优先用平台 `albumDetail`，没有实现时退回 `albumSongs`。
struct AlbumDetailView: View {
    let album: AlbumSummary
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var summary: AlbumSummary
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var failed = false

    init(album: AlbumSummary) {
        self.album = album
        _summary = State(initialValue: album)
    }

    private var provider: MusicSourceProvider? {
        SourceRegistry.shared.provider(album.source)
    }

    private var nativeID: String {
        album.id.components(separatedBy: ":").last ?? album.id
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                HStack(alignment: .top, spacing: 16) {
                    RemoteImage(url: summary.cover)
                        .frame(width: 132, height: 156)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(summary.name)
                            .font(.system(size: 23, weight: .semibold))
                            .lineLimit(3)
                        Text("\(SourceCatalog.name(summary.source)) · \(summary.artist)")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                            .lineLimit(2)
                        if !summary.releaseDate.isEmpty {
                            Text(summary.releaseDate)
                                .font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        Text("\(songs.count) 首")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    .padding(.top, 4)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)

                if !summary.intro.isEmpty {
                    Text(summary.intro)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineSpacing(3)
                        .lineLimit(6)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                }

                if !songs.isEmpty {
                    HStack {
                        PlayAllChip(title: "播放全部") { model.playAll(songs) }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                }

                if loading {
                    LoadingRow().padding(.top, 16)
                } else if failed || songs.isEmpty {
                    EmptyStateView(icon: "rectangle.stack", title: "没有拿到专辑曲目", message: "该平台暂未提供这张专辑的曲目，或接口暂时不可用")
                } else {
                    VStack(spacing: 8) {
                        ForEach(songs.indices, id: \.self) { index in
                            SongRow(song: songs[index], index: index + 1) {
                                model.play(songs, startAt: index)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, 30)
        }
        .background(theme.palette.surface)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
    }

    @MainActor
    private func load() async {
        loading = true
        defer { loading = false }
        guard let provider else { failed = true; return }
        let token = model.cookie(for: album.source)
        if let detail = try? await provider.albumDetail(cookie: token, id: nativeID), !detail.songs.isEmpty {
            summary = detail.summary
            songs = detail.songs
            failed = false
            return
        }
        if let value = try? await provider.albumSongs(cookie: token, id: nativeID), !value.isEmpty {
            songs = value
            failed = false
            return
        }
        failed = true
    }
}

/// 歌手详情：平台有 `artistSongs` 就直接取；没有则用“歌手名”做一次单曲搜索。
struct ArtistDetailView: View {
    let artist: PlaylistItem
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var failed = false

    private var provider: MusicSourceProvider? {
        SourceRegistry.shared.provider(artist.source)
    }

    private var nativeID: String {
        artist.extra["artist_id"] ?? artist.id.components(separatedBy: ":").last ?? artist.id
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                HStack(alignment: .center, spacing: 16) {
                    RemoteImage(url: artist.cover)
                        .frame(width: 112, height: 112)
                        .clipShape(Circle())
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(artist.name)
                            .font(.system(size: 24, weight: .bold))
                        Text("\(SourceCatalog.name(artist.source)) · \(max(artist.trackCount, songs.count)) 首")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)

                if !artist.intro.isEmpty {
                    Text(artist.intro)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineSpacing(3)
                        .lineLimit(5)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                }

                if !songs.isEmpty {
                    HStack {
                        PlayAllChip(title: "播放全部") { model.playAll(songs) }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                }

                if loading {
                    LoadingRow().padding(.top, 16)
                } else if failed || songs.isEmpty {
                    EmptyStateView(icon: "person.crop.circle", title: "没有拿到歌手歌曲", message: "该平台暂未提供歌手曲目，或接口暂时不可用")
                } else {
                    VStack(spacing: 8) {
                        ForEach(songs.indices, id: \.self) { index in
                            SongRow(song: songs[index], index: index + 1) {
                                model.play(songs, startAt: index)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, 30)
        }
        .background(theme.palette.surface)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
    }

    @MainActor
    private func load() async {
        loading = true
        defer { loading = false }
        guard let provider else { failed = true; return }
        let token = model.cookie(for: artist.source)
        if let value = try? await provider.artistSongs(cookie: token, id: nativeID), !value.isEmpty {
            songs = value
            failed = false
            return
        }
        if let page = try? await provider.searchSongs(cookie: token, keyword: artist.name, page: 1, limit: 50),
           !page.songs.isEmpty {
            songs = page.songs
            failed = false
            return
        }
        failed = true
    }
}
