import Foundation

/// 酷我音乐：搜索、歌单/专辑/歌手搜索、专辑曲目、取流、歌词。
/// 取流走 `mobi.kuwo.cn/mobi.s` 的 `convert_url_with_sign`；该接口对同一 rid
/// 会按请求 IP 返回不同内容，必须带随机 `X-Forwarded-For`，否则可能拿到别的歌。
final class KuwoProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "kuwo", name: "酷我音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, recommendedPlaylists: true, playlistSongs: true, parsePlaylist: true,
        searchAlbum: true, searchArtist: true, albumSongs: true, parseAlbum: true,
        playlistCategories: true, topLists: true, topListSongs: true, hotSongs: true,
        loginRequired: false, note: "公开接口；登录态可从 Cookie 读取 uid/token"
    )

    private let http = ProviderHTTP.shared
    private let userAgent = "okhttp/3.10.0.1"
    private let searchAPI = "http://www.kuwo.cn/search/searchMusicBykeyWord"
    private let legacyAPI = "http://search.kuwo.cn/r.s"
    private let mobiAPI = "http://mobi.kuwo.cn/mobi.s"
    private let songInfoAPI = "http://m.kuwo.cn/newh5/singles/songinfoandlrc"

    // MARK: - 搜索

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let safePage = max(1, page)
        let safeLimit = min(50, max(1, limit))
        let url = searchAPI + "?" + query([
            ("vipver", "1"), ("client", "kt"), ("ft", "music"), ("cluster", "0"),
            ("strategy", "2012"), ("encoding", "utf8"), ("rformat", "json"), ("mobi", "1"),
            ("issubtitle", "1"), ("show_copyright_off", "1"),
            ("pn", String(safePage - 1)), ("rn", String(safeLimit)), ("all", keyword)
        ])
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject, let list = root["abslist"] as? [[String: Any]] else {
            return SongSearchPage(songs: [], page: safePage, hasMore: false)
        }
        let songs = list.compactMap(parseSearchSong)
        return SongSearchPage(songs: songs, page: safePage, hasMore: songs.count >= safeLimit)
    }

    private func parseSearchSong(_ item: [String: Any]) -> Song? {
        if int(item["bitSwitch"]) == 0 { return nil }
        let rawID = string(item["DC_TARGETID"]).isEmpty ? string(item["MUSICRID"]) : string(item["DC_TARGETID"])
        let rid = rawID.replacingOccurrences(of: "MUSIC_", with: "")
        guard !rid.isEmpty else { return nil }
        let duration = int(item["DURATION"])
        let minfo = string(item["MINFO"])
        return Song(
            id: "kuwo:\(rid)", source: "kuwo", nativeID: rid,
            name: string(item["NAME"]), artist: string(item["ARTIST"]),
            album: string(item["ALBUM"]), cover: normalizeImage(string(item["hts_pic"]).isEmpty ? string(item["web_albumpic_short"]) : string(item["hts_pic"])),
            durationMS: duration * 1000,
            bitrate: bitrateFromMinfo(minfo), size: sizeFromMinfo(minfo),
            albumID: string(item["ALBUMID"]),
            link: "https://www.kuwo.cn/play_detail/\(rid)",
            extra: ["rid": rid]
        )
    }

    // MARK: - 取流

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let rid = song.extra["rid"] ?? song.nativeID
        guard !rid.isEmpty else { throw ProviderError.badURL }
        let candidates: [String]
        switch quality {
        case .lossless, .hires, .spatial: candidates = ["flac"]
        case .high: candidates = ["320kmp3", "128kmp3"]
        case .standard, .preview: candidates = ["128kmp3"]
        case .auto: candidates = ["320kmp3", "128kmp3"]
        }
        var lastError: Error = ProviderError.unavailable
        for br in candidates {
            do {
                let info = try await fetchAudio(rid: rid, br: br, cookie: cookie)
                if let info, !info.url.isEmpty {
                    if quality == .lossless || quality == .hires || quality == .spatial {
                        // flac 档返回的是加密 ekey 时没有可播 URL，直接判失败。
                        if info.ext.lowercased() == "mflac" || info.url.isEmpty { continue }
                    }
                    return info
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func fetchAudio(rid: String, br: String, cookie: String) async throws -> PlayableStream? {
        let randomUser = "C_APK_guanwang_\(Int(Date().timeIntervalSince1970 * 1_000_000) + Int.random(in: 0..<1_000_000))"
        let url = mobiAPI + "?" + query([
            ("f", "web"), ("source", "kwplayercar_ar_6.0.0.9_B_jiakong_vh.apk"),
            ("from", "PC"), ("type", "convert_url_with_sign"), ("br", br),
            ("rid", rid), ("user", randomUser)
        ])
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any] else { return nil }
        let playURL = string(data["url"])
        guard !playURL.isEmpty else { return nil }
        let bitrate = int(data["bitrate"])
        let ext = string(data["format"]).isEmpty ? urlExtension(playURL) : string(data["format"])
        let normalizedBitrate = bitrate > 1000 ? bitrate / 1000 : bitrate
        let quality: AudioQuality = ext.lowercased() == "flac" || normalizedBitrate >= 900
            ? .lossless : (normalizedBitrate >= 256 ? .high : .standard)
        return PlayableStream(url: playURL, ext: ext, bitrate: normalizedBitrate,
                              quality: quality, extra: ["rid": rid])
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [
            AudioQualityOption(quality: .auto, label: "自动", detail: "优先 320k，失败回 128k"),
            AudioQualityOption(quality: .standard, label: "标准", detail: "128k mp3"),
            AudioQualityOption(quality: .high, label: "高音质", detail: "320k mp3"),
        ]
    }

    // MARK: - 歌词

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let rid = song.extra["rid"] ?? song.nativeID
        let url = songInfoAPI + "?" + query([("musicId", rid), ("httpsStatus", "1")])
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["data"] as? [String: Any],
              let list = data["lrclist"] as? [[String: Any]] else {
            throw ProviderError.empty
        }
        var lines: [String] = []
        for item in list {
            let text = string(item["lineLyric"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let seconds = double(item["time"])
            let minutes = Int(seconds) / 60
            let remainder = seconds - Double(minutes * 60)
            lines.append(String(format: "[%02d:%05.2f]%@", minutes, remainder, text))
        }
        guard !lines.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: lines.joined(separator: "\n"), translation: nil)
    }

    // MARK: - 歌单 / 专辑 / 歌手

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let url = searchAPI + "?" + searchQuery(ft: "playlist", keyword: keyword, page: page, limit: limit)
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject, let list = root["abslist"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["playlistid"]).isEmpty ? string(item["DC_TARGETID"]) : string(item["playlistid"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "kuwo:\(id)", source: "kuwo", name: string(item["name"]),
                cover: normalizeImage(string(item["hts_pic"]).isEmpty ? string(item["pic"]) : string(item["hts_pic"])),
                trackCount: int(item["songnum"]), playCount: int(item["playcnt"]),
                creator: string(item["nickname"]), intro: string(item["intro"]),
                link: "https://www.kuwo.cn/playlist_detail/\(id)",
                extra: ["playlist_id": id]
            )
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let pid = normalizePlaylistID(id)
        // 旧 `search.kuwo.cn/r.s` 对部分歌单会返回空列表（歌单广场/新版歌单尤其明显），
        // 先走网页在用的 `api/www/playlist/playListInfo`，失败再退旧接口。
        if !pid.isEmpty, let modern = try? await modernPlaylistSongs(cookie: cookie, pid: pid), !modern.isEmpty {
            return modern
        }
        let url = legacyAPI + "?" + query([
            ("pn", "0"), ("rn", "500"), ("stype", "playlistinfo"), ("pid", pid), ("encoding", "utf8")
        ])
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        let root = try legacyObject(result.text)
        guard let list = root["musiclist"] as? [[String: Any]] else {
            throw ProviderError.api("酷我没有拿到这个歌单的曲目，可能歌单已删除或接口风控")
        }
        return list.compactMap { item in
            let rid = string(item["id"]).isEmpty ? string(item["musicrid"]) : string(item["id"])
            guard !rid.isEmpty else { return nil }
            return Song(id: "kuwo:\(rid)", source: "kuwo", nativeID: rid,
                        name: string(item["name"]), artist: string(item["artist"]),
                        album: string(item["album"]), cover: normalizeImage(string(item["pic120"])),
                        durationMS: int(item["duration"]) * 1000,
                        albumID: string(item["albumid"]), link: "https://www.kuwo.cn/play_detail/\(rid)",
                        extra: ["rid": rid])
        }
    }

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        try await categoryPlaylists(cookie: cookie, id: "", page: 1, limit: 30)
    }

    /// 歌单 ID 在库里可能带 `kuwo:`、`kuwo:pl:`、`pid=` 前缀，接口只认纯数字。
    private func normalizePlaylistID(_ raw: String) -> String {
        var value = raw
        for prefix in ["kuwo:pl:", "kuwo:pid:", "kuwo:", "pid="] where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
        }
        return value.split(separator: ":").last.map(String.init) ?? value
    }

    /// 网页版歌单接口：`api/www/playlist/playListInfo`，需要 cookie 里的 `kw_token` 作为 csrf。
    private func modernPlaylistSongs(cookie: String, pid: String) async throws -> [Song] {
        let token = cookie.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("kw_token=") }
            .map { String($0.dropFirst("kw_token=".count)) } ?? ""
        var headers = kuwoHeaders()
        headers["Referer"] = "https://www.kuwo.cn/playlist_detail/\(pid)"
        if !token.isEmpty { headers["csrf"] = token }
        let url = "https://www.kuwo.cn/api/www/playlist/playListInfo?" + query([
            ("pid", pid), ("pn", "1"), ("rn", "500"), ("httpsStatus", "1")
        ])
        let result = try await http.get(url, headers: headers, cookie: cookie)
        guard let root = result.jsonObject,
              let data = root["data"] as? [String: Any],
              let list = data["musicList"] as? [[String: Any]] else {
            throw ProviderError.empty
        }
        return list.compactMap { item in
            let rid = string(item["rid"]).isEmpty ? string(item["musicrid"]) : string(item["rid"])
            guard !rid.isEmpty else { return nil }
            return Song(id: "kuwo:\(rid)", source: "kuwo", nativeID: rid,
                        name: clean(string(item["name"])), artist: clean(string(item["artist"])),
                        album: clean(string(item["album"])), cover: normalizeImage(string(item["pic"])),
                        durationMS: int(item["duration"]) * 1000,
                        albumID: string(item["albumid"]),
                        link: "https://www.kuwo.cn/play_detail/\(rid)",
                        extra: ["rid": rid])
        }
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        let url = "http://wapi.kuwo.cn/api/pc/classify/playlist/getTagList?" + query([
            ("cmd", "rcm_keyword_playlist"), ("user", "0"), ("prod", "kwplayer_pc_9.1.1.2"),
            ("vipver", "9.1.1.2"), ("source", "kwplayer_pc_9.1.1.2"), ("appUid", "38668888")
        ])
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject, int(root["code"]) == 200,
              let groups = root["data"] as? [[String: Any]] else {
            throw ProviderError.api("酷我歌单分类接口异常")
        }
        var values: [PlaylistCategory] = []
        for group in groups {
            let groupName = clean(string(group["name"]))
            for item in group["data"] as? [[String: Any]] ?? [] {
                let id = string(item["id"]).trimmingCharacters(in: .whitespaces)
                let name = clean(string(item["name"]))
                let digest = string(item["digest"]).trimmingCharacters(in: .whitespaces)
                guard !id.isEmpty, !name.isEmpty, digest.isEmpty || digest == "10000" else { continue }
                values.append(PlaylistCategory(name: name, source: "kuwo", group: id))
            }
        }
        if values.isEmpty { throw ProviderError.empty }
        return values
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let categoryID = id.trimmingCharacters(in: .whitespaces)
        var params: [(String, String)] = [
            ("prod", "kwplayer_pc_9.1.1.2"), ("vipver", "9.1.1.2"),
            ("source", "kwplayer_pc_9.1.1.2"), ("appUid", "38668888"),
            ("pn", String(max(1, page))), ("rn", String(min(50, max(1, limit))))
        ]
        let endpoint: String
        if categoryID.isEmpty {
            endpoint = "getRcmPlayList"
            params.append(("order", "hot"))
        } else {
            endpoint = "getTagPlayList"
            params.append(("id", categoryID))
        }
        let url = "http://wapi.kuwo.cn/api/pc/classify/playlist/\(endpoint)?" + query(params)
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject, int(root["code"]) == 200,
              let data = root["data"] as? [String: Any],
              let rows = data["data"] as? [[String: Any]] else {
            throw ProviderError.api("酷我分类歌单接口异常")
        }
        return rows.compactMap { item in
            let id = string(item["id"]).isEmpty ? string(item["DC_TARGETID"]) : string(item["id"])
            let name = clean(string(item["name"]))
            guard !id.isEmpty, !name.isEmpty else { return nil }
            let count = [int(item["songnum"]), int(item["total"]), int(item["count"]), int(item["musicnum"])].max() ?? 0
            return PlaylistItem(id: "kuwo:\(id)", source: "kuwo", name: name,
                                cover: normalizeImage(string(item["img"])),
                                trackCount: count, playCount: int(item["listencnt"]),
                                creator: clean(string(item["uname"])),
                                intro: clean(string(item["desc"]).isEmpty ? string(item["info"]) : string(item["desc"])),
                                link: "https://www.kuwo.cn/playlist_detail/\(id)")
        }
    }

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        let url = searchAPI + "?" + searchQuery(ft: "album", keyword: keyword, page: page, limit: limit)
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject, let list = root["albumlist"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["albumid"]).isEmpty ? string(item["DC_TARGETID"]) : string(item["albumid"])
            guard !id.isEmpty else { return nil }
            return AlbumSummary(
                id: "kuwo:\(id)", name: clean(string(item["name"])), source: "kuwo",
                cover: normalizeImage(string(item["hts_img"]).isEmpty ? string(item["img"]) : string(item["hts_img"])),
                artist: clean(string(item["artist"])), artistID: string(item["artistid"]),
                releaseDate: string(item["pub"]), company: clean(string(item["company"])),
                intro: clean(string(item["info"])), trackCount: int(item["musiccnt"])
            )
        }
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let url = searchAPI + "?" + searchQuery(ft: "artist", keyword: keyword, page: page, limit: limit)
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        guard let root = result.jsonObject, let list = root["abslist"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["ARTISTID"]).isEmpty ? string(item["DC_TARGETID"]) : string(item["ARTISTID"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "kuwo:\(id)", source: "kuwo", name: clean(string(item["ARTIST"])),
                cover: normalizeImage(string(item["hts_PICPATH"]).isEmpty ? string(item["PICPATH"]) : string(item["hts_PICPATH"])),
                trackCount: int(item["SONGNUM"]), creator: clean(string(item["COUNTRY"])),
                intro: clean(string(item["desc"])),
                link: "https://www.kuwo.cn/singer_detail/\(id)",
                extra: ["artist_id": id]
            )
        }
    }

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        let url = legacyAPI + "?" + query([
            ("pn", "0"), ("rn", "200"), ("stype", "albuminfo"), ("albumid", id),
            ("sortby", "0"), ("alflac", "1"), ("show_copyright_off", "1"), ("pcmp4", "1"), ("encoding", "utf8")
        ])
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        let root = try legacyObject(result.text)
        guard let list = root["musiclist"] as? [[String: Any]] else { throw ProviderError.empty }
        return list.compactMap { item in
            let rid = string(item["id"]).isEmpty ? string(item["musicrid"]) : string(item["id"])
            guard !rid.isEmpty else { return nil }
            return Song(id: "kuwo:\(rid)", source: "kuwo", nativeID: rid,
                        name: clean(string(item["name"])), artist: clean(string(item["artist"])),
                        album: clean(string(item["album"])), cover: normalizeImage(string(item["pic120"])),
                        durationMS: int(item["duration"]) * 1000,
                        albumID: id, link: "https://www.kuwo.cn/play_detail/\(rid)",
                        extra: ["rid": rid, "album_id": id])
        }
    }

    func albumDetail(cookie: String, id: String) async throws -> AlbumDetail {
        let url = legacyAPI + "?" + query([
            ("pn", "0"), ("rn", "1"), ("stype", "albuminfo"), ("albumid", id),
            ("sortby", "0"), ("alflac", "1"), ("show_copyright_off", "1"), ("encoding", "utf8")
        ])
        let result = try await http.get(url, headers: kuwoHeaders(), cookie: cookie)
        let root = try legacyObject(result.text)
        let summary = AlbumSummary(
            id: "kuwo:\(id)", name: clean(string(root["name"])), source: "kuwo",
            cover: normalizeImage(string(root["hts_img"]).isEmpty ? string(root["img"]) : string(root["hts_img"])),
            artist: clean(string(root["artist"])), artistID: string(root["artistid"]),
            releaseDate: string(root["pub"]), company: clean(string(root["company"])),
            intro: clean(string(root["info"])), trackCount: int(root["songnum"])
        )
        return AlbumDetail(summary: summary, songs: try await albumSongs(cookie: cookie, id: id))
    }

    // MARK: - 链接解析

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let rid = firstMatch(link, #"play_detail/(\d+)"#) else { throw ProviderError.badURL }
        let result = try await http.get(songInfoAPI + "?" + query([("musicId", rid), ("httpsStatus", "1")]),
                                        headers: kuwoHeaders(), cookie: cookie)
        let data = result.jsonObject?["data"] as? [String: Any]
        return Song(id: "kuwo:\(rid)", source: "kuwo", nativeID: rid,
                    name: string(data?["songName"]), artist: string(data?["artist"]),
                    cover: normalizeImage(string(data?["pic"])),
                    link: "https://www.kuwo.cn/play_detail/\(rid)", extra: ["rid": rid])
    }

    func parseAlbum(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = firstMatch(link, #"album_detail/(\d+)"#) ?? firstMatch(link, #"album/(\d+)"#) else {
            throw ProviderError.badURL
        }
        let detail = try await albumDetail(cookie: cookie, id: id)
        return CollectionResult(kind: .album, album: detail.summary, songs: detail.songs)
    }

    // MARK: - 工具

    private func searchQuery(ft: String, keyword: String, page: Int, limit: Int) -> String {
        query([
            ("vipver", "1"), ("client", "kt"), ("ft", ft), ("cluster", "0"),
            ("strategy", "2012"), ("encoding", "utf8"), ("rformat", "json"), ("mobi", "1"),
            ("issubtitle", "1"), ("show_copyright_off", "1"),
            ("pn", String(max(0, page - 1))), ("rn", String(min(50, max(1, limit)))), ("all", keyword)
        ])
    }

    private func kuwoHeaders() -> [String: String] {
        [
            "User-Agent": userAgent,
            "Referer": "http://www.kuwo.cn/",
            "X-Forwarded-For": randomIP(),
            "X-Real-IP": randomIP(),
            "Accept": "application/json, text/plain, */*"
        ]
    }

    private func randomIP() -> String {
        let first = [10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140].randomElement() ?? 100
        return "\(first).\(Int.random(in: 1...254)).\(Int.random(in: 1...254)).\(Int.random(in: 1...254))"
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

    private func double(_ value: Any?) -> Double {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? String { return Double(value.trimmingCharacters(in: .whitespaces)) ?? 0 }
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

    private func normalizeImage(_ raw: String) -> String {
        let value = clean(raw)
        guard !value.isEmpty else { return "" }
        if value.hasPrefix("http") { return value }
        if value.hasPrefix("//") { return "https:" + value }
        return "https://" + value
    }

    private func bitrateFromMinfo(_ minfo: String) -> Int {
        for part in minfo.split(separator: ";") {
            for field in part.split(separator: ",") where field.hasPrefix("bitrate:") {
                return Int(field.replacingOccurrences(of: "bitrate:", with: "")) ?? 0
            }
        }
        return 0
    }

    private func sizeFromMinfo(_ minfo: String) -> Int64 {
        for part in minfo.split(separator: ";") {
            for field in part.split(separator: ",") where field.hasPrefix("size:") {
                let raw = field.replacingOccurrences(of: "size:", with: "").lowercased()
                if raw.hasSuffix("mb"), let value = Double(raw.dropLast(2)) {
                    return Int64(value * 1024 * 1024)
                }
            }
        }
        return 0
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

    /// 酷我旧接口返回单引号 JSON，字段里还可能有 `&nbsp;`。
    private func legacyObject(_ text: String) throws -> [String: Any] {
        var normalized = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\/", with: "/")
        guard let regex = try? NSRegularExpression(pattern: "'([^']*)'") else {
            throw ProviderError.api("酷我返回解析失败")
        }
        let range = NSRange(normalized.startIndex..., in: normalized)
        normalized = regex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "\"$1\"")
        guard let data = normalized.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else {
            throw ProviderError.api("酷我返回不是有效 JSON：\(normalized.prefix(120))")
        }
        return object
    }
}

// MARK: - 榜单 / 账号（上游 kuwo 的轻量补齐）

extension KuwoProvider {
    func accountInfo(cookie: String) async throws -> ProviderAccount {
        let jar = cookieParts(cookie)
        guard let uid = ["uid", "userid", "user_id"].compactMap({ jar[$0] }).first(where: { !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            throw ProviderError.notLoggedIn
        }
        let token = jar["token"] ?? jar["usertoken"] ?? jar["kw_token"] ?? ""
        let url = "https://bd-api.kuwo.cn/api/ucenter/users/pub/\(uid)?fromUid=\(uid)&uid=\(uid)&token=\(ProviderHTTP.encode(token))"
        let headers = ["channel": "appstore", "plat": "ip", "net": "wifi", "brand": "iPhone13,2",
                       "api-ver": "application/json", "svrver": "11", "ver": "3.5.2",
                       "devid": jar["devid"] ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
                       "qimei36": jar["qimei36"] ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()]
        let result = try await http.get(url, headers: headers, cookie: cookie)
        guard let root = result.jsonObject, int(root["code"]) == 200,
              let data = root["data"] as? [String: Any],
              let user = data["userInfo"] as? [String: Any],
              let nickname = user["nickname"] as? String, !nickname.isEmpty else {
            throw ProviderError.notLoggedIn
        }
        let vip = (data["payInfo"] as? [String: Any]).map { int($0["isVip"]) == 1 } ?? false
        return ProviderAccount(nickname: nickname, avatar: normalizeImage(string(user["headImg"])),
                               detail: vip ? "VIP会员" : "", isVIP: vip)
    }

    func topLists(cookie: String) async throws -> [TopList] {
        [
            TopList(id: "16", name: "热门单曲", source: "kuwo", cover: "", updateFrequency: "每日更新"),
            TopList(id: "17", name: "新歌榜", source: "kuwo", cover: "", updateFrequency: "每日更新"),
            TopList(id: "18", name: "飙升榜", source: "kuwo", cover: "", updateFrequency: "每日更新"),
            TopList(id: "19", name: "原创榜", source: "kuwo", cover: "", updateFrequency: "每周更新")
        ]
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        try await fetchTopListSongs(cookie: cookie, id: id, limit: 100)
    }

    func hotSongs(cookie: String, limit: Int) async throws -> [Song] {
        try await fetchTopListSongs(cookie: cookie, id: "16", limit: min(50, max(1, limit)))
    }

    private func fetchTopListSongs(cookie: String, id: String, limit: Int) async throws -> [Song] {
        guard !id.isEmpty, id.allSatisfy(\.isNumber) else { throw ProviderError.badURL }
        let pageSize = min(300, max(1, limit))
        let url = "http://kbangserver.kuwo.cn/ksong.s?" + query([
            ("from", "pc"), ("fmt", "json"), ("pn", "0"), ("rn", String(pageSize)),
            ("type", "bang"), ("data", "content"), ("id", id),
            ("show_copyright_off", "1"), ("pcmp4", "1")
        ])
        let result = try await http.get(url, headers: ["Referer": "http://www.kuwo.cn/rankList"],
                                        cookie: cookie)
        guard let root = result.jsonObject, let list = root["musiclist"] as? [[String: Any]] else {
            throw ProviderError.api("酷我榜单返回格式异常")
        }
        let songs = list.prefix(limit).compactMap { item -> Song? in
            let rid = string(item["id"]).replacingOccurrences(of: "MUSIC_", with: "")
            let name = clean(string(item["name"]))
            guard !rid.isEmpty, !name.isEmpty else { return nil }
            var duration = int(item["songDuration"])
            if duration <= 0 { duration = int(item["duration"]) }
            return Song(id: rid, source: "kuwo", nativeID: rid, name: name,
                        artist: clean(string(item["artist"])), album: clean(string(item["album"])),
                        cover: normalizeImage(string(item["pic"])), durationMS: duration,
                        link: "http://www.kuwo.cn/play_detail/\(rid)",
                        extra: ["rid": rid, "toplist_id": id])
        }
        guard !songs.isEmpty else { throw ProviderError.api("酷我榜单没有可播放歌曲") }
        return songs
    }

    private func cookieParts(_ cookie: String) -> [String: String] {
        var jar: [String: String] = [:]
        for part in cookie.split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1)
            guard pieces.count == 2 else { continue }
            jar[pieces[0].trimmingCharacters(in: .whitespaces)] = pieces[1].trimmingCharacters(in: .whitespaces)
        }
        return jar
    }
}
