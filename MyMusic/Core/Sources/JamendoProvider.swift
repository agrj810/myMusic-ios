import Foundation

/// Jamendo 移植。上游 `JamendoProvider.kt` 的网页 API 需要 `x-jam-call` 签名；
/// 这里按同样算法生成（SHA-1(path + 随机数)）。曲目直接返回可下载的 mp3/flac 地址。
final class JamendoProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "jamendo", name: "Jamendo",
        search: true, download: true, parseSong: true,
        searchPlaylist: true, playlistSongs: true, parsePlaylist: true,
        searchAlbum: true, albumSongs: true, parseAlbum: true,
        loginRequired: false, unstable: "playlist-search"
    )

    private let http = ProviderHTTP.shared
    private let base = "https://www.jamendo.com"
    private let referer = "https://www.jamendo.com/search?q=musicdl"
    private let jamVersion = "4gvfvv"
    private let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let result = try await apiGet(path: "/api/search", query: [
            ("query", keyword), ("type", "track"), ("limit", "\(max(1, min(limit, 50)))"),
            ("identities", "www")
        ])
        guard let items = result.jsonArray else { throw ProviderError.api("Jamendo 搜索返回格式异常") }
        let songs = items.compactMap { buildSong($0) }
        return SongSearchPage(songs: songs, page: page, hasMore: songs.count >= limit)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let id = Self.trackLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 Jamendo 歌曲链接")
        }
        guard let song = try await fetchTrack(id: id) else { throw ProviderError.api("Jamendo 曲目不存在") }
        return song
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let id = song.extra["track_id"] ?? song.nativeID
        guard !id.isEmpty else { throw ProviderError.api("Jamendo track id 为空") }
        guard let item = try await fetchTrackItem(id: id) else { throw ProviderError.api("Jamendo 曲目不存在") }
        let candidates = candidateURLs(item)
        guard !candidates.isEmpty else { throw ProviderError.api("Jamendo 没有返回播放地址") }
        for candidate in candidates where meets(candidate.quality, requested: quality) {
            if await probe(candidate.url) {
                return PlayableStream(url: candidate.url, ext: candidate.ext,
                                      bitrate: candidate.bitrate, quality: candidate.quality)
            }
        }
        throw ProviderError.api("Jamendo 该曲目没有可播放的音质")
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [
            AudioQualityOption(quality: .lossless, label: "无损音质", detail: "flac"),
            AudioQualityOption(quality: .high, label: "高品质", detail: "mp3 320"),
            AudioQualityOption(quality: .standard, label: "标准音质", detail: "mp3 192 / ogg")
        ]
    }

    // MARK: - 歌单 / 专辑

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let result = try await apiGet(path: "/api/search", query: [
            ("query", keyword), ("type", "playlist"), ("limit", "\(max(1, min(limit, 50)))"),
            ("identities", "www")
        ])
        guard let items = result.jsonArray else { return [] }
        return items.compactMap { item in
            let id = self.int(item["id"])
            guard id > 0 else { return nil }
            return PlaylistItem(
                id: "\(id)", source: "jamendo", name: self.string(item["name"]),
                cover: self.cover(item), creator: self.string(item["user_name"]),
                link: "https://www.jamendo.com/playlist/\(id)"
            )
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let result = try await apiGet(path: "/api/playlists", query: [("id", id)])
        guard let items = result.jsonArray, let item = items.first else {
            throw ProviderError.api("Jamendo 歌单不存在")
        }
        let trackIDs = (item["tracks"] as? [[String: Any]] ?? []).compactMap { self.int($0["id"]) }
        return try await withThrowingTaskGroup(of: Song?.self) { group in
            for trackID in trackIDs where trackID > 0 {
                group.addTask { try await self.fetchTrack(id: "\(trackID)") }
            }
            var songs: [Song] = []
            for try await song in group { if let song { songs.append(song) } }
            return songs
        }
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = Self.playlistLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 Jamendo 歌单链接")
        }
        let songs = try await playlistSongs(cookie: cookie, id: id)
        let result = try await apiGet(path: "/api/playlists", query: [("id", id)])
        guard let items = result.jsonArray, let item = items.first else {
            throw ProviderError.api("Jamendo 歌单不存在")
        }
        let playlist = PlaylistItem(
            id: id, source: "jamendo", name: string(item["name"]), cover: cover(item),
            trackCount: songs.count, creator: string(item["user_name"]),
            intro: string(item["description"]), link: "https://www.jamendo.com/playlist/\(id)"
        )
        return CollectionResult(kind: .playlist, playlist: playlist, songs: songs)
    }

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        let result = try await apiGet(path: "/api/search", query: [
            ("query", keyword), ("type", "album"), ("limit", "\(max(1, min(limit, 50)))"),
            ("identities", "www")
        ])
        guard let items = result.jsonArray else { return [] }
        return items.compactMap { item in
            let id = self.int(item["id"])
            guard id > 0 else { return nil }
            let artist = item["artist"] as? [String: Any]
            return AlbumSummary(
                id: "\(id)", name: self.string(item["name"]), source: "jamendo",
                cover: self.cover(item), artist: self.string(artist?["name"]),
                artistID: "\(self.int(artist?["id"]))"
            )
        }
    }

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        let result = try await apiGet(path: "/api/albums", query: [("id", id)])
        guard let items = result.jsonArray, let item = items.first else {
            throw ProviderError.api("Jamendo 专辑不存在")
        }
        let name = string(item["name"])
        let artist = string((item["artist"] as? [String: Any])?["name"])
        let trackIDs = (item["tracks"] as? [[String: Any]] ?? []).compactMap { self.int($0["id"]) }
        return try await withThrowingTaskGroup(of: Song?.self) { group in
            for trackID in trackIDs where trackID > 0 {
                group.addTask { try await self.fetchTrack(id: "\(trackID)", albumName: name, artistName: artist) }
            }
            var songs: [Song] = []
            for try await song in group { if let song { songs.append(song) } }
            return songs
        }
    }

    func parseAlbum(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = Self.albumLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 Jamendo 专辑链接")
        }
        let songs = try await albumSongs(cookie: cookie, id: id)
        let result = try await apiGet(path: "/api/albums", query: [("id", id)])
        guard let items = result.jsonArray, let item = items.first else {
            throw ProviderError.api("Jamendo 专辑不存在")
        }
        let artist = item["artist"] as? [String: Any]
        let summary = AlbumSummary(
            id: id, name: string(item["name"]), source: "jamendo", cover: cover(item),
            artist: string(artist?["name"]), artistID: "\(int(artist?["id"]))",
            trackCount: songs.count
        )
        return CollectionResult(kind: .album, album: summary, songs: songs)
    }

    // MARK: - 曲目

    private struct StreamCandidate {
        var url: String
        var ext: String
        var bitrate: Int
        var quality: AudioQuality
    }

    private func fetchTrackItem(id: String) async throws -> [String: Any]? {
        let result = try await apiGet(path: "/api/tracks", query: [("id", id)])
        return result.jsonArray?.first
    }

    private func fetchTrack(id: String, albumName: String = "", artistName: String = "") async throws -> Song? {
        guard let item = try await fetchTrackItem(id: id) else { return nil }
        var song = buildSong(item)
        if song == nil {
            // 搜索接口有时只给 stream，取详情再补一次。
            if let url = candidateURLs(item).first?.url {
                song = buildSong(item, forcedURL: url)
            }
        }
        if var value = song {
            if value.album.isEmpty { value.album = albumName }
            if value.artist.isEmpty { value.artist = artistName }
            return value
        }
        throw ProviderError.api("Jamendo 曲目没有可用地址")
    }

    private func buildSong(_ item: [String: Any], forcedURL: String? = nil) -> Song? {
        let id = int(item["id"])
        guard id > 0 else { return nil }
        let url = forcedURL ?? candidateURLs(item).first?.url ?? ""
        let artist = item["artist"] as? [String: Any]
        let album = item["album"] as? [String: Any]
        let cover = cover(item)
        return Song(
            id: "\(id)", source: "jamendo", nativeID: "\(id)",
            name: string(item["name"]), artist: string(artist?["name"]),
            album: string(album?["name"]), cover: cover,
            durationMS: int(item["duration"]) * 1000,
            url: url, ext: candidateURLs(item).first?.ext ?? "mp3",
            bitrate: candidateURLs(item).first?.bitrate ?? 0, albumID: "\(int(item["albumId"]))",
            link: "https://www.jamendo.com/track/\(id)",
            extra: ["track_id": "\(id)", "album_id": "\(int(item["albumId"]))"]
        )
    }

    private func candidateURLs(_ item: [String: Any]) -> [StreamCandidate] {
        let download = item["download"] as? [String: Any] ?? [:]
        let stream = item["stream"] as? [String: Any] ?? [:]
        var output: [StreamCandidate] = []
        func add(_ key: String, _ ext: String, _ bitrate: Int, _ quality: AudioQuality, from map: [String: Any]) {
            guard let url = string(map[key]).nonEmpty else { return }
            output.append(StreamCandidate(url: url, ext: ext, bitrate: bitrate, quality: quality))
        }
        add("flac", "flac", 0, .lossless, from: download)
        add("flac", "flac", 0, .lossless, from: stream)
        add("mp33", "mp3", 320, .high, from: download)
        add("mp33", "mp3", 320, .high, from: stream)
        add("mp32", "mp3", 192, .standard, from: download)
        add("mp32", "mp3", 192, .standard, from: stream)
        add("mp3", "mp3", 128, .standard, from: stream)
        add("ogg", "ogg", 112, .standard, from: download)
        add("ogg", "ogg", 112, .standard, from: stream)
        return output
    }

    private func meets(_ candidate: AudioQuality, requested: AudioQuality) -> Bool {
        if requested == .auto || requested == .preview { return true }
        if requested == .lossless { return candidate == .lossless }
        if requested == .high { return candidate == .lossless || candidate == .high }
        if requested == .standard { return true }
        return false
    }

    private func probe(_ url: String) async -> Bool {
        guard let result = try? await http.request(url, method: "HEAD", headers: ["Referer": referer],
                                                   cookie: "", body: nil) else { return false }
        return (200..<400).contains(result.status)
    }

    // MARK: - HTTP

    private func apiGet(path: String, query: [(String, String)]) async throws -> HTTPResult {
        let rand = String(Double.random(in: 0..<1))
        let digest = SHA1.hash(path + rand)
        let url = base + path + "?" + ProviderHTTP.query(query)
        return try await http.get(url, headers: [
            "Referer": referer,
            "x-jam-call": "$\(digest)*\(rand)~",
            "x-jam-version": jamVersion,
            "x-requested-with": "XMLHttpRequest",
            "User-Agent": userAgent
        ], cookie: "")
    }

    private func cover(_ item: [String: Any]) -> String {
        if let cover = item["cover"] as? [String: Any],
           let big = cover["big"] as? [String: Any],
           let url = big["size300"] as? String { return url }
        if let image = item["image"] as? String { return image }
        return ""
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func int(_ value: Any?) -> Int { Int(string(value)) ?? 0 }

    private static let trackLink = try! NSRegularExpression(pattern: #"jamendo\.com/track/(\d+)"#)
    private static let albumLink = try! NSRegularExpression(pattern: #"jamendo\.com/album/(\d+)"#)
    private static let playlistLink = try! NSRegularExpression(pattern: #"jamendo\.com/playlist/(\d+)"#)
}

private extension NSRegularExpression {
    func firstGroup(in string: String) -> (String, String?)? {
        let range = NSRange(string.startIndex..., in: string)
        guard let match = firstMatch(in: string, options: [], range: range) else { return nil }
        func group(_ index: Int) -> String? {
            guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: string) else { return nil }
            return String(string[range])
        }
        return (group(1) ?? "", group(2))
    }
}

private extension String {
    var nonEmpty: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}
