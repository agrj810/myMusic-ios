import Foundation

struct ResolvedPlayback: Sendable {
    var song: Song
    var stream: PlayableStream
    var providerID: String
    /// 依次尝试的平台与失败原因，设置页“上一次换源”可以使用。
    var attempts: [String] = []
    var didSwitch: Bool { song.source != providerID || !attempts.isEmpty }
}

enum PlaybackResolutionError: LocalizedError {
    case noPlayableSource
    case allFailed([String])

    var errorDescription: String? {
        switch self {
        case .noPlayableSource: return "所有已启用音源都没有可播放版本"
        case .allFailed(let attempts): return "换源失败：\(attempts.joined(separator: "；"))"
        }
    }
}

/// 自动换源：先原平台，失败或只返回试听片段时，再按已启用音源顺序查找同一录音。
/// 与上游 `SourceResolver` 的差别：先把关键路径做对，平台特有的 VIP 判断后续补。
@MainActor
final class PlaybackResolver {
    private let registry: SourceRegistry
    private let search: AggregateSearchEngine
    private var cache: [String: ResolvedPlayback] = [:]

    init(registry: SourceRegistry? = nil) {
        let resolved = registry ?? .shared
        self.registry = resolved
        self.search = AggregateSearchEngine(registry: resolved)
    }

    func resolve(song: Song, preferredSource: String? = nil, quality: AudioQuality = .auto,
                 useCache: Bool = true, allowFallback: Bool = true) async throws -> ResolvedPlayback {
        if let local = song.localPath, FileManager.default.fileExists(atPath: local) {
            return ResolvedPlayback(song: song,
                                    stream: PlayableStream(url: URL(fileURLWithPath: local).absoluteString,
                                                           ext: (local as NSString).pathExtension),
                                    providerID: "local")
        }

        let cacheKey = "\(song.id)|\(preferredSource ?? song.source)|\(quality.id)"
        if useCache, let cached = cache[cacheKey] { return cached }

        var attempts: [String] = []
        let remembered = SourceCatalog.canonical(preferredSource ?? song.source)
        let origin = SourceCatalog.canonical(song.source)
        let first = registry.isEnabled(remembered) ? remembered : origin
        if let provider = registry.provider(first), !(provider is UnavailableProvider) {
            do {
                let stream = try await provider.stream(cookie: cookie(for: first), song: song, quality: quality)
                if !stream.preview {
                    let result = ResolvedPlayback(song: song, stream: stream, providerID: first, attempts: attempts)
                    cache[cacheKey] = result
                    return result
                }
                attempts.append("\(provider.info.name)：只有试听")
            } catch {
                attempts.append("\(provider.info.name)：\(short(error))")
            }
        } else {
            attempts.append("\(SourceCatalog.name(first))：不可用")
        }

        guard allowFallback else {
            throw PlaybackResolutionError.allFailed(attempts)
        }

        let candidates = await alternatives(for: song)
        for (provider, candidate) in candidates where provider.info.id != first {
            do {
                let stream = try await provider.stream(cookie: cookie(for: provider.info.id),
                                                       song: candidate, quality: quality)
                if stream.preview { attempts.append("\(provider.info.name)：只有试听"); continue }
                let result = ResolvedPlayback(song: candidate, stream: stream,
                                              providerID: provider.info.id, attempts: attempts)
                cache[cacheKey] = result
                return result
            } catch {
                attempts.append("\(provider.info.name)：\(short(error))")
            }
        }
        throw PlaybackResolutionError.allFailed(attempts)
    }

    func invalidate() {
        cache.removeAll()
        registry.all().forEach { $0.invalidateStreams() }
    }

    private func alternatives(for song: Song) async -> [(MusicSourceProvider, Song)] {
        let keyword = [song.name, song.artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard !keyword.isEmpty else { return [] }
        let aggregated = await search.search(keyword: keyword, limit: 10)
        guard let hit = aggregated.songs.first(where: { sameRecording($0.song, song) }) else { return [] }
        let order = registry.allIDs
        return hit.variants.compactMap { variant -> (MusicSourceProvider, Song)? in
            guard registry.isEnabled(variant.source),
                  let provider = registry.provider(variant.source),
                  !(provider is UnavailableProvider),
                  provider.info.search else { return nil }
            return (provider, variant.song)
        }.sorted { lhs, rhs in
            let l = order.firstIndex(of: lhs.0.info.id) ?? Int.max
            let r = order.firstIndex(of: rhs.0.info.id) ?? Int.max
            return l < r
        }
    }

    private func sameRecording(_ lhs: Song, _ rhs: Song) -> Bool {
        normalize(lhs.name) == normalize(rhs.name) && normalize(lhs.artist) == normalize(rhs.artist)
    }

    private func normalize(_ value: String) -> String {
        String(value.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private func cookie(for source: String) -> String {
        UserDefaults.standard.string(forKey: "myMusic.cookie.\(SourceCatalog.canonical(source))") ?? ""
    }

    private func short(_ error: Error) -> String {
        if let providerError = error as? ProviderError { return providerError.localizedDescription }
        return error.localizedDescription
    }
}
