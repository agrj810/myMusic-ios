import Foundation

/// 5sing（酷狗旗下原创音乐）iOS 移植。
/// 接口与上游 `FivesingProvider.kt` 对齐：搜索、歌曲/歌单链接解析、sq/hq/lq 三档取流、歌词、歌单歌曲。
final class FivesingProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "fivesing", name: "5sing",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, playlistSongs: true, parsePlaylist: true,
        loginRequired: false
    )

    private let http = ProviderHTTP.shared
    private let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
    private let searchAPI = "http://search.5sing.kugou.com/home/json"
    private let newgetAPI = "http://mobileapi.5sing.kugou.com/song/newget"
    private let songURLAPI = "http://mobileapi.5sing.kugou.com/song/getSongUrl"
    private let songListAPI = "http://mobileapi.5sing.kugou.com/song/getsonglist"

    // MARK: - 搜索

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let url = searchAPI + "?" + ProviderHTTP.query([
            ("keyword", keyword), ("sort", "1"), ("page", "\(page)"),
            ("filter", "0"), ("type", "0")
        ])
        let result = try await http.get(url, headers: headers(), cookie: "")
        guard let root = result.jsonObject, let list = root["list"] as? [[String: Any]] else {
            throw ProviderError.api("5sing 搜索返回格式异常")
        }
        let songs = list.map { item -> Song in
            let songID = "\(item["songId"] ?? "")"
            let kind = string(item["typeEname"])
            let size = int64(item["songSize"])
            let duration = size > 0 ? Int(size * 8 / 320_000) : 0
            return Song(
                id: "\(songID)|\(kind)", source: "fivesing", nativeID: songID,
                name: clean(string(item["songName"])), artist: clean(string(item["singer"])),
                durationMS: duration * 1000,
                link: "http://5sing.kugou.com/\(kind)/\(songID).html",
                extra: ["songid": songID, "songtype": kind]
            )
        }
        return SongSearchPage(songs: songs, page: page, hasMore: songs.count >= limit)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let match = Self.songLink.firstGroup(in: link),
              !match.0.isEmpty, !match.1.isEmpty else {
            throw ProviderError.api("不是有效的 5sing 歌曲链接")
        }
        let kind = match.0
        let songID = match.1
        let result = try await http.get(newgetAPI + "?" + ProviderHTTP.query([
            ("songid", songID), ("songtype", kind)
        ]), headers: headers(), cookie: "")
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any] else {
            throw ProviderError.api("5sing 歌曲不存在或已下架")
        }
        let user = data["user"] as? [String: Any]
        return Song(
            id: "\(songID)|\(kind)", source: "fivesing", nativeID: songID,
            name: string(data["SN"]).ifBlank("5sing_\(kind)_\(songID)"),
            artist: string(user?["NN"]), cover: string(user?["I"]),
            link: "http://5sing.kugou.com/\(kind)/\(songID).html",
            extra: ["songid": songID, "songtype": kind]
        )
    }

    // MARK: - 取流

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let parts = songParts(song)
        let result = try await http.get(songURLAPI + "?" + ProviderHTTP.query([
            ("songid", parts.0), ("songtype", parts.1)
        ]), headers: headers(), cookie: "")
        guard let root = result.jsonObject, int(root["code"]) == 1000,
              let data = root["data"] as? [String: Any] else {
            throw ProviderError.api("5sing 没有返回播放地址")
        }
        let sq = firstNonEmpty(string(data["squrl"]), string(data["squrl_backup"]))
        let hq = firstNonEmpty(string(data["hqurl"]), string(data["hqurl_backup"]))
        let lq = firstNonEmpty(string(data["lqurl"]), string(data["lqurl_backup"]))
        let selected: (String, Int, AudioQuality)
        switch quality {
        case .auto, .hires, .spatial, .lossless:
            if !sq.isEmpty { selected = (sq, 320, .high) }
            else if !hq.isEmpty { selected = (hq, 192, .standard) }
            else { selected = (lq, 128, .standard) }
        case .high:
            selected = (sq, 320, .high)
        case .standard, .preview:
            selected = (lq, 128, .standard)
        }
        guard !selected.0.isEmpty else { throw ProviderError.api("5sing 该歌曲没有可用音质") }
        return PlayableStream(url: selected.0, ext: "mp3", bitrate: selected.1, quality: selected.2)
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        let result = try await http.get(songURLAPI + "?" + ProviderHTTP.query([
            ("songid", "3529943"), ("songtype", "yc")
        ]), headers: headers(), cookie: "")
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any] else { return [] }
        var options: [AudioQualityOption] = []
        if !firstNonEmpty(string(data["squrl"]), string(data["squrl_backup"])).isEmpty {
            options.append(AudioQualityOption(quality: .high, label: "高品质", detail: "320 kbps"))
        }
        if !firstNonEmpty(string(data["hqurl"]), string(data["hqurl_backup"])).isEmpty {
            options.append(AudioQualityOption(quality: .standard, label: "较高品质", detail: "192 kbps"))
        }
        if !firstNonEmpty(string(data["lqurl"]), string(data["lqurl_backup"])).isEmpty,
           options.isEmpty {
            options.append(AudioQualityOption(quality: .standard, label: "标准音质", detail: "128 kbps"))
        }
        return options
    }

    // MARK: - 歌词

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let parts = songParts(song)
        let result = try await http.get(newgetAPI + "?" + ProviderHTTP.query([
            ("songid", parts.0), ("songtype", parts.1)
        ]), headers: headers(), cookie: "")
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any] else {
            throw ProviderError.empty
        }
        let words = string(data["dynamicWords"])
        guard !words.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: words, translation: nil)
    }

    // MARK: - 歌单

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let url = searchAPI + "?" + ProviderHTTP.query([
            ("keyword", keyword), ("sort", "1"), ("page", "\(page)"),
            ("filter", "0"), ("type", "1")
        ])
        let result = try await http.get(url, headers: headers(), cookie: "")
        guard let root = result.jsonObject, let list = root["list"] as? [[String: Any]] else {
            return []
        }
        return list.map { item in
            let id = string(item["songListId"])
            let userID = string(item["userId"])
            return PlaylistItem(
                id: "fivesing:\(id)", source: "fivesing", name: clean(string(item["title"])),
                cover: string(item["pictureUrl"]), trackCount: int(item["songCnt"]),
                playCount: int(item["playCount"]), creator: string(item["userName"]).ifBlank("ID: \(userID)"),
                intro: clean(string(item["content"])).ifBlank(""),
                link: "http://5sing.kugou.com/\(userID)/dj/\(id).html"
            )
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let rawID = id.hasPrefix("fivesing:") ? String(id.dropFirst("fivesing:".count)) : id
        let result = try await http.get(songListAPI + "?" + ProviderHTTP.query([
            ("id", rawID), ("songfields", "ID,user")
        ]), headers: headers(), cookie: "")
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any],
              let user = data["user"] as? [String: Any] else {
            throw ProviderError.api("5sing 歌单不存在")
        }
        let userID = string(user["ID"])
        let link = "http://5sing.kugou.com/\(userID)/dj/\(rawID).html"
        let page = try await http.get(link, headers: headers(), cookie: "")
        return parseSongsFromHTML(page.text)
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        guard let match = Self.playlistLink.firstGroup(in: link) else {
            throw ProviderError.api("不是有效的 5sing 歌单链接")
        }
        let rawID = match.1
        let songs = try await playlistSongs(cookie: cookie, id: rawID)
        let infoResult = try await http.get(songListAPI + "?" + ProviderHTTP.query([
            ("id", rawID), ("songfields", "ID,user")
        ]), headers: headers(), cookie: "")
        guard let root = infoResult.jsonObject, let data = root["data"] as? [String: Any],
              let user = data["user"] as? [String: Any] else {
            throw ProviderError.api("5sing 歌单不存在")
        }
        let userID = string(user["ID"])
        let playlist = PlaylistItem(
            id: "fivesing:\(rawID)", source: "fivesing", name: string(data["T"]),
            cover: string(data["P"]), trackCount: int(data["E"]), playCount: int(data["H"]),
            creator: string(user["NN"]), intro: string(data["C"]),
            link: "http://5sing.kugou.com/\(userID)/dj/\(rawID).html"
        )
        return CollectionResult(kind: .playlist, playlist: playlist, songs: songs)
    }

    // MARK: - 工具

    private func headers() -> [String: String] {
        ["Referer": "http://5sing.kugou.com/", "User-Agent": userAgent]
    }

    private func songParts(_ song: Song) -> (String, String) {
        if let id = song.extra["songid"], let type = song.extra["songtype"],
           !id.isEmpty, !type.isEmpty { return (id, type) }
        let parts = song.nativeID.split(separator: "|", maxSplits: 1).map(String.init)
        if parts.count == 2 { return (parts[0], parts[1]) }
        let fallback = song.id.split(separator: "|", maxSplits: 1).map(String.init)
        if fallback.count == 2 { return (fallback[0], fallback[1]) }
        return (song.nativeID, "yc")
    }

    private func parseSongsFromHTML(_ html: String) -> [Song] {
        var songs: [Song] = []
        var seen = Set<String>()
        let blocks = Self.htmlBlock.allMatches(in: html)
        for block in blocks {
            guard let match = Self.songInHTML.firstGroup(in: block),
                  !match.0.isEmpty, !match.1.isEmpty else { continue }
            let kind = match.0
            let songID = match.1
            let key = "\(kind)|\(songID)"
            guard seen.insert(key).inserted else { continue }
            let artist = Self.artistInHTML.firstGroup(in: block)?.1 ?? "Unknown"
            songs.append(Song(
                id: "\(songID)|\(kind)", source: "fivesing", nativeID: songID,
                name: clean(match.2 ?? ""), artist: clean(artist),
                link: "http://5sing.kugou.com/\(kind)/\(songID).html",
                extra: ["songid": songID, "songtype": kind]
            ))
        }
        return songs
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func int(_ value: Any?) -> Int { Int(string(value)) ?? 0 }
    private func int64(_ value: Any?) -> Int64 { Int64(string(value)) ?? 0 }
    private func firstNonEmpty(_ values: String...) -> String { values.first { !$0.isEmpty } ?? "" }

    private func clean(_ value: String) -> String {
        var text = value
            .replacingOccurrences(of: "<em class=\"keyword\">", with: "")
            .replacingOccurrences(of: "</em>", with: "")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: #"&#(\d+);"#, with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let songLink = try! NSRegularExpression(pattern: #"5sing\.kugou\.com/(\w+)/(\d+)\.html"#)
    private static let playlistLink = try! NSRegularExpression(pattern: #"5sing\.kugou\.com/(?:(\d+)/)?dj/([a-zA-Z0-9]+)\.html"#)
    private static let songInHTML = try! NSRegularExpression(pattern: #"href="http://5sing\.kugou\.com/(yc|fc|bz)/(\d+)\.html"[^>]*>([^<]+)</a>"#)
    private static let artistInHTML = try! NSRegularExpression(pattern: #"class="s_soner[^"]*".*?>([^<]+)</a>"#)
    private static let htmlBlock = try! NSRegularExpression(pattern: #"<li class="p_rel">([\s\S]*?)</li>"#)
}

private extension NSRegularExpression {
    func firstGroup(in string: String) -> (String, String, String?)? {
        let range = NSRange(string.startIndex..., in: string)
        guard let match = firstMatch(in: string, options: [], range: range) else { return nil }
        func group(_ index: Int) -> String? {
            guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: string) else { return nil }
            return String(string[range])
        }
        return (group(1) ?? "", group(2) ?? "", group(3))
    }

    func allMatches(in string: String) -> [String] {
        let range = NSRange(string.startIndex..., in: string)
        return matches(in: string, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: string) else { return nil }
            return String(string[range])
        }
    }
}

private extension String {
    func ifBlank(_ fallback: String) -> String {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : self
    }
}
