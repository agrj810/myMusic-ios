import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Subsonic / Navidrome / Airsonic 兼容服务。
/// 服务器、账号与密码存在 UserDefaults（`myMusic.subsonic.*`），设置页可编辑。
final class SubsonicProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "subsonic", name: "Subsonic",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, recommendedPlaylists: true, playlistSongs: true,
        searchAlbum: true, searchArtist: true, albumSongs: true,
        loginRequired: true, note: "支持 Subsonic / Navidrome / Airsonic"
    )

    private let http = ProviderHTTP.shared
    private let defaults = UserDefaults.standard

    private var profile: SubsonicServerProfile? { SubsonicConfig.activeProfile() }
    private var server: String {
        (profile?.server ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    private var username: String { profile?.username ?? "" }
    private var password: String { profile?.password ?? "" }

    var isConfigured: Bool { !server.isEmpty && !username.isEmpty }

    // MARK: - 搜索

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let safePage = max(1, page)
        let safeLimit = min(100, max(1, limit))
        let root = try await call("search3", [
            ("query", keyword), ("songCount", String(safeLimit)),
            ("songOffset", String((safePage - 1) * safeLimit)),
            ("artistCount", "0"), ("albumCount", "0")
        ])
        guard let result = root["searchResult3"] as? [String: Any] else {
            return SongSearchPage(songs: [], page: safePage, hasMore: false)
        }
        let songs = (result["song"] as? [[String: Any]] ?? []).compactMap(parseSong)
        return SongSearchPage(songs: songs, page: safePage, hasMore: songs.count >= safeLimit)
    }

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        let root = try await call("search3", [
            ("query", keyword), ("albumCount", String(max(1, min(100, limit)))),
            ("songCount", "0"), ("artistCount", "0")
        ])
        let list = (root["searchResult3"] as? [String: Any])?["album"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            let id = string(item["id"])
            guard !id.isEmpty else { return nil }
            return AlbumSummary(
                id: "subsonic:\(id)", name: string(item["name"]), source: "subsonic",
                cover: coverURL(string(item["coverArt"])), artist: string(item["artist"]),
                releaseDate: string(item["year"]), trackCount: int(item["songCount"])
            )
        }
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let root = try await call("search3", [
            ("query", keyword), ("artistCount", String(max(1, min(100, limit)))),
            ("songCount", "0"), ("albumCount", "0")
        ])
        let list = (root["searchResult3"] as? [String: Any])?["artist"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            let id = string(item["id"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "subsonic:\(id)", source: "subsonic", name: string(item["name"]),
                cover: coverURL(string(item["artistImageUrl"])), trackCount: int(item["albumCount"]),
                link: "", extra: ["artist_id": id]
            )
        }
    }

    // MARK: - 取流

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        guard isConfigured else { throw ProviderError.notLoggedIn }
        let nativeID = song.nativeID.isEmpty ? song.id.replacingOccurrences(of: "subsonic:", with: "") : song.nativeID
        guard !nativeID.isEmpty else { throw ProviderError.badURL }
        let maxBitRate: String
        switch quality {
        case .lossless, .hires, .spatial, .auto: maxBitRate = "0"
        case .high: maxBitRate = "320"
        case .standard: maxBitRate = "128"
        case .preview: maxBitRate = "64"
        }
        let url = "\(server)/rest/stream.view?\(baseQuery())&id=\(ProviderHTTP.encode(nativeID))&maxBitRate=\(maxBitRate)"
        guard URL(string: url) != nil else { throw ProviderError.badURL }
        let ext = song.ext.isEmpty ? (song.localPath.map { URL(fileURLWithPath: $0).pathExtension } ?? "mp3") : song.ext
        return PlayableStream(url: url, ext: ext, bitrate: song.bitrate,
                              quality: quality == .auto ? .auto : quality)
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let root = try await call("getLyrics", [("artist", song.artist), ("title", song.name)])
        let text = string((root["lyrics"] as? [String: Any])?["value"])
        guard !text.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: text, translation: nil)
    }

    // MARK: - 专辑 / 歌单

    func albumDetail(cookie: String, id: String) async throws -> AlbumDetail {
        let root = try await call("getAlbum", [("id", id)])
        guard let album = root["album"] as? [String: Any] else { throw ProviderError.empty }
        let summary = AlbumSummary(
            id: "subsonic:\(id)", name: string(album["name"]), source: "subsonic",
            cover: coverURL(string(album["coverArt"])), artist: string(album["artist"]),
            releaseDate: string(album["year"]), trackCount: int(album["songCount"])
        )
        let songs = (album["song"] as? [[String: Any]] ?? []).compactMap(parseSong)
        return AlbumDetail(summary: summary, songs: songs)
    }

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        try await albumDetail(cookie: cookie, id: id).songs
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let root = try await call("getPlaylist", [("id", id)])
        guard let playlist = root["playlist"] as? [String: Any] else { throw ProviderError.empty }
        return (playlist["entry"] as? [[String: Any]] ?? []).compactMap(parseSong)
    }

    /// Subsonic 没有“推荐”接口；服务器上的歌单就是用户可用的推荐内容。
    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        guard profile != nil else { return [] }
        return try await userPlaylists(cookie: cookie, page: 1, limit: 30)
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let root = try await call("getPlaylists", [])
        let list = (root["playlists"] as? [String: Any])?["playlist"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            let id = string(item["id"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "subsonic:\(id)", source: "subsonic", name: string(item["name"]),
                cover: "", trackCount: int(item["songCount"]), creator: username,
                intro: string(item["comment"]), extra: ["playlist_id": id]
            )
        }
    }

    // MARK: - 平台收藏 / 播放上报

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        let id = subsonicID(song)
        guard !id.isEmpty else { throw ProviderError.unsupported("收藏（缺 Subsonic ID）") }
        _ = try await call("star", [("id", id)])
        return id
    }

    func uncollectTrack(cookie: String, song: Song) async throws -> String? {
        let id = subsonicID(song)
        guard !id.isEmpty else { throw ProviderError.unsupported("取消收藏（缺 Subsonic ID）") }
        _ = try await call("unstar", [("id", id)])
        return id
    }

    /// Subsonic `scrobble` 同时用于“正在播放”和“已播完”；由播放上报中心在结束时调用。
    func scrobble(_ song: Song, completed: Bool) async throws {
        let id = subsonicID(song)
        guard !id.isEmpty else { return }
        _ = try await call("scrobble", [("id", id), ("submission", completed ? "true" : "false")])
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        if let id = firstMatch(link, #"id=(\d+|[a-zA-Z0-9_-]+)"#) {
            return Song(id: "subsonic:\(id)", source: "subsonic", nativeID: id, name: "", link: link)
        }
        throw ProviderError.badURL
    }

    // MARK: - 工具

    private func call(_ method: String, _ extra: [(String, String)]) async throws -> [String: Any] {
        guard isConfigured else { throw ProviderError.notLoggedIn }
        var pairs = basePairs()
        pairs.append(contentsOf: extra)
        let url = "\(server)/rest/\(method).view?" + ProviderHTTP.query(pairs)
        let result = try await http.get(url, headers: ["Accept": "application/json"])
        guard let root = result.jsonObject,
              let response = root["subsonic-response"] as? [String: Any] else {
            throw ProviderError.api("Subsonic 返回格式异常")
        }
        if string(response["status"]) == "failed" {
            let message = (response["error"] as? [String: Any]).map { string($0["message"]) } ?? "请求失败"
            throw ProviderError.api(message)
        }
        return response
    }

    private func basePairs() -> [(String, String)] {
        [
            ("u", username), ("p", password), ("v", "1.16.1"),
            ("c", "myMusic"), ("f", "json")
        ]
    }

    private func baseQuery() -> String {
        ProviderHTTP.query(basePairs())
    }

    private func coverURL(_ id: String) -> String {
        guard !id.isEmpty, isConfigured else { return "" }
        return "\(server)/rest/getCoverArt.view?\(baseQuery())&id=\(ProviderHTTP.encode(id))"
    }

    private func parseSong(_ item: [String: Any]) -> Song? {
        let id = string(item["id"])
        guard !id.isEmpty else { return nil }
        return Song(
            id: "subsonic:\(id)", source: "subsonic", nativeID: id,
            name: string(item["title"]), artist: string(item["artist"]),
            album: string(item["album"]), cover: coverURL(string(item["coverArt"])),
            durationMS: int(item["duration"]) * 1000,
            ext: string(item["suffix"]), bitrate: int(item["bitRate"]),
            size: Int64(string(item["size"])) ?? 0, albumID: string(item["albumId"]),
            link: "",
            extra: ["subsonic_id": id]
        )
    }

    private func subsonicID(_ song: Song) -> String {
        let raw = song.extra["subsonic_id"] ?? song.nativeID
        return raw.isEmpty ? song.id.replacingOccurrences(of: "subsonic:", with: "") : raw
    }

    private func int(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? String { return Int(value) ?? 0 }
        return 0
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? Int { return String(value) }
        return ""
    }

    private func firstMatch(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[valueRange])
    }
}
