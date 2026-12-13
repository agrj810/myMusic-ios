import Foundation

struct ResolvedPlayback: Sendable {
    var song: Song
    var stream: PlayableStream
    var providerID: String
    /// 依次尝试的平台与失败原因，设置页“上一次换源”可以使用。
    var attempts: [String] = []
    var didSwitch: Bool { song.source != providerID }
}

enum PlaybackResolutionError: LocalizedError {
    case noPlayableSource
    case allFailed([String])
    case timedOut

    var errorDescription: String? {
        switch self {
        case .noPlayableSource: return "所有已启用音源都没有可播放版本"
        case .allFailed(let attempts): return "换源失败：\(attempts.joined(separator: "；"))"
        case .timedOut: return "解析超时"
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
    /// 同一首歌刚换源失败时，短时间内不要再次触发全平台搜索。
    private var failedAt: [String: Date] = [:]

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
            let originCookie = cookie(for: first)
            do {
                // 弱网下单个平台可能挂十几秒。给首发音源 4 秒预算，超时就直接换源，
                // 而不是让播放器一直空转。
                let stream = try await withTimeout(4) {
                    try await provider.stream(cookie: originCookie, song: song, quality: quality)
                }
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

        if let date = failedAt[song.id], Date().timeIntervalSince(date) < 30 {
            throw PlaybackResolutionError.allFailed(attempts + ["刚刚换源失败，30 秒内不重复搜索"])
        }

        // 找同录音的其它平台版本：只查单曲，不再顺带查歌单/专辑/歌手，
        // 否则一次失败播放会把 20 个音源的 4 类搜索全部打一遍。
        let candidates = await alternatives(for: song)
        let pool = Array(candidates.filter { $0.0.info.id != first }.prefix(4))
        if !pool.isEmpty {
            if let raced = await race(pool, quality: quality) {
                let result = ResolvedPlayback(song: raced.1, stream: raced.2,
                                              providerID: raced.0.info.id, attempts: attempts)
                cache[cacheKey] = result
                return result
            }
            attempts.append("并发换源：均失败")
        }
        failedAt[song.id] = Date()
        throw PlaybackResolutionError.allFailed(attempts)
    }

    /// 并发跑多个候选音源，谁先给出完整可播放地址就用谁。
    private func race(_ pool: [(MusicSourceProvider, Song)], quality: AudioQuality)
        async -> (MusicSourceProvider, Song, PlayableStream)? {
        let winner: (Int, Song, PlayableStream)? = await withTaskGroup(of: (Int, Song, PlayableStream)?.self) { group in
            for (offset, entry) in pool.enumerated() {
                let (provider, candidate) = entry
                let cookie = self.cookie(for: provider.info.id)
                group.addTask {
                    guard let stream = try? await self.withTimeout(5, {
                        try await provider.stream(cookie: cookie, song: candidate, quality: quality)
                    }), !stream.preview else { return nil }
                    return (offset, candidate, stream)
                }
            }
            var result: (Int, Song, PlayableStream)?
            while let value = await group.next() {
                if let value {
                    result = value
                    group.cancelAll()
                    break
                }
            }
            return result
        }
        guard let winner else { return nil }
        return (pool[winner.0].0, winner.1, winner.2)
    }

    /// 给任意异步操作加超时；超时抛 `PlaybackResolutionError.timedOut`。
    private func withTimeout<T: Sendable>(_ seconds: Double,
                                         _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw PlaybackResolutionError.timedOut
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw PlaybackResolutionError.timedOut }
            return value
        }
    }

    func invalidate() {
        cache.removeAll()
        registry.all().forEach { $0.invalidateStreams() }
    }

    private func alternatives(for song: Song) async -> [(MusicSourceProvider, Song)] {
        let keyword = [song.name, song.artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard !keyword.isEmpty else { return [] }
        // 聚合搜索可能同时打十几个平台，慢平台（music.op.wiki 8s+、YouTube 超时）
        // 会拖住整个换源，这里只给 5 秒，超时就按已有结果继续。
        let aggregated: AggregatedSearchResult? = try? await withTimeout(5) {
            await self.search.search(keyword: keyword, limit: 10, includeCollections: false)
        }
        guard let aggregated, let hit = aggregated.songs.first(where: { sameRecording($0.song, song) }) else { return [] }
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
        let id = SourceCatalog.canonical(source)
        return SecretStore.migrate(key: "cookie-\(id)",
                                   from: "myMusic.cookie.\(id)") ?? ""
    }

    private func short(_ error: Error) -> String {
        if let providerError = error as? ProviderError { return providerError.localizedDescription }
        return error.localizedDescription
    }
}
