import Foundation

/// 咪咕音乐：公开搜索、专辑/歌手搜索、取流、歌词。
/// 取流接口必须带 `channel=0146832` 与 `copyrightId`；只有 `contentId` 会报
/// “参数校验失败 copyrightId:must not be blank”。
final class MiguProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "migu", name: "咪咕音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchAlbum: true, searchArtist: true,
        loginRequired: false, note: "公开接口；VIP 档取决于单曲版权"
    )

    private let http = ProviderHTTP.shared
    private let searchURL = "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/search_all.do"
    private let listenURL = "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/sub/listen.do"
    private let channel = "0146832"
    private let androidUA = "Android_migu/7.41.13 okhttp/3.12.13"

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let safePage = max(1, page)
        let safeLimit = min(50, max(1, limit))
        let result = try await search(cookie: cookie, keyword: keyword, page: safePage, limit: safeLimit)
        guard let root = result.jsonObject,
              let data = root["songResultData"] as? [String: Any],
              let list = data["result"] as? [[String: Any]] else {
            return SongSearchPage(songs: [], page: safePage, hasMore: false)
        }
        let songs = list.compactMap(parseSong)
        return SongSearchPage(songs: songs, page: safePage, hasMore: songs.count >= safeLimit)
    }

    private func search(cookie: String, keyword: String, page: Int, limit: Int) async throws -> HTTPResult {
        let switchJSON = #"{"song":1,"album":1,"singer":1}"#
        let url = searchURL + "?" + query([
            ("text", keyword), ("pageNo", String(page)), ("pageSize", String(limit)),
            ("searchSwitch", switchJSON)
        ])
        return try await http.get(url, headers: [
            "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
            "Accept": "application/json"
        ], cookie: cookie)
    }

    private func parseSong(_ item: [String: Any]) -> Song? {
        let contentID = string(item["contentId"])
        let copyrightID = string(item["copyrightId"])
        let nativeID = contentID.isEmpty ? string(item["id"]) : contentID
        guard !nativeID.isEmpty else { return nil }
        let singers = item["singers"] as? [[String: Any]] ?? []
        let artist = singers.compactMap { string($0["name"]) }.filter { !$0.isEmpty }.joined(separator: " / ")
        let albums = item["albums"] as? [[String: Any]] ?? []
        let album = albums.first.map { string($0["name"]) } ?? ""
        let albumID = albums.first.map { string($0["id"]) } ?? ""
        let cover = bestImage(item["imgItems"])
        let rates = item["rateFormats"] as? [[String: Any]] ?? []
        let bitrate = rates.compactMap { int($0["bitrate"]) }.max() ?? 0
        return Song(
            id: "migu:\(nativeID)", source: "migu", nativeID: nativeID,
            name: clean(string(item["name"])), artist: clean(artist), album: clean(album),
            cover: cover, durationMS: int(item["duration"]) * 1000, bitrate: bitrate,
            albumID: albumID, link: "https://music.migu.cn/v3/music/song/\(string(item["id"]))",
            extra: [
                "content_id": contentID, "copyright_id": copyrightID,
                "resource_type": string(item["resourceType"]).isEmpty ? "2" : string(item["resourceType"]),
                "song_id": string(item["id"]), "lyric_url": string(item["lyricUrl"]),
                "album_id": albumID
            ],
            isVIP: false
        )
    }

    // MARK: - 取流

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let tones: [String]
        switch quality {
        case .lossless, .hires, .spatial: tones = ["SQ", "HQ", "PQ"]
        case .high: tones = ["HQ", "PQ"]
        case .standard, .preview: tones = ["PQ"]
        case .auto: tones = ["SQ", "HQ", "PQ"]
        }
        var lastError: Error = ProviderError.unavailable
        for tone in tones {
            do {
                if let stream = try await fetchStream(song: song, tone: tone, cookie: cookie) {
                    if quality == .lossless && stream.quality.rank < AudioQuality.lossless.rank { continue }
                    if quality == .high && stream.quality.rank < AudioQuality.high.rank { continue }
                    return stream
                }
            } catch { lastError = error }
        }
        throw lastError
    }

    private func fetchStream(song: Song, tone: String, cookie: String) async throws -> PlayableStream? {
        let contentID = song.extra["content_id"] ?? song.nativeID
        let copyrightID = song.extra["copyright_id"] ?? ""
        guard !contentID.isEmpty, !copyrightID.isEmpty else { return nil }
        let params: [(String, String)] = [
            ("netType", "01"), ("resourceType", song.extra["resource_type"] ?? "2"),
            ("contentId", contentID), ("toneFlag", tone), ("copyrightId", copyrightID),
            ("songId", song.extra["song_id"] ?? ""), ("albumId", song.extra["album_id"] ?? ""),
            ("channel", channel), ("userId", ""),
        ]
        let result = try await http.get(listenURL + "?" + query(params), headers: [
            "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
            "Accept": "application/json"
        ], cookie: cookie)
        guard let root = result.jsonObject,
              let list = root["songListens"] as? [[String: Any]],
              let first = list.first else { return nil }
        let playURL = string(first["url"])
        guard !playURL.isEmpty, !playURL.contains("encryption") else { return nil }
        let actualTone = string(first["formatType"]).isEmpty ? tone : string(first["formatType"])
        let format = string(first["fileType"]).isEmpty ? urlExtension(playURL) : string(first["fileType"])
        let size = Int64(string(first["size"])) ?? 0
        let bitrate = nominalBitrate(actualTone)
        let quality: AudioQuality
        if actualTone.hasPrefix("SQ") || format == "flac" { quality = .lossless }
        else if actualTone.hasPrefix("HQ") { quality = .high }
        else { quality = .standard }
        return PlayableStream(url: playURL, ext: format, bitrate: bitrate,
                              quality: quality, preview: string(first["showTag"]).contains("试听"),
                              extra: ["tone": actualTone, "size": String(size)])
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [
            .init(quality: .auto, label: "自动", detail: "SQ → HQ → PQ"),
            .init(quality: .standard, label: "标准", detail: "PQ"),
            .init(quality: .high, label: "高音质", detail: "HQ 320k"),
            .init(quality: .lossless, label: "无损", detail: "SQ FLAC"),
        ]
    }

    // MARK: - 歌词

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let lyricURL = song.extra["lyric_url"] ?? ""
        guard !lyricURL.isEmpty else { throw ProviderError.empty }
        let result = try await http.get(lyricURL, headers: [
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/143.0.0.0 Safari/537.36",
            "Referer": "https://music.migu.cn/"
        ], cookie: cookie)
        let text = result.text
        guard !text.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: text, translation: nil)
    }

    // MARK: - 专辑 / 歌手

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        let url = "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/queryAlbumSong?" +
            query([("albumId", id), ("pageNo", "1"), ("pageSize", "200")])
        let result = try await http.get(url, headers: [
            "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
            "Accept": "application/json"
        ], cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["data"] as? [String: Any],
              let list = data["songList"] as? [[String: Any]] else { throw ProviderError.empty }
        return list.compactMap(parseAlbumSong)
    }

    private func parseAlbumSong(_ item: [String: Any]) -> Song? {
        let contentID = string(item["contentId"])
        let nativeID = contentID.isEmpty ? string(item["songId"]) : contentID
        guard !nativeID.isEmpty else { return nil }
        let albumID = string(item["albumId"])
        return Song(
            id: "migu:\(nativeID)", source: "migu", nativeID: nativeID,
            name: clean(string(item["songName"])), artist: clean(string(item["singer"])),
            album: clean(string(item["album"])), cover: bestImage(item["albumImgs"]),
            durationMS: 0, albumID: albumID,
            link: "https://music.migu.cn/v3/music/song/\(string(item["songId"]))",
            extra: [
                "content_id": contentID, "copyright_id": string(item["copyrightId"]),
                "resource_type": string(item["resourceType"]).isEmpty ? "2" : string(item["resourceType"]),
                "song_id": string(item["songId"]), "album_id": albumID,
                "lyric_url": string(item["lyricUrl"])
            ]
        )
    }

    func albumDetail(cookie: String, id: String) async throws -> AlbumDetail {
        let songs = try await albumSongs(cookie: cookie, id: id)
        guard let first = songs.first else { throw ProviderError.empty }
        let summary = AlbumSummary(
            id: "migu:\(id)", name: first.album, source: "migu", cover: first.cover,
            artist: first.artist, trackCount: songs.count
        )
        return AlbumDetail(summary: summary, songs: songs)
    }

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        let result = try await search(cookie: cookie, keyword: keyword, page: page, limit: limit)
        guard let root = result.jsonObject,
              let data = root["albumResultData"] as? [String: Any],
              let list = data["result"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["id"])
            guard !id.isEmpty else { return nil }
            return AlbumSummary(
                id: "migu:\(id)", name: clean(string(item["name"])), source: "migu",
                cover: bestImage(item["imgItems"]), artist: clean(string(item["singer"])),
                releaseDate: string(item["publishDate"]), intro: clean(string(item["desc"])),
                trackCount: 0
            )
        }
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let result = try await search(cookie: cookie, keyword: keyword, page: page, limit: limit)
        guard let root = result.jsonObject,
              let data = root["singerResultData"] as? [String: Any],
              let list = data["result"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["id"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "migu:\(id)", source: "migu", name: clean(string(item["name"])),
                cover: bestImage(item["imgItems"]),
                link: "https://music.migu.cn/v3/music/artist/\(id)",
                extra: ["artist_id": id]
            )
        }
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let id = firstMatch(link, #"music\.migu\.cn/v3/music/song/(\d+)"#) else { throw ProviderError.badURL }
        let result = try await http.get("https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/resourceinfo.do?" +
                                        query([("resourceType", "2"), ("resourceId", id)]),
                                        headers: ["User-Agent": androidUA, "Referer": "https://music.migu.cn/"])
        if let list = result.jsonObject?["resource"] as? [[String: Any]], let item = list.first {
            return parseSong(item) ?? Song(id: "migu:\(id)", source: "migu", nativeID: id, name: "", link: link)
        }
        return Song(id: "migu:\(id)", source: "migu", nativeID: id, name: "", link: link)
    }

    // MARK: - 工具

    private func bestImage(_ value: Any?) -> String {
        guard let items = value as? [[String: Any]] else { return "" }
        let sorted = items.sorted { int($0["imgSizeType"]) > int($1["imgSizeType"]) }
        return sorted.first.map { string($0["img"]) } ?? ""
    }

    private func nominalBitrate(_ tone: String) -> Int {
        if tone.hasPrefix("SQ") { return 999 }
        if tone.hasPrefix("HQ") { return 320 }
        if tone.hasPrefix("PQ") { return 128 }
        if tone.hasPrefix("LQ") { return 64 }
        return 0
    }

    private func query(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(ProviderHTTP.encode($0.0))=\(ProviderHTTP.encode($0.1))" }.joined(separator: "&")
    }

    private func int(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? Double { return Int(value) }
        if let value = value as? String { return Int(value.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? Int { return String(value) }
        if let value = value as? Double { return String(value) }
        return ""
    }

    private func clean(_ value: String) -> String {
        value.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
