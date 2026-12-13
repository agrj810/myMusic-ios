import Foundation
import Combine

/// 本地音乐与平台歌曲的匹配关系。只保存“本地歌曲 id → 平台歌曲”的引用，
/// 不改本地文件、不改标签；播放仍优先使用本地文件。
@MainActor
final class LocalMatchStore: ObservableObject {
    static let shared = LocalMatchStore()

    @Published private(set) var matches: [String: Song] = [:]

    private let fileURL: URL = LocalLibrary.documents.appendingPathComponent("local-matches.json")

    private init() {
        load()
    }

    func matched(for song: Song) -> Song? {
        matches[song.id]
    }

    func set(_ match: Song?, for local: Song) {
        if let match {
            matches[local.id] = match
        } else {
            matches[local.id] = nil
        }
        save()
    }

    /// 用本地标签做一次聚合搜索，挑选同名且歌手最接近的平台歌曲。
    /// 返回 nil 表示没有可靠匹配；不会把搜索结果硬塞给用户。
    func autoMatch(_ local: Song, cookieProvider: @escaping (String) -> String) async -> Song? {
        let keyword = [local.name, local.artist]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !keyword.isEmpty else { return nil }
        let engine = AggregateSearchEngine(cookieProvider: cookieProvider)
        let result = await engine.search(keyword: keyword, limit: 12, includeCollections: false)
        let candidates = result.songs.map(\.song)
        guard !candidates.isEmpty else { return nil }

        let localName = Self.normalize(local.name)
        let localArtist = Self.normalize(local.artist)
        let scored = candidates.map { candidate -> (Song, Int) in
            let name = Self.normalize(candidate.name)
            var score = 0
            if !localName.isEmpty && name == localName { score += 8 }
            else if !localName.isEmpty && (name.contains(localName) || localName.contains(name)) { score += 5 }
            let artist = Self.normalize(candidate.artist)
            if !localArtist.isEmpty && artist == localArtist { score += 6 }
            else if !localArtist.isEmpty && (artist.contains(localArtist) || localArtist.contains(artist)) { score += 3 }
            return (candidate, score)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= 5 else { return nil }
        matches[local.id] = best.0
        save()
        return best.0
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: Song].self, from: data) else { return }
        matches = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(matches) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
