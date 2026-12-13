import Foundation

private func string(_ value: Any?) -> String {
    if let value = value as? String { return value }
    if let value = value as? NSNumber { return value.stringValue }
    return ""
}

private func int(_ value: Any?) -> Int {
    if let value = value as? Int { return value }
    if let value = value as? NSNumber { return value.intValue }
    if let value = value as? String { return Int(value) ?? 0 }
    return 0
}


/// Bilibili 原生视频音轨：搜索、BV/AV 解析、DASH 音轨多 CDN、收藏夹读取与收藏写入。
final class BilibiliProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "bilibili", name: "Bilibili",
        search: true, download: true, parseSong: true,
        searchPlaylist: false, playlistSongs: true, userPlaylists: true,
        qrLogin: true, loginRequired: false,
        note: "原生 Bilibili 视频音轨；高清音轨登录后可用"
    )

    private let http = ProviderHTTP.shared
    private let api = "https://api.bilibili.com"
    private let cookieLock = NSLock()
    private var buvidCookie: String?
    private var searchBlockedUntil: Date?

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let safePage = max(1, page)
        cookieLock.lock()
        let blocked = searchBlockedUntil.map { $0 > Date() } ?? false
        cookieLock.unlock()
        if blocked { return SongSearchPage(songs: [], page: safePage, hasMore: false) }
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let url = api + "/x/web-interface/search/type?search_type=video&keyword=\(encoded)&page=\(safePage)"
        let cookieHeader = await cookieWithBuvid(cookie)
        let result: HTTPResult
        do {
            result = try await http.get(url, headers: headers(), cookie: cookieHeader)
        } catch let error as ProviderError {
            if case .http(let code, _) = error, code == 412 {
                cookieLock.lock(); searchBlockedUntil = Date().addingTimeInterval(120); cookieLock.unlock()
                AppLog.shared.warning("搜索", "Bilibili 风控（HTTP 412），120 秒内跳过该源")
            }
            throw error
        }
        guard let root = result.jsonObject, (root["code"] as? Int ?? -1) == 0,
              let data = root["data"] as? [String: Any],
              let list = data["result"] as? [[String: Any]] else {
            throw ProviderError.api("Bilibili 搜索失败")
        }
        let songs = list.compactMap(parseVideo)
        return SongSearchPage(songs: songs, page: safePage, hasMore: songs.count >= min(limit, 20))
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let bvid = song.extra["bvid"] ?? song.nativeID
        guard !bvid.isEmpty else { throw ProviderError.badURL }
        let view = api + "/x/web-interface/view?bvid=\(bvid)"
        let viewResult = try await http.get(view, headers: headers(), cookie: cookie)
        guard let viewRoot = viewResult.jsonObject, (viewRoot["code"] as? Int ?? -1) == 0,
              let data = viewRoot["data"] as? [String: Any],
              let cid = data["cid"] as? Int else {
            throw ProviderError.api("Bilibili 视频信息获取失败")
        }
        let playURL = api + "/x/player/playurl?bvid=\(bvid)&cid=\(cid)&fnval=4048&fourk=1&platform=html5&high_quality=1"
        let play = try await http.get(playURL, headers: headers(), cookie: cookie)
        guard let playRoot = play.jsonObject, (playRoot["code"] as? Int ?? -1) == 0,
              let playData = playRoot["data"] as? [String: Any] else {
            throw ProviderError.api("Bilibili 音轨接口失败")
        }
        if let dash = playData["dash"] as? [String: Any],
           let audios = dash["audio"] as? [[String: Any]], !audios.isEmpty {
            let sorted = audios.sorted { int($0["bandwidth"]) > int($1["bandwidth"]) }
            let chosen = sorted.first ?? audios[0]
            let base = string(chosen["base_url"])
            let fallback = string(chosen["baseUrl"])
            let url = base.isEmpty ? fallback : base
            guard !url.isEmpty else { throw ProviderError.unavailable }
            let bandwidth = int(chosen["bandwidth"]) / 1000
            let actual: AudioQuality = bandwidth >= 192 ? .high : .standard
            if quality != .auto && actual.rank < quality.rank {
                throw ProviderError.api("Bilibili 返回 \(bandwidth) kbps，达不到 \(quality.label)")
            }
            return PlayableStream(url: url, ext: "m4a", bitrate: bandwidth, quality: actual,
                                  extra: ["backup": string(chosen["backup_url"])])
        }
        if let durl = playData["durl"] as? [[String: Any]], let first = durl.first,
           let url = first["url"] as? String, !url.isEmpty {
            return PlayableStream(url: url, ext: "mp4", bitrate: 128, quality: .standard)
        }
        throw ProviderError.unavailable
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1, !cookie.isEmpty else { return [] }
        let nav = try await http.get(api + "/x/web-interface/nav", headers: headers(), cookie: cookie)
        guard let navRoot = nav.jsonObject, (navRoot["code"] as? Int ?? -1) == 0,
              let data = navRoot["data"] as? [String: Any],
              let mid = data["mid"] as? Int, mid > 0 else { return [] }
        let url = api + "/x/v3/fav/folder/created/list-all?up_mid=\(mid)"
        let result = try await http.get(url, headers: headers(), cookie: cookie)
        guard let root = result.jsonObject, (root["code"] as? Int ?? -1) == 0,
              let body = root["data"] as? [String: Any],
              let list = body["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["id"] as? Int, let title = item["title"] as? String else { return nil }
            return PlaylistItem(id: "bilibili:pl:\(id)", source: "bilibili", name: title,
                                cover: string(item["cover"]),
                                trackCount: int(item["media_count"]),
                                creator: "Bilibili 收藏夹",
                                extra: ["media_id": String(id)])
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let raw = id.replacingOccurrences(of: "bilibili:pl:", with: "")
        guard let mediaID = Int(raw) else { throw ProviderError.badURL }
        var songs: [Song] = []
        var page = 1
        while page <= 20 {
            let url = api + "/x/v3/fav/resource/list?media_id=\(mediaID)&pn=\(page)&ps=20&platform=web"
            let result = try await http.get(url, headers: headers(), cookie: cookie)
            guard let root = result.jsonObject, (root["code"] as? Int ?? -1) == 0,
                  let data = root["data"] as? [String: Any],
                  let medias = data["medias"] as? [[String: Any]], !medias.isEmpty else { break }
            songs.append(contentsOf: medias.compactMap(parseVideo))
            if (data["has_more"] as? Bool) != true { break }
            page += 1
        }
        return songs
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        guard let mediaID = Int(song.extra["media_id"] ?? ""),
              let csrf = cookieValue(cookie, "bili_jct") else {
            throw ProviderError.unsupported("收藏 Bilibili 需要登录与收藏夹")
        }
        _ = try await http.postForm(api + "/x/v3/fav/resource/deal", fields: [
            "rid": song.extra["avid"] ?? "",
            "type": "2",
            "add_media_ids": String(mediaID),
            "csrf": csrf
        ], headers: headers(), cookie: cookie)
        return String(mediaID)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        let pattern = #"(BV[0-9A-Za-z]+)|av(\d+)"#
        let regex = try NSRegularExpression(pattern: pattern)
        let text = link as NSString
        guard let match = regex.firstMatch(in: link, range: NSRange(location: 0, length: text.length)) else {
            throw ProviderError.badURL
        }
        let bv = match.range(at: 1).location != NSNotFound ? text.substring(with: match.range(at: 1)) : ""
        guard !bv.isEmpty else { throw ProviderError.badURL }
        return Song(id: "bilibili:\(bv)", source: "bilibili", nativeID: bv,
                    name: "Bilibili 视频", link: link,
                    extra: ["bvid": bv])
    }

    private func parseVideo(_ item: [String: Any]) -> Song? {
        guard let bvid = item["bvid"] as? String, !bvid.isEmpty else { return nil }
        let rawTitle = item["title"] as? String ?? "Bilibili 视频"
        let title = rawTitle.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
        let owner = item["owner"] as? [String: Any]
        let author = item["author"] as? String ?? owner?["name"] as? String ?? ""
        let cover = string(item["pic"]).hasPrefix("//") ? "https:" + string(item["pic"]) : string(item["pic"])
        let duration = parseDuration(item["duration"])
        return Song(id: "bilibili:\(bvid)", source: "bilibili", nativeID: bvid,
                    name: title, artist: author,
                    cover: cover, durationMS: duration,
                    link: "https://www.bilibili.com/video/\(bvid)",
                    extra: ["bvid": bvid, "avid": string(item["aid"])])
    }

    private func parseDuration(_ value: Any?) -> Int {
        if let seconds = value as? Int { return seconds * 1000 }
        let text = string(value)
        let parts = text.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 { return (parts[0] * 60 + parts[1]) * 1000 }
        if parts.count == 3 { return (parts[0] * 3600 + parts[1] * 60 + parts[2]) * 1000 }
        return 0
    }

    private func headers() -> [String: String] {
        ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
         "Referer": "https://www.bilibili.com/",
         "Origin": "https://www.bilibili.com",
         "Accept": "application/json, text/plain, */*"]
    }

    /// B 站搜索接口没有 buvid3 时很容易回 412；取一次设备指纹后缓存。
    private func cookieWithBuvid(_ cookie: String) async -> String {
        if cookie.contains("buvid3=") { return cookie }
        cookieLock.lock()
        let cached = buvidCookie
        cookieLock.unlock()
        var value = cached
        if value == nil {
            if let result = try? await http.get(api + "/x/frontend/finger/spi", headers: headers()),
               let data = result.jsonObject?["data"] as? [String: Any],
               let b3 = data["b_3"] as? String, !b3.isEmpty {
                value = "buvid3=\(b3); b_nut=\(Int(Date().timeIntervalSince1970))"
                cookieLock.lock(); buvidCookie = value; cookieLock.unlock()
            }
        }
        guard let value else { return cookie }
        return cookie.isEmpty ? value : cookie + "; " + value
    }

    private func cookieValue(_ cookie: String, _ key: String) -> String? {
        cookie.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix(key + "=") }?
            .split(separator: "=", maxSplits: 1).last.map(String.init)
    }
}
