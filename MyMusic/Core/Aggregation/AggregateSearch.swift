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
}

/// 聚合搜索：同一录音合并成一条，平台差异放进 variants。
/// 先按歌名 + 主歌手归一化；后续再接入上游的 TrackMatcher 做更精细的版本匹配。
@MainActor
final class AggregateSearchEngine {
    private let registry: SourceRegistry

    init(registry: SourceRegistry? = nil) {
        self.registry = registry ?? .shared
    }

    func search(keyword: String, limit: Int = 20) async -> AggregatedSearchResult {
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return AggregatedSearchResult()
        }
        let providers = await MainActor.run {
            registry.enabledProviders().filter { $0.info.search && !($0 is UnavailableProvider) }
        }
        guard !providers.isEmpty else { return AggregatedSearchResult() }

        let batches = await withTaskGroup(of: [Song].self) { group -> [[Song]] in
            for provider in providers {
                group.addTask {
                    (try? await provider.searchSongs(cookie: "", keyword: keyword, page: 1, limit: limit))?.songs ?? []
                }
            }
            var values: [[Song]] = []
            for await songs in group { values.append(songs) }
            return values
        }

        var grouped: [String: AggregatedSong] = [:]
        var order: [String] = []
        for song in batches.flatMap({ $0 }) {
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

        let songs = order.compactMap { grouped[$0] }.sorted { lhs, rhs in
            // 有完整音源的优先；同状态按歌名稳定排序。
            let l = lhs.variants.contains(where: { $0.status == .full }) ? 1 : 0
            let r = rhs.variants.contains(where: { $0.status == .full }) ? 1 : 0
            if l != r { return l > r }
            return lhs.song.name.localizedStandardCompare(rhs.song.name) == .orderedAscending
        }

        let playlists = await collect(providers: providers, limit: limit) { provider in
            (try? await provider.searchPlaylists(cookie: "", keyword: keyword, page: 1, limit: limit)) ?? []
        }
        let albums = await collect(providers: providers, limit: limit) { provider in
            (try? await provider.searchAlbums(cookie: "", keyword: keyword, page: 1, limit: limit)) ?? []
        }
        let artists = await collect(providers: providers, limit: limit) { provider in
            (try? await provider.searchArtists(cookie: "", keyword: keyword, page: 1, limit: limit)) ?? []
        }
        return AggregatedSearchResult(songs: songs, playlists: playlists, albums: albums, artists: artists)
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
