import Foundation

/// Spotify 官方 Web API 移植（需要 access token，整曲受 DRM 限制，只有 preview_url 可直放）。
/// 把 token 粘贴到“音乐源 → Spotify → 粘贴 Cookie”里即可；token 存在本机，不参与同步。
final class SpotifyProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "spotify", name: "Spotify",
        search: true, download: false, lyrics: false, parseSong: true,
        searchPlaylist: true, playlistSongs: true, parsePlaylist: true,
        searchAlbum: true, searchArtist: true, albumSongs: true, parseAlbum: true,
        userPlaylists: true, playlistWrite: true,
        loginRequired: true,
        note: "需要 access token；官方 API 只返回 30 秒试听，收藏/歌单写入已接"
    )

    private let http = ProviderHTTP.shared
    private let api = "https://api.spotify.com/v1"
    private let market = "from_token"

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let result = try await get("/search", query: [
            ("q", keyword), ("type", "track"), ("limit", "\(min(limit, 20))"),
            ("offset", "\((page - 1) * limit)"), ("market", market)
        ], token: token(cookie))
        guard let tracks = result.jsonObject?["tracks"] as? [String: Any],
              let items = tracks["items"] as? [[String: Any]] else {
            throw ProviderError.api("Spotify 搜索返回为空")
        }
        let songs = items.compactMap(song)
        let total = int(tracks["total"])
        return SongSearchPage(songs: songs, page: page, hasMore: page * limit < total)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let id = Self.trackLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 Spotify 歌曲链接")
        }
        let result = try await get("/tracks/\(id)", query: [("market", market)], token: token(cookie))
        guard let item = result.jsonObject else { throw ProviderError.api("Spotify 曲目不存在") }
        return song(item) ?? Song(id: id, source: "spotify", name: "", artist: "")
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let item: [String: Any]
        if let preview = song.url.nonEmpty {
            return PlayableStream(url: preview, ext: "m4a", quality: .preview)
        }
        let result = try await get("/tracks/\(song.nativeID)", query: [("market", market)], token: token(cookie))
        guard let root = result.jsonObject else { throw ProviderError.api("Spotify 曲目不存在") }
        item = root
        guard let preview = string(item["preview_url"]).nonEmpty else {
            throw ProviderError.api("Spotify 仅支持 preview（30 秒试听），该曲没有试听地址")
        }
        return PlayableStream(url: preview, ext: "m4a", quality: .preview)
    }

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let result = try await get("/search", query: [
            ("q", keyword), ("type", "playlist"), ("limit", "\(min(limit, 20))"),
            ("offset", "\((page - 1) * limit)"), ("market", market)
        ], token: token(cookie))
        guard let root = result.jsonObject?["playlists"] as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let id = string(item["id"]).nonEmpty else { return nil }
            return PlaylistItem(
                id: id, source: "spotify", name: string(item["name"]), cover: image(item),
                trackCount: int((item["tracks"] as? [String: Any])?["total"]),
                creator: string((item["owner"] as? [String: Any])?["display_name"]),
                link: string((item["external_urls"] as? [String: Any])?["spotify"])
            )
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let playlistID = id.replacingOccurrences(of: "spotify:pl:", with: "")
        let result = try await get("/playlists/\(playlistID)/tracks", query: [
            ("limit", "50"), ("offset", "0"), ("market", market)
        ], token: token(cookie))
        guard let items = result.jsonObject?["items"] as? [[String: Any]] else {
            throw ProviderError.api("Spotify 歌单不存在")
        }
        return items.compactMap { wrapper in
            guard let track = wrapper["track"] as? [String: Any] else { return nil }
            return song(track)
        }
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = Self.playlistLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 Spotify 歌单链接")
        }
        let songs = try await playlistSongs(cookie: cookie, id: id)
        let playlistID = id.replacingOccurrences(of: "spotify:pl:", with: "")
        let result = try await get("/playlists/\(playlistID)", query: [("market", market)], token: token(cookie))
        let root = result.jsonObject
        let playlist = PlaylistItem(
            id: id, source: "spotify", name: string(root?["name"]), cover: image(root),
            trackCount: songs.count, creator: string((root?["owner"] as? [String: Any])?["display_name"]),
            intro: string(root?["description"]), link: "https://open.spotify.com/playlist/\(id)"
        )
        return CollectionResult(kind: .playlist, playlist: playlist, songs: songs)
    }

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        let result = try await get("/search", query: [
            ("q", keyword), ("type", "album"), ("limit", "\(min(limit, 20))"),
            ("offset", "\((page - 1) * limit)"), ("market", market)
        ], token: token(cookie))
        guard let root = result.jsonObject?["albums"] as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let id = string(item["id"]).nonEmpty else { return nil }
            let artists = (item["artists"] as? [[String: Any]] ?? []).compactMap { string($0["name"]) }.joined(separator: "、")
            return AlbumSummary(
                id: id, name: string(item["name"]), source: "spotify", cover: image(item),
                artist: artists, releaseDate: string(item["release_date"]), trackCount: int(item["total_tracks"])
            )
        }
    }

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        let result = try await get("/albums/\(id)/tracks", query: [
            ("limit", "50"), ("offset", "0"), ("market", market)
        ], token: token(cookie))
        guard let items = result.jsonObject?["items"] as? [[String: Any]] else {
            throw ProviderError.api("Spotify 专辑不存在")
        }
        return items.compactMap { item -> Song? in
            guard let id = string(item["id"]).nonEmpty else { return nil }
            return Song(
                id: id, source: "spotify", nativeID: id, name: string(item["name"]),
                artist: (item["artists"] as? [[String: Any]] ?? []).compactMap { string($0["name"]) }.joined(separator: "、"),
                durationMS: int(item["duration_ms"]),
                link: string((item["external_urls"] as? [String: Any])?["spotify"]),
                extra: ["spotify_id": id]
            )
        }
    }

    func parseAlbum(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = Self.albumLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 Spotify 专辑链接")
        }
        let songs = try await albumSongs(cookie: cookie, id: id)
        let result = try await get("/albums/\(id)", query: [("market", market)], token: token(cookie))
        let root = result.jsonObject
        let artists = (root?["artists"] as? [[String: Any]] ?? []).compactMap { string($0["name"]) }.joined(separator: "、")
        let album = AlbumSummary(
            id: id, name: string(root?["name"]), source: "spotify", cover: image(root),
            artist: artists, releaseDate: string(root?["release_date"]), trackCount: songs.count
        )
        return CollectionResult(kind: .album, album: album, songs: songs)
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let result = try await get("/search", query: [
            ("q", keyword), ("type", "artist"), ("limit", "\(min(limit, 20))"),
            ("offset", "\((page - 1) * limit)")
        ], token: token(cookie))
        guard let root = result.jsonObject?["artists"] as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let id = string(item["id"]).nonEmpty else { return nil }
            return PlaylistItem(
                id: id, source: "spotify", name: string(item["name"]), cover: image(item),
                creator: "Spotify Artist", link: string((item["external_urls"] as? [String: Any])?["spotify"])
            )
        }
    }

    func artistSongs(cookie: String, id: String) async throws -> [Song] {
        let result = try await get("/artists/\(id)/top-tracks", query: [("market", market)], token: token(cookie))
        guard let items = result.jsonObject?["tracks"] as? [[String: Any]] else { return [] }
        return items.compactMap(song)
    }

    // MARK: - 账号收藏 / 歌单

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        let result = try await get("/me", query: [], token: token(cookie))
        guard let root = result.jsonObject else { throw ProviderError.empty }
        let product = string(root["product"]).lowercased()
        return ProviderAccount(
            nickname: string(root["display_name"]).nonEmpty ?? "Spotify 用户",
            avatar: image(root),
            detail: product == "premium" ? "Premium" : "Free",
            isVIP: product == "premium",
            uid: string(root["id"])
        )
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let safeLimit = min(50, max(1, limit))
        let result = try await get("/me/playlists", query: [
            ("limit", "\(safeLimit)"), ("offset", "\((max(1, page) - 1) * safeLimit)")
        ], token: token(cookie))
        guard let root = result.jsonObject, let items = root["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let raw = string(item["id"]).nonEmpty else { return nil }
            return PlaylistItem(
                id: "spotify:pl:\(raw)", source: "spotify", name: string(item["name"]),
                cover: image(item), trackCount: int((item["tracks"] as? [String: Any])?["total"]),
                creator: string((item["owner"] as? [String: Any])?["display_name"]),
                link: string((item["external_urls"] as? [String: Any])?["spotify"]),
                extra: ["spotify_id": raw]
            )
        }
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        let id = song.extra["spotify_id"] ?? song.nativeID
        guard !id.isEmpty else { throw ProviderError.unsupported("收藏（缺 Spotify ID）") }
        _ = try await send("PUT", "/me/tracks", query: [("ids", id)], body: nil, token: token(cookie))
        return id
    }

    func uncollectTrack(cookie: String, song: Song) async throws -> String? {
        let id = song.extra["spotify_id"] ?? song.nativeID
        guard !id.isEmpty else { throw ProviderError.unsupported("取消收藏（缺 Spotify ID）") }
        _ = try await send("DELETE", "/me/tracks", query: [("ids", id)], body: nil, token: token(cookie))
        return id
    }

    func playlistWritable(cookie: String, id: String) async throws -> Bool? {
        id.hasPrefix("spotify:pl:")
    }

    func addSong(cookie: String, playlistID: String, song: Song) async throws {
        let raw = playlistID.replacingOccurrences(of: "spotify:pl:", with: "")
        let id = song.extra["spotify_id"] ?? song.nativeID
        guard !raw.isEmpty, !id.isEmpty else { throw ProviderError.unsupported("歌单写入（缺 Spotify ID）") }
        _ = try await send("POST", "/playlists/\(raw)/tracks", query: [], body: ["uris": ["spotify:track:\(id)"]], token: token(cookie))
    }

    func removeSong(cookie: String, playlistID: String, song: Song) async throws {
        let raw = playlistID.replacingOccurrences(of: "spotify:pl:", with: "")
        let id = song.extra["spotify_id"] ?? song.nativeID
        guard !raw.isEmpty, !id.isEmpty else { throw ProviderError.unsupported("歌单移除（缺 Spotify ID）") }
        _ = try await send("DELETE", "/playlists/\(raw)/tracks", query: [],
                          body: ["tracks": [["uri": "spotify:track:\(id)"]]], token: token(cookie))
    }

    // MARK: - 映射

    private func song(_ item: [String: Any]) -> Song? {
        guard let id = string(item["id"]).nonEmpty else { return nil }
        let artists = (item["artists"] as? [[String: Any]] ?? []).compactMap { string($0["name"]) }.joined(separator: "、")
        let album = item["album"] as? [String: Any]
        return Song(
            id: id, source: "spotify", nativeID: id, name: string(item["name"]),
            artist: artists, album: string(album?["name"]), cover: image(album ?? item),
            durationMS: int(item["duration_ms"]),
            url: string(item["preview_url"]), ext: "m4a",
            link: string((item["external_urls"] as? [String: Any])?["spotify"]),
            extra: ["spotify_id": id],
            isVIP: item["preview_url"] == nil
        )
    }

    private func image(_ item: [String: Any]?) -> String {
        guard let item, let images = item["images"] as? [[String: Any]], let first = images.first else { return "" }
        return string(first["url"])
    }

    private func token(_ cookie: String) throws -> String {
        let trimmed = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProviderError.loginRequired }
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let access = root["access_token"] as? String, !access.isEmpty {
            return access
        }
        if trimmed.lowercased().hasPrefix("bearer ") { return String(trimmed.dropFirst(7)) }
        return trimmed
    }

    private func send(_ method: String, _ path: String, query: [(String, String)],
                      body: Any?, token: String) async throws -> HTTPResult {
        var url = api + path
        if !query.isEmpty { url += "?" + ProviderHTTP.query(query) }
        var payload: Data?
        if let body {
            payload = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        }
        var headers = ["Authorization": "Bearer \(token)", "Accept": "application/json"]
        if payload != nil { headers["Content-Type"] = "application/json" }
        let result = try await http.request(url, method: method, headers: headers, cookie: "", body: payload)
        if result.status == 401 { throw ProviderError.loginRequired }
        if result.status >= 400 {
            let message = (result.jsonObject?["error"] as? [String: Any]).map { string($0["message"]) } ?? ""
            throw ProviderError.api(message.isEmpty ? "Spotify 请求失败（\(result.status)）" : message)
        }
        return result
    }

    private func get(_ path: String, query: [(String, String)], token: String) async throws -> HTTPResult {
        let url = api + path + "?" + ProviderHTTP.query(query)
        let result = try await http.get(url, headers: ["Authorization": "Bearer \(token)", "Accept": "application/json"], cookie: "")
        guard result.status != 401 else { throw ProviderError.loginRequired }
        return result
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func int(_ value: Any?) -> Int { Int(string(value)) ?? 0 }

    private static let trackLink = try! NSRegularExpression(pattern: #"open\.spotify\.com/track/([A-Za-z0-9]+)"#)
    private static let albumLink = try! NSRegularExpression(pattern: #"open\.spotify\.com/album/([A-Za-z0-9]+)"#)
    private static let playlistLink = try! NSRegularExpression(pattern: #"open\.spotify\.com/playlist/([A-Za-z0-9]+)"#)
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
