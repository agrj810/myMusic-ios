import Foundation

/// 咪咕音乐：公开搜索、专辑/歌手搜索、取流、歌词。
/// 取流接口必须带 `channel=0146832` 与 `copyrightId`；只有 `contentId` 会报
/// “参数校验失败 copyrightId:must not be blank”。
final class MiguProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "migu", name: "咪咕音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, recommendedPlaylists: true, playlistSongs: true,
        searchAlbum: true, searchArtist: true,
        playlistCategories: true, topLists: true, topListSongs: true, hotSongs: true,
        listeningModes: true,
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

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        try await searchPlaylists(cookie: cookie, keyword: "华语", page: 1, limit: 30)
    }

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let switchJSON = #"{"song":0,"album":0,"singer":0,"tagSong":0,"mvSong":0,"songlist":1,"bestShow":1}"#
        let url = searchURL + "?" + query([
            ("ua", "Android_migu"), ("version", "5.0.1"), ("text", keyword),
            ("pageNo", String(max(1, page))), ("pageSize", String(min(50, max(1, limit)))),
            ("searchSwitch", switchJSON)
        ])
        let result = try await http.get(url, headers: [
            "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
            "Accept": "application/json"
        ], cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["songListResultData"] as? [String: Any],
              let rows = data["result"] as? [[String: Any]] else { return [] }
        return rows.compactMap { item in
            let id = string(item["id"]).trimmingCharacters(in: .whitespaces)
            let name = clean(string(item["name"]))
            guard !id.isEmpty, !name.isEmpty else { return nil }
            return PlaylistItem(
                id: "migu:\(id)", source: "migu", name: name,
                cover: bestImage(item["imgItems"]).isEmpty ? string(item["musicListPicUrl"]) : bestImage(item["imgItems"]),
                trackCount: int(item["musicNum"]), playCount: int(item["playNum"]),
                creator: string(item["userName"]).isEmpty ? string(item["ownerName"]) : string(item["userName"]),
                link: "https://music.migu.cn/v3/music/playlist/\(id)",
                extra: ["playlist_id": id, "resource_type": string(item["resourceType"]).isEmpty ? "2021" : string(item["resourceType"])]
            )
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let playlistID = normalizePlaylistID(id)
        guard !playlistID.isEmpty, playlistID.allSatisfy({ $0.isNumber }) else {
            throw ProviderError.badURL
        }
        var songs: [Song] = []
        var seen = Set<String>()
        var page = 1
        while page <= 20 {
            let url = "https://app.c.nf.migu.cn/MIGUM3.0/resource/playlist/song/v2.0?" + query([
                ("pageNo", String(page)), ("pageSize", "50"), ("playlistId", playlistID)
            ])
            let result = try await http.get(url, headers: [
                "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
                "Accept": "application/json"
            ], cookie: cookie)
            guard let root = result.jsonObject else { throw ProviderError.empty }
            let code = string(root["code"])
            if !code.isEmpty && code != "000000" { throw ProviderError.api(string(root["info"]).isEmpty ? code : string(root["info"])) }
            guard let data = root["data"] as? [String: Any],
                  let rows = data["songList"] as? [[String: Any]], !rows.isEmpty else { break }
            let before = songs.count
            for row in rows {
                guard let song = parseSong(row) else { continue }
                let key = song.extra["content_id"] ?? song.nativeID
                if seen.insert(key).inserted { songs.append(song) }
            }
            if rows.count < 50 || songs.count == before { break }
            page += 1
        }
        if songs.isEmpty { throw ProviderError.empty }
        return songs
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        Self.categoryKeywords.map { item in
            PlaylistCategory(name: item.0, source: "migu", group: item.0)
        }
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let keyword = id.trimmingCharacters(in: .whitespaces).isEmpty ? "华语" : id
        return try await searchPlaylists(cookie: cookie, keyword: keyword, page: page, limit: limit)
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

    /// 榜单接口的 songData 字段名和搜索接口不一致：歌手是 singerList、
    /// 专辑是 album/albumId、封面是 img1~3、名称是 songName。先归一化再复用
    /// parseSong，否则每一行都会因为缺少 singers/albums 被过滤掉。
    private func parseChartSong(_ item: [String: Any]) -> Song? {
        var normalized = item
        if normalized["singers"] == nil, let singers = item["singerList"] as? [[String: Any]] {
            normalized["singers"] = singers
        }
        if normalized["albums"] == nil {
            let name = string(item["album"])
            let albumID = string(item["albumId"])
            if !name.isEmpty || !albumID.isEmpty {
                normalized["albums"] = [["name": name, "id": albumID]]
            }
        }
        if normalized["imgItems"] == nil {
            let urls = ["img1", "img2", "img3"].compactMap { key -> String? in
                let value = string(item[key]).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            if !urls.isEmpty { normalized["imgItems"] = urls.map { ["img": $0] } }
        }
        if normalized["name"] == nil, let name = item["songName"] { normalized["name"] = name }
        if normalized["id"] == nil, let id = item["songId"] { normalized["id"] = id }
        if normalized["lyricUrl"] == nil, let lyric = item["lyricUrl"] { normalized["lyricUrl"] = lyric }
        if normalized["rateFormats"] == nil, let formats = item["audioFormats"] as? [[String: Any]] {
            normalized["rateFormats"] = formats
        }
        return parseSong(normalized)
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

    // MARK: - 账号

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        guard !cookie.trimmingCharacters(in: .whitespaces).isEmpty else { throw ProviderError.notLoggedIn }
        var fields: [String: String] = [:]
        for part in cookie.split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pieces.count == 2 { fields[pieces[0]] = pieces[1] }
        }
        func decode(_ raw: String?) -> String {
            var text = raw?.trimmingCharacters(in: .whitespaces) ?? ""
            for _ in 0..<2 { text = text.removingPercentEncoding ?? text }
            return text
        }
        var nickname = decode(fields["migu_music_nickname"])
        var avatar = decode(fields["migu_music_avatar"])
        if avatar.hasPrefix("//") { avatar = "https:" + avatar }
        if nickname.isEmpty {
            let result = try? await http.get("https://music.migu.cn/v3/api/user/getUserInfo?_=\(Int(Date().timeIntervalSince1970 * 1000))",
                                             headers: ["User-Agent": androidUA, "Referer": "https://music.migu.cn/"],
                                             cookie: cookie)
            if let root = result?.jsonObject,
               (root["success"] as? Bool) == true || (root["success"] as? String) == "true",
               let user = (root["data"] as? [String: Any])?["user"] as? [String: Any] {
                nickname = clean(string(user["nickname"]))
                if avatar.isEmpty, let art = user["avatar"] as? [String: Any] {
                    avatar = decode(string(art["midAvatar"]))
                }
            }
        }
        guard !nickname.isEmpty else { throw ProviderError.notLoggedIn }
        let platinum = (fields["migu_music_platinum"] ?? "0") == "1"
        return ProviderAccount(nickname: nickname, avatar: avatar,
                               detail: platinum ? "白金会员" : "", isVIP: platinum)
    }

    // MARK: - 排行榜

    private let hotRankID = "83048887"
    private let topListIndexURLs = [
        "https://app.u.nf.migu.cn/bmw/rank/rank-index/v2.0",
        "https://app.c.nf.migu.cn/pc/bmw/rank/rank-index/v1.0"
    ]

    /// 咪咕歌单 ID 在库里可能带 `migu:`、`migu:pl:`、`pl:` 前缀，接口只认纯数字。
    private func normalizePlaylistID(_ raw: String) -> String {
        var value = raw
        for prefix in ["migu:pl:", "migu:pid:", "migu:", "pl:"] where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
        }
        return value.split(separator: ":").last.map(String.init) ?? value
    }

    func topLists(cookie: String) async throws -> [TopList] {
        var errors: [String] = []
        for endpoint in topListIndexURLs {
            do {
                let result = try await http.get(endpoint, headers: [
                    "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
                    "channel": channel, "version": "7.41.13", "Accept": "application/json"
                ], cookie: cookie)
                guard let root = result.jsonObject else { throw ProviderError.empty }
                let code = string(root["code"])
                if !code.isEmpty && code != "000000" { throw ProviderError.api(string(root["info"]).isEmpty ? code : string(root["info"])) }
                guard let data = root["data"] as? [String: Any],
                      let groups = data["contents"] as? [[String: Any]] else { throw ProviderError.empty }
                var seen = Set<String>()
                var lists: [TopList] = []
                for group in groups {
                    let groupName = clean(string(group["style"])).isEmpty ? "咪咕榜单" : clean(string(group["style"]))
                    for item in group["contents"] as? [[String: Any]] ?? [] {
                        let rankID = string(item["rankId"]).trimmingCharacters(in: .whitespaces)
                        let name = clean(string(item["rankName"]))
                        guard !rankID.isEmpty, !name.isEmpty, seen.insert(rankID).inserted else { continue }
                        lists.append(TopList(id: rankID, name: name, source: "migu",
                                             cover: string(item["imageUrl"]),
                                             updateFrequency: groupName))
                    }
                }
                if !lists.isEmpty { return lists }
                errors.append("empty rank index")
            } catch { errors.append(error.localizedDescription) }
        }
        throw ProviderError.api("咪咕排行榜加载失败：\(errors.joined(separator: "；"))")
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        try await fetchTopListSongs(cookie: cookie, rankID: id, limit: 0)
    }

    func hotSongs(cookie: String, limit: Int) async throws -> [Song] {
        try await fetchTopListSongs(cookie: cookie, rankID: hotRankID, limit: min(50, max(1, limit)))
    }

    private func fetchTopListSongs(cookie: String, rankID: String, limit: Int) async throws -> [Song] {
        let trimmed = rankID.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber }) else {
            throw ProviderError.api("无效的咪咕榜单 ID")
        }
        var songs: [Song] = []
        var seen = Set<String>()
        var page = 1
        while page <= 10 {
            let url = "https://app.c.nf.migu.cn/bmw/rank/rank-info/v1.0?" +
                query([("pageNo", String(page)), ("rankId", trimmed)])
            let result = try await http.get(url, headers: [
                "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
                "channel": channel, "version": "7.41.13", "Accept": "application/json"
            ], cookie: cookie)
            guard let root = result.jsonObject else { throw ProviderError.empty }
            let code = string(root["code"])
            if !code.isEmpty && code != "000000" {
                throw ProviderError.api("咪咕榜单接口错误：\(string(root["info"]))")
            }
            guard let data = root["data"] as? [String: Any],
                  let rows = data["contents"] as? [[String: Any]], !rows.isEmpty else { break }
            for row in rows {
                let raw = string(row["songData"])
                guard !raw.isEmpty,
                      let data = raw.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let song = parseChartSong(object) else { continue }
                let key = song.extra["content_id"].flatMap { $0.isEmpty ? nil : $0 } ?? song.id
                guard seen.insert(key).inserted else { continue }
                var extra = song.extra
                extra["rank"] = String(songs.count + 1)
                extra["toplist_id"] = trimmed
                let score = string(row["score"])
                if !score.isEmpty { extra["rank_score"] = score }
                songs.append(Song(id: song.id, source: song.source, nativeID: song.nativeID,
                                  name: song.name, artist: song.artist, album: song.album,
                                  cover: song.cover, durationMS: song.durationMS,
                                  bitrate: song.bitrate, albumID: song.albumID,
                                  link: song.link, extra: extra, isVIP: song.isVIP))
                if limit > 0 && songs.count >= limit { return songs }
            }
            let hasNext = (data["hasNextPage"] as? Bool) ?? false
            if !hasNext { break }
            page += 1
        }
        guard !songs.isEmpty else { throw ProviderError.empty }
        return songs
    }

    // MARK: - 听歌模式

    func listeningModes(cookie: String) async throws -> [ListeningMode] {
        let url = "https://app.c.nf.migu.cn/bmw/page/view/listen-freely/v1.0"
        let result = try await http.get(url, headers: [
            "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
            "channel": channel, "version": "7.41.13", "Accept": "application/json"
        ], cookie: cookie)
        guard let root = result.jsonObject, string(root["code"]) == "000000",
              let blocks = root["data"] as? [[String: Any]] else {
            throw ProviderError.api("咪咕听歌模式暂时不可用")
        }
        var modes: [ListeningMode] = []
        for block in blocks {
            let group = string(block["title"]).isEmpty ? "听歌模式" : string(block["title"])
            let entries = block["content"] as? [[String: Any]] ?? []
            for entry in entries {
                let modelID = string(entry["modelId"]).trimmingCharacters(in: .whitespaces)
                let name = clean(string(entry["title"]))
                guard !modelID.isEmpty, !name.isEmpty else { continue }
                modes.append(ListeningMode(
                    id: "model:\(modelID)", name: name, source: "migu",
                    cover: string(entry["img"]), subtitle: clean(string(entry["subTitle"])),
                    group: group, extra: ["model_id": modelID]
                ))
            }
        }
        guard !modes.isEmpty else { throw ProviderError.empty }
        return modes
    }

    func listeningModeSongs(cookie: String, mode: ListeningMode) async throws -> [Song] {
        let modelID = (mode.extra["model_id"] ?? mode.id.replacingOccurrences(of: "model:", with: ""))
            .trimmingCharacters(in: .whitespaces)
        guard modelID.allSatisfy({ $0.isNumber }), !modelID.isEmpty else {
            throw ProviderError.api("无效的咪咕听歌模式")
        }
        let url = "https://app.c.nf.migu.cn/resource-dataloader/recommend/listen-freely/v2.0?modelId=\(modelID)"
        let result = try await http.get(url, headers: [
            "User-Agent": androidUA, "Referer": "https://music.migu.cn/",
            "channel": channel, "version": "7.41.13", "Accept": "application/json"
        ], cookie: cookie)
        guard let root = result.jsonObject, string(root["code"]) == "000000", let data = root["data"] else {
            throw ProviderError.api("咪咕听歌模式出歌失败")
        }
        let songs = findListenSongs(data).compactMap(parseListenSong)
        guard !songs.isEmpty else {
            throw ProviderError.api(cookie.isEmpty ? "「\(mode.name)」需要登录咪咕后播放" : "「\(mode.name)」暂时没有歌曲")
        }
        return songs
    }

    private func findListenSongs(_ value: Any) -> [[String: Any]] {
        if let list = value as? [[String: Any]] {
            let looksLikeSongs = !list.isEmpty && list.allSatisfy {
                $0["contentId"] != nil || $0["songName"] != nil || $0["songId"] != nil || $0["name"] != nil
            }
            if looksLikeSongs { return list }
        }
        if let dict = value as? [String: Any] {
            for key in ["songList", "songs", "resourceList", "list", "songlist", "items"] {
                if let list = dict[key] as? [[String: Any]], !list.isEmpty { return list }
            }
            for child in dict.values {
                let found = findListenSongs(child)
                if !found.isEmpty { return found }
            }
        }
        if let list = value as? [Any] {
            for child in list {
                let found = findListenSongs(child)
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    private func parseListenSong(_ item: [String: Any]) -> Song? {
        let contentID = firstNonEmpty(string(item["contentId"]), string(item["copyrightId"]), string(item["id"]))
        let name = clean(firstNonEmpty(string(item["name"]), string(item["songName"])))
        guard !contentID.isEmpty, !name.isEmpty else { return nil }
        let singers = item["singers"] as? [[String: Any]] ?? []
        let joinedArtist = singers.compactMap { clean(string($0["name"])) }.filter { !$0.isEmpty }.joined(separator: " / ")
        let artist = joinedArtist.isEmpty ? clean(string(item["singerName"])) : joinedArtist
        let albums = item["albums"] as? [[String: Any]] ?? []
        let album = clean(albums.first.map { string($0["name"]) } ?? string(item["albumName"]))
        let albumID = firstNonEmpty(albums.first.map { string($0["id"]) } ?? "", string(item["albumId"]))
        let cover = firstNonEmpty(string(item["img"]), string(item["imgUrl"]), bestImage(item["imgItems"]))
        let rawDuration = int(item["duration"])
        let durationMS = rawDuration > 10_000 ? rawDuration : rawDuration * 1000
        let copyrightID = string(item["copyrightId"])
        return Song(
            id: "migu:\(contentID)", source: "migu", nativeID: contentID,
            name: name, artist: artist, album: album, cover: cover,
            durationMS: durationMS, albumID: albumID,
            link: "https://music.migu.cn/v3/music/song/\(firstNonEmpty(string(item["songId"]), contentID))",
            extra: [
                "content_id": contentID, "copyright_id": copyrightID,
                "resource_type": string(item["resourceType"]).isEmpty ? "2" : string(item["resourceType"]),
                "song_id": firstNonEmpty(string(item["songId"]), contentID),
                "album_id": albumID
            ]
        )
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

    private func firstNonEmpty(_ values: String...) -> String {
        values.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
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

    private static let categoryKeywords: [(String, String)] = [
        ("华语", "语种"), ("欧美", "语种"), ("日语", "语种"), ("韩语", "语种"), ("粤语", "语种"),
        ("流行", "风格"), ("摇滚", "风格"), ("民谣", "风格"), ("电子", "风格"), ("说唱", "风格"),
        ("古风", "风格"), ("轻音乐", "风格"), ("影视", "场景"), ("ACG", "场景"),
        ("治愈", "场景"), ("运动", "场景"), ("学习", "场景"), ("睡前", "场景")
    ]
}
