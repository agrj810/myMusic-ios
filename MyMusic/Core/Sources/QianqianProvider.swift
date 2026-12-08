import Foundation

/// 千千音乐（music.91q.com，原百度音乐）iOS 移植。
/// 签名规则：参数按 key 排序拼成 `k=v&...`，末尾接固定 SECRET 后取 MD5；
/// 再带 timestamp 与 sign 发起请求。与上游 `QianqianProvider.kt` 一致。
final class QianqianProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "qianqian", name: "千千音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, playlistSongs: true, parsePlaylist: true,
        loginRequired: false, unstable: "playlist-search"
    )

    private let http = ProviderHTTP.shared
    private let appID = "16073360"
    private let secret = "0b50b02fd0d73a9c4c8c3a781c30845f"
    private let referer = "https://music.91q.com/player"
    private let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"
    private let searchAPI = "https://music.91q.com/v1/search"
    private let songInfoAPI = "https://music.91q.com/v1/song/info"
    private let trackLinkAPI = "https://music.91q.com/v1/song/tracklink"
    private let playlistInfoAPI = "https://music.91q.com/v1/tracklist/info"

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let result = try await signedGet(base: searchAPI, params: [
            "word": keyword, "type": "1", "pageNo": "\(page)",
            "pageSize": "\(max(1, min(limit, 30)))", "appid": appID
        ])
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any],
              let tracks = data["typeTrack"] as? [[String: Any]] else {
            throw ProviderError.api("千千搜索返回格式异常：\(result.text.prefix(100))")
        }
        let songs = tracks.compactMap { item -> Song? in
            if int(item["isVip"]) != 0 { return nil }
            return song(from: item)
        }
        return SongSearchPage(songs: songs, page: page, hasMore: songs.count >= limit)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let id = Self.songLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的千千歌曲链接")
        }
        let song = try await fetchSongInfo(cookie: cookie, tsid: id).map { info -> Song in
            Song(id: id, source: "qianqian", nativeID: id, name: info.title,
                 artist: info.artist, album: info.album, cover: info.pic,
                 durationMS: info.duration * 1000,
                 link: "https://music.91q.com/song/\(id)", extra: ["tsid": id])
        }
        guard let song else { throw ProviderError.api("千千歌曲不存在") }
        return song
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let tsid = song.extra["tsid"] ?? song.nativeID
        guard !tsid.isEmpty else { throw ProviderError.api("千千 tsid 为空") }
        let rates: [String]
        switch quality {
        case .lossless: rates = ["3000"]
        case .high: rates = ["320"]
        case .standard, .preview: rates = ["128", "64"]
        case .auto, .hires, .spatial: rates = ["3000", "320", "128", "64"]
        }
        for rate in rates {
            if let stream = try await trackLink(cookie: cookie, tsid: tsid, rate: rate, quality: quality) {
                return stream
            }
        }
        throw ProviderError.api("千千该歌曲没有可用音质")
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [
            AudioQualityOption(quality: .lossless, label: "无损音质", detail: "3000"),
            AudioQualityOption(quality: .high, label: "高品质", detail: "320"),
            AudioQualityOption(quality: .standard, label: "标准音质", detail: "128")
        ]
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let tsid = song.extra["tsid"] ?? song.nativeID
        guard let info = try await fetchSongInfo(cookie: cookie, tsid: tsid), !info.lyric.isEmpty else {
            throw ProviderError.empty
        }
        let result = try await http.get(info.lyric, headers: ["Referer": referer, "User-Agent": userAgent], cookie: "")
        guard !result.text.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: result.text, translation: nil)
    }

    // MARK: - 歌单

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let result = try await signedGet(base: searchAPI, params: [
            "word": keyword, "type": "6", "pageNo": "\(page)",
            "pageSize": "\(max(1, min(limit, 30)))", "appid": appID
        ])
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any],
              let list = data["typeSonglist"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = string(item["id"])
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: id, source: "qianqian", name: string(item["title"]), cover: string(item["pic"]),
                trackCount: int(item["trackCount"]), creator: "", intro: string(item["tag"]),
                link: "https://music.91q.com/songlist/\(id)"
            )
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let result = try await signedGet(base: playlistInfoAPI, params: [
            "id": id, "appid": appID, "type": "0"
        ])
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any],
              let tracks = data["trackList"] as? [[String: Any]] else {
            throw ProviderError.api("千千歌单不存在")
        }
        return tracks.compactMap { item -> Song? in
            let tsid = string(item["TSID"] ?? item["tsid"])
            guard !tsid.isEmpty else { return nil }
            let artists = artistNames(item["artist"])
            return Song(
                id: tsid, source: "qianqian", nativeID: tsid, name: string(item["title"]),
                artist: artists, album: string(item["albumTitle"]), cover: string(item["pic"]),
                durationMS: int(item["duration"]) * 1000,
                link: "https://music.91q.com/song/\(tsid)", extra: ["tsid": tsid]
            )
        }
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = Self.playlistLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的千千歌单链接")
        }
        let songs = try await playlistSongs(cookie: cookie, id: id)
        let result = try await signedGet(base: playlistInfoAPI, params: ["id": id, "appid": appID, "type": "0"])
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any] else {
            throw ProviderError.api("千千歌单不存在")
        }
        let playlist = PlaylistItem(
            id: id, source: "qianqian", name: string(data["title"]).ifEmpty(id),
            cover: string(data["pic"]), trackCount: max(int(data["trackCount"]), songs.count),
            creator: firstNonEmpty(string(data["creator"]), string(data["author"]), string(data["userName"])),
            intro: firstNonEmpty(string(data["desc"]), string(data["description"])),
            link: "https://music.91q.com/songlist/\(id)"
        )
        return CollectionResult(kind: .playlist, playlist: playlist, songs: songs)
    }

    // MARK: - 详情

    private struct SongInfo {
        var title = ""
        var album = ""
        var pic = ""
        var duration = 0
        var artist = ""
        var lyric = ""
    }

    private func fetchSongInfo(cookie: String, tsid: String) async throws -> SongInfo? {
        let result = try await signedGet(base: songInfoAPI, params: ["TSID": tsid, "appid": appID])
        guard let root = result.jsonObject, let data = root["data"] as? [[String: Any]],
              let item = data.first else { return nil }
        return SongInfo(
            title: string(item["title"]), album: string(item["albumTitle"]),
            pic: string(item["pic"]), duration: int(item["duration"]),
            artist: artistNames(item["artist"]), lyric: string(item["lyric"])
        )
    }

    private func trackLink(cookie: String, tsid: String, rate: String, quality: AudioQuality) async throws -> PlayableStream? {
        let result = try await signedGet(base: trackLinkAPI, params: [
            "TSID": tsid, "appid": appID, "rate": rate
        ])
        guard let root = result.jsonObject, let data = root["data"] as? [String: Any] else { return nil }
        let path = string(data["path"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        let ext = string(data["format"]).ifEmpty("mp3")
        let bitrate: Int = rate == "3000" ? 0 : (Int(rate) ?? 0)
        return PlayableStream(url: path, ext: ext, bitrate: bitrate, quality: quality)
    }

    private func song(from item: [String: Any]) -> Song {
        let tsid = string(item["TSID"] ?? item["tsid"])
        let albumCode = normalizeAlbumCode(string(item["albumAssetCode"]))
        let artist = artistNames(item["artist"])
        return Song(
            id: tsid, source: "qianqian", nativeID: tsid, name: string(item["title"]),
            artist: artist, album: string(item["albumTitle"]), cover: string(item["pic"]),
            durationMS: int(item["duration"]) * 1000, albumID: albumCode,
            link: "https://music.91q.com/song/\(tsid)", extra: ["tsid": tsid, "album_id": albumCode]
        )
    }

    private func artistNames(_ value: Any?) -> String {
        guard let list = value as? [[String: Any]] else { return "" }
        let names = list.map { string($0["name"]) }.filter { !$0.isEmpty }
        if names.isEmpty { return "" }
        return names.joined(separator: "、")
    }

    private func normalizeAlbumCode(_ value: String) -> String {
        guard value.count >= 2 else { return "" }
        let first = value.first!
        if first == "p" || first == "P" { return "P" + value.dropFirst() }
        return ""
    }

    private func signedGet(base: String, params: [String: String]) async throws -> HTTPResult {
        var values = params
        values["timestamp"] = String(Int(Date().timeIntervalSince1970))
        let source = values.keys.sorted().map { "\($0)=\(values[$0] ?? "")" }.joined(separator: "&") + secret
        values["sign"] = MD5.hash(source)
        let query = values.keys.sorted().map {
            "\(percentEscape($0))=\(percentEscape(values[$0] ?? ""))"
        }.joined(separator: "&")
        return try await http.get(base + "?" + query,
                                  headers: ["Referer": referer, "User-Agent": userAgent], cookie: "")
    }

    private func percentEscape(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
            .replacingOccurrences(of: "%20", with: "+")
            .uppercased()
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func int(_ value: Any?) -> Int { Int(string(value)) ?? 0 }
    private func firstNonEmpty(_ values: String...) -> String { values.first { !$0.isEmpty } ?? "" }

    private static let songLink = try! NSRegularExpression(pattern: #"music\.91q\.com/song/(\w+)"#)
    private static let playlistLink = try! NSRegularExpression(pattern: #"music\.91q\.com/(?:songlist|tracklist|playlist)/([A-Za-z0-9]+)"#)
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
    func ifEmpty(_ fallback: String) -> String {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : self
    }
}
