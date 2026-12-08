import Foundation

enum AvailabilityStatus: String, Sendable {
    case full
    case preview
    case vip
    case unavailable

    var label: String {
        switch self {
        case .full: return "完整"
        case .preview: return "试听"
        case .vip: return "VIP"
        case .unavailable: return "无音源"
        }
    }
}

struct SourceVariant: Identifiable, Hashable, Sendable {
    var source: String
    var song: Song
    var status: AvailabilityStatus
    var id: String { "\(source):\(song.nativeID)" }
}

struct AggregatedSong: Identifiable, Hashable, Sendable {
    var song: Song
    var variants: [SourceVariant]
    var id: String { song.id }
}

struct AggregatedSearchResult: Sendable {
    var songs: [AggregatedSong] = []
    var playlists: [PlaylistItem] = []
    var albums: [AlbumSummary] = []
    var artists: [PlaylistItem] = []
    var errors: [String] = []
    var searchedSources: [String] = []
    var failedSources: [String] = []
}

/// 聚合搜索：同一录音合并成一条，平台差异放进 variants。
/// 先按歌名 + 主歌手归一化；后续再接入上游的 TrackMatcher 做更精细的版本匹配。
@MainActor
final class AggregateSearchEngine {
    private let registry: SourceRegistry
    private let cookieProvider: ((String) -> String)?

    init(registry: SourceRegistry? = nil, cookieProvider: ((String) -> String)? = nil) {
        self.registry = registry ?? .shared
        self.cookieProvider = cookieProvider
    }

    func search(keyword: String, limit: Int = 20) async -> AggregatedSearchResult {
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return AggregatedSearchResult()
        }
        let providers = await MainActor.run {
            registry.enabledProviders().filter { $0.info.search && !($0 is UnavailableProvider) }
        }
        guard !providers.isEmpty else { return AggregatedSearchResult() }

        let cookieFor: @Sendable (String) -> String = { [cookieProvider] source in
            cookieProvider?(source) ?? ""
        }
        let batches = await withTaskGroup(of: (String, Result<[Song], Error>).self) { group in
            for provider in providers {
                group.addTask {
                    let cookie = cookieFor(provider.info.id)
                    do {
                        let page = try await provider.searchSongs(cookie: cookie, keyword: keyword,
                                                                  page: 1, limit: limit)
                        return (provider.info.name, .success(page.songs))
                    } catch {
                        return (provider.info.name, .failure(error))
                    }
                }
            }
            var values: [(String, Result<[Song], Error>)] = []
            for await value in group { values.append(value) }
            return values
        }

        var errors: [String] = []
        var failedSources: [String] = []
        var songs: [Song] = []
        for (name, result) in batches {
            switch result {
            case .success(let value): songs.append(contentsOf: value)
            case .failure(let error):
                failedSources.append(name)
                errors.append("\(name)：\(error.localizedDescription)")
            }
        }

        var grouped: [String: AggregatedSong] = [:]
        var order: [String] = []
        for song in songs {
            let key = matchKey(song)
            let variant = SourceVariant(source: song.source, song: song, status: status(of: song))
            if var existing = grouped[key] {
                if !existing.variants.contains(where: { $0.id == variant.id }) {
                    existing.variants.append(variant)
                }
                grouped[key] = existing
            } else {
                order.append(key)
                grouped[key] = AggregatedSong(song: song, variants: [variant])
            }
        }

        let merged = order.compactMap { key -> AggregatedSong? in
            guard var value = grouped[key] else { return nil }
            // 试听/VIP/无源排在完整之后，合并条目的主音源取最优 variant。
            value.variants.sort { lhs, rhs in
                let rank: (AvailabilityStatus) -> Int = { status in
                    switch status {
                    case .full: return 0
                    case .preview: return 1
                    case .vip: return 2
                    case .unavailable: return 3
                    }
                }
                if rank(lhs.status) != rank(rhs.status) { return rank(lhs.status) < rank(rhs.status) }
                return lhs.source < rhs.source
            }
            if let best = value.variants.first { value.song = best.song }
            return value
        }.sorted { lhs, rhs in
            let l = lhs.variants.contains(where: { $0.status == .full }) ? 1 : 0
            let r = rhs.variants.contains(where: { $0.status == .full }) ? 1 : 0
            if l != r { return l > r }
            return lhs.song.name.localizedStandardCompare(rhs.song.name) == .orderedAscending
        }

        let playlistProviders = providers.filter { $0.info.searchPlaylist }
        let albumProviders = providers.filter { $0.info.searchAlbum }
        let artistProviders = providers.filter { $0.info.searchArtist }
        let cookie: @Sendable (String) -> String = { source in cookieFor(source) }
        let playlists = await collect(providers: playlistProviders, limit: limit) { provider in
            (try? await provider.searchPlaylists(cookie: cookie(provider.info.id),
                                                  keyword: keyword, page: 1, limit: limit)) ?? []
        }
        let albums = await collect(providers: albumProviders, limit: limit) { provider in
            (try? await provider.searchAlbums(cookie: cookie(provider.info.id),
                                               keyword: keyword, page: 1, limit: limit)) ?? []
        }
        let artists = await collect(providers: artistProviders, limit: limit) { provider in
            (try? await provider.searchArtists(cookie: cookie(provider.info.id),
                                                keyword: keyword, page: 1, limit: limit)) ?? []
        }
        return AggregatedSearchResult(songs: merged, playlists: playlists, albums: albums,
                                      artists: artists, errors: errors,
                                      searchedSources: providers.map { $0.info.name },
                                      failedSources: failedSources)
    }

    private func collect<T>(providers: [MusicSourceProvider], limit: Int,
                            _ body: @escaping (MusicSourceProvider) async -> [T]) async -> [T] {
        await withTaskGroup(of: [T].self) { group -> [T] in
            for provider in providers { group.addTask { await body(provider) } }
            var values: [T] = []
            for await batch in group { values.append(contentsOf: batch) }
            return values
        }
    }

    private func matchKey(_ song: Song) -> String {
        let title = normalize(song.name)
        let artist = normalize(song.artist.split(separator: "、").first.map(String.init) ?? song.artist)
        return "\(title)|\(artist)"
    }

    private func normalize(_ value: String) -> String {
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return String(folded.filter { $0.isLetter || $0.isNumber }).lowercased()
    }

    private func status(of song: Song) -> AvailabilityStatus {
        if song.isInvalid { return .unavailable }
        if song.extra["preview"] == "1" { return .preview }
        if song.isVIP || song.access == .vip { return .vip }
        return .full
    }
}
