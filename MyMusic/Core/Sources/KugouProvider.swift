import Foundation

/// 酷狗音乐：公开搜索、歌词、专辑/歌手/歌单搜索。
/// 播放地址受版权限制时接口会返回空 `url`；这时交给聚合层换源，不把空地址当成功。
final class KugouProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "kugou", name: "酷狗音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, searchAlbum: true, searchArtist: true,
        loginRequired: false, note: "公开搜索与歌词；部分歌曲取流需版权"
    )

    private let http = ProviderHTTP.shared
    private let searchAPI = "http://mobilecdn.kugou.com/api/v3/search/song"
    private let streamAPI = "http://m.kugou.com/app/i/getSongInfo.php"

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let safePage = max(1, page)
        let safeLimit = min(50, max(1, limit))
        let url = searchAPI + "?" + query([
            ("format", "json"), ("keyword", keyword), ("page", String(safePage)),
            ("pagesize", String(safeLimit)), ("showtype", "1")
        ])
        let result = try await http.get(url, headers: headers(), cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["data"] as? [String: Any],
              let list = data["info"] as? [[String: Any]] else {
            return SongSearchPage(songs: [], page: safePage, hasMore: false)
        }
        let songs = list.compactMap(parseSong)
        return SongSearchPage(songs: songs, page: safePage, hasMore: songs.count >= safeLimit)
    }

    /// 酷狗歌单曲目。链接形如 `kugou.com/yy/special/single/{id}.html`；
    /// 走 mobilecdn 的 special/song 分页，字段和搜索结果同一套。
    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let clean = id.replacingOccurrences(of: "kugou:pl:", with: "")
            .replacingOccurrences(of: "specialid=", with: "")
        guard !clean.isEmpty else { throw ProviderError.badURL }
        var songs: [Song] = []
        var page = 1
        while page <= 8 {
            let url = "https://mobilecdn.kugou.com/api/v3/special/song?" + query([
                ("specialid", clean), ("page", String(page)), ("pagesize", "100"),
                ("version", "9108"), ("plat", "0"), ("with_res_tag", "0")
            ])
            let result = try await http.get(url, headers: headers(), cookie: cookie)
            guard let root = result.jsonObject,
                  let data = root["data"] as? [String: Any] else { break }
            let info = (data["info"] as? [[String: Any]]) ?? []
            if info.isEmpty { break }
            for item in info {
                if let song = parseSong(item) { songs.append(song) }
            }
            let total = int(data["total"])
            if total > 0, songs.count >= total { break }
            if info.count < 100 { break }
            page += 1
        }
        guard !songs.isEmpty else { throw ProviderError.empty }
        return songs
    }

    private func parseSong(_ item: [String: Any]) -> Song? {
        let hash = string(item["hash"]).lowercased()
        guard !hash.isEmpty else { return nil }
        let duration = int(item["duration"])
        let cover = songCover(item)
        return Song(
            id: "kugou:\(hash)", source: "kugou", nativeID: hash,
            name: string(item["songname"]), artist: string(item["singername"]),
            album: string(item["album_name"]), cover: cover,
            durationMS: duration * 1000, bitrate: int(item["bitrate"]),
            size: Int64(int(item["filesize"])), albumID: string(item["album_id"]),
            link: "https://www.kugou.com/song/#hash=\(hash)",
            extra: ["hash": hash, "album_id": string(item["album_id"]),
                    "audio_id": string(item["audio_id"]), "album_audio_id": string(item["album_audio_id"])]
        )
    }

    // MARK: - 取流

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let hash = song.extra["hash"] ?? song.nativeID
        guard !hash.isEmpty else { throw ProviderError.badURL }
        let url = streamAPI + "?" + query([("cmd", "playInfo"), ("hash", hash)])
        let result = try await http.get(url, headers: headers(), cookie: cookie)
        guard let root = result.jsonObject else { throw ProviderError.empty }
        let playURL = string(root["url"])
        guard !playURL.isEmpty else { throw ProviderError.unavailable }
        let ext = string(root["extName"]).isEmpty ? urlExtension(playURL) : string(root["extName"])
        let bitrate = int(root["bitRate"])
        let actual: AudioQuality = bitrate >= 320 ? .high : .standard
        if quality != .auto && actual.rank < quality.rank {
            throw ProviderError.api("酷狗返回的音质是 \(actual.label)，达不到 \(quality.label)")
        }
        return PlayableStream(url: playURL, ext: ext, bitrate: bitrate, quality: actual)
    }

    // MARK: - 歌词

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let hash = song.extra["hash"] ?? song.nativeID
        guard !hash.isEmpty else { throw ProviderError.empty }
        let searchURL = "https://krcs.kugou.com/search?" + query([
            ("ver", "1"), ("man", "yes"), ("client", "mobi"),
            ("keyword", ""), ("duration", String(max(1, song.durationMS / 1000))), ("hash", hash)
        ])
        let searchResult = try await http.get(searchURL, headers: headers(), cookie: cookie)
        guard let root = searchResult.jsonObject,
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first else {
            throw ProviderError.empty
        }
        let id = string(first["id"])
        let accessKey = string(first["accesskey"])
        guard !id.isEmpty, !accessKey.isEmpty else { throw ProviderError.empty }
        func fetch(_ format: String) async throws -> String {
            let url = "https://lyrics.kugou.com/download?" + query([
                ("ver", "1"), ("client", "pc"), ("id", id), ("accesskey", accessKey),
                ("fmt", format), ("charset", "utf8")
            ])
            let result = try await http.get(url, headers: headers(), cookie: cookie)
            guard let body = result.jsonObject, let content = body["content"] as? String else {
                throw ProviderError.empty
            }
            return content
        }

        // KRC 带逐字时间轴，优先使用；解密/解压失败再退回普通 LRC。
        if let krc = try? await fetch("krc"), let doc = KRCConverter.document(fromBase64: krc), !doc.isEmpty {
            return doc
        }
        let lrcBase64 = try await fetch("lrc")
        guard let decoded = Data(base64Encoded: lrcBase64),
              let text = String(data: decoded, encoding: .utf8), !text.isEmpty else {
            throw ProviderError.empty
        }
        return LRCParser.parse(original: text, translation: nil)
    }

    // MARK: - 歌单 / 专辑 / 歌手

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let url = "http://mobilecdn.kugou.com/api/v3/search/playlist?" + query([
            ("format", "json"), ("keyword", keyword), ("page", String(max(1, page))),
            ("pagesize", String(min(50, max(1, limit)))), ("showtype", "1")
        ])
        let result = try await http.get(url, headers: headers(), cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["data"] as? [String: Any],
              let list = data["info"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["specialid"]).isEmpty ? string(item["id"]) : string(item["specialid"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "kugou:\(id)", source: "kugou", name: string(item["specialname"]),
                cover: string(item["imgurl"]), trackCount: int(item["songcount"]),
                playCount: int(item["playcount"]), creator: string(item["nickname"]),
                intro: string(item["intro"]),
                link: "https://www.kugou.com/yy/special/single/\(id).html",
                extra: ["playlist_id": id]
            )
        }
    }

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        let url = "http://mobilecdn.kugou.com/api/v3/search/album?" + query([
            ("format", "json"), ("keyword", keyword), ("page", String(max(1, page))),
            ("pagesize", String(min(50, max(1, limit)))), ("showtype", "1")
        ])
        let result = try await http.get(url, headers: headers(), cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["data"] as? [String: Any],
              let list = data["info"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["albumid"]).isEmpty ? string(item["album_id"]) : string(item["albumid"])
            guard !id.isEmpty else { return nil }
            return AlbumSummary(
                id: "kugou:\(id)", name: string(item["albumname"]), source: "kugou",
                cover: string(item["imgurl"]), artist: string(item["singername"]),
                releaseDate: string(item["publishtime"]), trackCount: int(item["songcount"])
            )
        }
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let url = "http://mobilecdn.kugou.com/api/v3/search/singer?" + query([
            ("format", "json"), ("keyword", keyword), ("page", String(max(1, page))),
            ("pagesize", String(min(50, max(1, limit)))), ("showtype", "1")
        ])
        let result = try await http.get(url, headers: headers(), cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["data"] as? [String: Any],
              let list = data["info"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["singerid"]).isEmpty ? string(item["id"]) : string(item["singerid"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "kugou:\(id)", source: "kugou", name: string(item["singername"]),
                cover: string(item["imgurl"]), trackCount: int(item["songcount"]),
                intro: string(item["intro"]),
                link: "https://www.kugou.com/singer/\(id).html",
                extra: ["artist_id": id]
            )
        }
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let hash = firstMatch(link, #"hash=([a-zA-Z0-9]+)"#) else { throw ProviderError.badURL }
        return Song(id: "kugou:\(hash)", source: "kugou", nativeID: hash, name: "", link: link,
                    extra: ["hash": hash])
    }

    // MARK: - 工具

    private func headers() -> [String: String] {
        ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
         "Referer": "https://www.kugou.com/"]
    }

    private func songCover(_ item: [String: Any]) -> String {
        if let trans = item["trans_param"] as? [String: Any],
           let union = trans["union_cover"] as? String, !union.isEmpty {
            return union.replacingOccurrences(of: "{size}", with: "400")
        }
        return ""
    }

    private func query(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(ProviderHTTP.encode($0.0))=\(ProviderHTTP.encode($0.1))" }.joined(separator: "&")
    }

    private func int(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? Double { return Int(value) }
        if let value = value as? String { return Int(value) ?? 0 }
        return 0
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? Int { return String(value) }
        if let value = value as? Double { return String(value) }
        return ""
    }

    private func urlExtension(_ url: String) -> String {
        URL(string: url)?.pathExtension.lowercased() ?? "mp3"
    }

    private func firstMatch(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[valueRange])
    }
}
