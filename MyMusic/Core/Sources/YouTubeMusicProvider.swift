import Foundation
import CryptoKit

/// 上游 `YouTubeMusicProvider` 的 Swift 版：InnerTube 搜索 / 歌单，
/// visionOS 客户端直接取 googlevideo 音频直链，不依赖 MHub 包装。
final class YouTubeMusicProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "youtubemusic", name: "YouTube Music",
        search: true, download: true, lyrics: true, parseSong: true,
        playlistSongs: true, parsePlaylist: true, userPlaylists: true,
        topLists: true, topListSongs: true,
        loginRequired: false,
        note: "直连取流；私人歌单和账号资料需要登录 Cookie"
    )

    private let http = ProviderHTTP.shared
    private let musicOrigin = "https://music.youtube.com"
    private let innerTubeOrigin = "https://music.youtube.com/youtubei/v1"
    private let playerOrigin = "https://youtubei.googleapis.com/youtubei/v1"
    private let innerTubeKey = "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30"
    private let webUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    private let visionUA = "com.google.visionos.youtube/1.04(RealityDevice17,1; U; CPU visionOS 26_6_0 like Mac OS X; US)"
    private let searchParams = "EgWKAQIIAWoKEAkQBRAKEAMQBA=="

    private struct StreamInfo {
        let url: String
        let ext: String
        let bitrate: Int
        let quality: AudioQuality
        let at: Date
    }

    private var streamCache: [String: StreamInfo] = [:]
    private var visitorData = ""
    private let lock = NSLock()

    // MARK: - 搜索 / 解析 / 取流

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        guard page == 1, !keyword.isEmpty else { return SongSearchPage(songs: [], page: page, hasMore: false) }
        let root = try await innerTube(path: "search", payload: [
            "query": keyword,
            "params": searchParams
        ], cookie: cookie)
        let songs = Array(parseSearchTracks(root).prefix(max(1, limit)))
        return SongSearchPage(songs: songs, page: page, hasMore: songs.count >= min(limit, 20))
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let videoID = extractVideoID(link) else { throw ProviderError.badURL }
        let details = try await videoDetails(videoID: videoID)
        let title = stringValue(details["title"])
        guard !title.isEmpty else { throw ProviderError.api("YouTube 没有返回视频信息") }
        let author = stringValue(details["author"]).replacingOccurrences(of: " - Topic", with: "")
        let duration = intValue(details["lengthSeconds"]) * 1000
        return Song(id: videoID, source: info.id, nativeID: videoID,
                    name: title, artist: author,
                    cover: thumbURL(details), durationMS: duration,
                    ext: "m4a", link: "\(musicOrigin)/watch?v=\(videoID)")
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let videoID = song.nativeID.isEmpty ? extractVideoID(song.link) ?? song.id : song.nativeID
        guard !videoID.isEmpty else { throw ProviderError.badURL }
        let stream = try await resolveStream(cookie: cookie, videoID: videoID, quality: quality)
        return PlayableStream(url: stream.url, ext: stream.ext, bitrate: stream.bitrate,
                              quality: stream.quality, codec: stream.ext)
    }

    func invalidateStreams() {
        lock.lock(); streamCache.removeAll(); lock.unlock()
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [
            AudioQualityOption(quality: .high, label: "高品质", detail: "128 kbps"),
            AudioQualityOption(quality: .standard, label: "标准音质", detail: "64 kbps"),
            AudioQualityOption(quality: .standard, label: "低品质", detail: "48 kbps")
        ]
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let videoID = song.nativeID.isEmpty ? song.id : song.nativeID
        guard !videoID.isEmpty else { return LyricDoc() }
        let next = try await innerTube(path: "next", payload: ["videoId": videoID], cookie: cookie)
        guard let lyricsID = collect("browseId", in: next)
            .compactMap({ $0 as? String })
            .first(where: { $0.hasPrefix("MPLYt") }) else { return LyricDoc() }
        let page = try await innerTube(path: "browse", payload: ["browseId": lyricsID], cookie: cookie)
        guard let shelf = collect("musicDescriptionShelfRenderer", in: page).first as? [String: Any],
              let description = shelf["description"] else { return LyricDoc() }
        let text = runsText(description)
        if text.isEmpty { return LyricDoc() }
        let lines = text.components(separatedBy: .newlines).enumerated().map { index, line in
            LyricLine(id: index, time: Double(index) * 4, end: Double(index + 1) * 4, text: line)
        }.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        return LyricDoc(lines: lines)
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = extractPlaylistID(link) else { throw ProviderError.badURL }
        let browseID = id.hasPrefix("VL") ? id : "VL\(id)"
        let detail = try await browsePlaylist(cookie: cookie, browseID: browseID)
        guard !detail.songs.isEmpty else { throw ProviderError.api("这个歌单是空的，或者不是公开歌单") }
        let item = PlaylistItem(id: browseID.replacingOccurrences(of: "VL", with: ""),
                                source: info.id, name: detail.name, cover: detail.cover,
                                trackCount: detail.songs.count, creator: detail.creator,
                                link: "\(musicOrigin)/playlist?list=\(browseID.replacingOccurrences(of: "VL", with: ""))")
        return CollectionResult(kind: .playlist, playlist: item, songs: detail.songs)
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let browseID = id.hasPrefix("VL") ? id : "VL\(id)"
        return try await browsePlaylist(cookie: cookie, browseID: browseID).songs
    }

    func topLists(cookie: String) async throws -> [TopList] {
        let root = try await innerTube(path: "browse", payload: ["browseId": "FEmusic_charts"], cookie: cookie)
        var seen = Set<String>()
        return collect("musicTwoRowItemRenderer", in: root).compactMap { element -> TopList? in
            guard let item = element as? [String: Any] else { return nil }
            let browse = stringValue(item.path("navigationEndpoint", "browseEndpoint", "browseId"))
            guard browse.hasPrefix("VL") else { return nil }
            let id = String(browse.dropFirst(2))
            guard seen.insert(id).inserted else { return nil }
            let name = runsText(item.path("title"))
            guard !name.isEmpty else { return nil }
            return TopList(id: id, name: name, source: info.id, cover: thumbURL(item))
        }
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        let browseID = id.hasPrefix("VL") ? id : "VL\(id)"
        return try await browsePlaylist(cookie: cookie, browseID: browseID).songs
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard !cookie.isEmpty, page == 1 else { return [] }
        let root = try await innerTube(path: "browse", payload: ["browseId": "FEmusic_library_landing"], cookie: cookie)
        var seen = Set<String>()
        return collect("musicTwoRowItemRenderer", in: root).compactMap { element -> PlaylistItem? in
            guard let item = element as? [String: Any] else { return nil }
            let browse = stringValue(item.path("navigationEndpoint", "browseEndpoint", "browseId"))
            guard browse.hasPrefix("VL") else { return nil }
            let id = String(browse.dropFirst(2))
            guard seen.insert(id).inserted else { return nil }
            let name = runsText(item.path("title"))
            guard !name.isEmpty else { return nil }
            return PlaylistItem(id: id, source: info.id, name: name, cover: thumbURL(item),
                                creator: runsText(item.path("subtitle")).components(separatedBy: " • ").first ?? "",
                                link: "\(musicOrigin)/playlist?list=\(id)")
        }
    }

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        guard !cookie.isEmpty else { throw ProviderError.notLoggedIn }
        let root = try await innerTube(path: "account/account_menu", payload: [:], cookie: cookie)
        let name = runsText(collect("accountName", in: root).first)
        let avatar = thumbURL(collect("accountPhoto", in: root).first)
        guard !name.isEmpty || !avatar.isEmpty else { throw ProviderError.notLoggedIn }
        return ProviderAccount(nickname: name, avatar: avatar, detail: "YouTube Music")
    }

    // MARK: - 取流

    private func resolveStream(cookie: String, videoID: String, quality: AudioQuality) async throws -> StreamInfo {
        let key = "\(cookie)|\(videoID)"
        lock.lock()
        let cached = streamCache[key]
        lock.unlock()
        if let cached, Date().timeIntervalSince(cached.at) < 20 * 60,
           quality == .auto || cached.quality.rank >= quality.rank {
            return cached
        }
        var (status, player) = try await visionPlayer(videoID: videoID, refreshVisitor: false)
        if status != "OK" {
            (status, player) = try await visionPlayer(videoID: videoID, refreshVisitor: true)
            guard status == "OK" else {
                throw ProviderError.api(playabilityReason(player).isEmpty ? "YouTube 拒绝了这次取流" : playabilityReason(player))
            }
        }
        guard let format = audioFormat(player) else { throw ProviderError.unavailable }
        if quality != .auto, format.quality.rank < quality.rank {
            throw ProviderError.api("YouTube Music 只返回了 \(format.quality.label)")
        }
        let info = StreamInfo(url: format.url, ext: format.ext, bitrate: format.bitrate,
                              quality: format.quality, at: Date())
        lock.lock(); streamCache[key] = info; lock.unlock()
        return info
    }

    private func videoDetails(videoID: String) async throws -> [String: Any] {
        var (status, player) = try await visionPlayer(videoID: videoID, refreshVisitor: false)
        if status != "OK" {
            (status, player) = try await visionPlayer(videoID: videoID, refreshVisitor: true)
            guard status == "OK" else { throw ProviderError.api(playabilityReason(player)) }
        }
        guard let details = player["videoDetails"] as? [String: Any] else {
            throw ProviderError.api("YouTube 没有返回视频信息")
        }
        return details
    }

    private func visionPlayer(videoID: String, refreshVisitor: Bool) async throws -> (String, [String: Any]) {
        let visitor = try await visitorData(refresh: refreshVisitor)
        let payload: [String: Any] = [
            "videoId": videoID,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": [
                "client": [
                    "clientName": "VISIONOS",
                    "clientVersion": "1.04",
                    "clientScreen": "WATCH",
                    "hl": "en", "gl": "US",
                    "visitorData": visitor
                ],
                "request": [:]
            ]
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let bodyString = String(data: body, encoding: .utf8) ?? "{}"
        let result = try await http.postJSON("\(playerOrigin)/player?prettyPrint=false&id=\(ProviderHTTP.encode(videoID))",
                                             body: bodyString,
                                             headers: ["X-Youtube-Client-Name": "101",
                                                       "X-Youtube-Client-Version": "1.04",
                                                       "X-Goog-Api-Format-Version": "2",
                                                       "Accept": "application/json",
                                                       "User-Agent": visionUA,
                                                       "Origin": musicOrigin],
                                             cookie: "")
        guard let root = result.jsonObject else { throw ProviderError.api("YouTube 播放接口返回异常") }
        let status = stringValue(root.path("playabilityStatus", "status"))
        return (status, root)
    }

    private func visitorData(refresh: Bool) async throws -> String {
        lock.lock()
        let cached = visitorData
        lock.unlock()
        if !refresh, !cached.isEmpty { return cached }
        let root = try await innerTube(path: "browse", payload: ["browseId": "FEmusic_home"], cookie: "")
        let fresh = stringValue(root.path("responseContext", "visitorData"))
        guard !fresh.isEmpty else { throw ProviderError.api("拿不到 YouTube 的 visitorData") }
        lock.lock(); visitorData = fresh; lock.unlock()
        return fresh
    }

    // MARK: - InnerTube

    private func innerTube(path: String, payload: [String: Any], cookie: String) async throws -> [String: Any] {
        var body = payload
        body["context"] = [
            "client": ["clientName": "WEB_REMIX", "clientVersion": "1.20241106.01.00", "hl": "en", "gl": "US"],
            "request": [:]
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let bodyString = String(data: data, encoding: .utf8) ?? "{}"
        var headers = [
            "X-Youtube-Client-Name": "67",
            "X-Youtube-Client-Version": "1.20241106.01.00",
            "X-Origin": musicOrigin,
            "Origin": musicOrigin,
            "Accept": "application/json",
            "User-Agent": webUA
        ]
        headers.merge(authHeaders(cookie: cookie)) { _, new in new }
        let result = try await http.postJSON("\(innerTubeOrigin)/\(path)?prettyPrint=false&key=\(innerTubeKey)",
                                             body: bodyString, headers: headers, cookie: cookie)
        guard let root = result.jsonObject else {
            throw ProviderError.api("YouTube Music 接口返回异常：\(result.text.prefix(160))")
        }
        return root
    }

    private func authHeaders(cookie: String, timestamp: Int = Int(Date().timeIntervalSince1970)) -> [String: String] {
        guard !cookie.isEmpty else { return [:] }
        var jar: [String: String] = [:]
        for part in cookie.split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1)
            guard pieces.count == 2 else { continue }
            jar[pieces[0].trimmingCharacters(in: .whitespaces)] = pieces[1].trimmingCharacters(in: .whitespaces)
        }
        guard let sapisid = jar["SAPISID"] ?? jar["__Secure-3PAPISID"] ?? jar["__Secure-1PAPISID"] else { return [:] }
        let raw = "\(timestamp) \(sapisid) \(musicOrigin)"
        let digest = Insecure.SHA1.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return ["Authorization": "SAPISIDHASH \(timestamp)_\(digest)", "X-Goog-AuthUser": "0"]
    }

    // MARK: - 歌单页

    private struct PlaylistDetail {
        let name: String
        let cover: String
        let creator: String
        let songs: [Song]
    }

    private func browsePlaylist(cookie: String, browseID: String) async throws -> PlaylistDetail {
        let first = try await innerTube(path: "browse", payload: ["browseId": browseID], cookie: cookie)
        let header = collect("musicDetailHeaderRenderer", in: first).first as? [String: Any]
            ?? collect("musicResponsiveHeaderRenderer", in: first).first as? [String: Any]
        let name = runsText(header?.path("title"))
        let creator = headerCreator(header)
        var cover = thumbURL(header)
        if cover.isEmpty, let thumb = collect("musicThumbnailRenderer", in: first).first { cover = thumbURL(thumb) }
        var songs = parseTracks(first)
        var seen = Set(songs.map(\.id))
        var token = continuationToken(first)
        var pages = 1
        while let next = token, pages < 5 {
            let page = try await innerTube(path: "browse", payload: ["continuation": next], cookie: cookie)
            let added = parseTracks(page).filter { seen.insert($0.id).inserted }
            guard !added.isEmpty else { break }
            songs.append(contentsOf: added)
            token = continuationToken(page)
            pages += 1
        }
        return PlaylistDetail(name: name.isEmpty ? "YouTube Music 歌单" : name,
                              cover: cover, creator: creator, songs: songs)
    }

    private func headerCreator(_ header: [String: Any]?) -> String {
        guard let runs = header?.path("subtitle", "runs") as? [[String: Any]] else { return "" }
        let pages = runs.map { run -> (String, String) in
            let pageType = stringValue(run.path("navigationEndpoint", "browseEndpoint",
                                                "browseEndpointContextSupportedConfigs",
                                                "browseEndpointContextMusicConfig", "pageType"))
            return (pageType, stringValue(run["text"]))
        }
        if let artist = pages.first(where: { $0.0 == "MUSIC_PAGE_TYPE_ARTIST" })?.1, !artist.isEmpty {
            return artist
        }
        let typeWords: Set<String> = ["Playlist", "Album", "Single", "EP", "Song", "Auto playlist", "Mix"]
        return pages.map(\.1).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !typeWords.contains($0) } ?? ""
    }

    private func parseTracks(_ root: [String: Any]) -> [Song] {
        var output: [Song] = []
        var seen = Set<String>()
        for element in collect("musicResponsiveListItemRenderer", in: root) {
            guard let item = element as? [String: Any] else { continue }
            var videoID = stringValue(item.path("playlistItemData", "videoId"))
            if videoID.isEmpty { videoID = firstVideoID(item) }
            guard !videoID.isEmpty, seen.insert(videoID).inserted else { continue }
            let columns = item["flexColumns"] as? [[String: Any]] ?? []
            func column(_ index: Int) -> String {
                guard index < columns.count else { return "" }
                return runsText(columns[index].path("musicResponsiveListItemFlexColumnRenderer", "text"))
            }
            let title = column(0)
            guard !title.isEmpty else { continue }
            output.append(Song(id: videoID, source: info.id, nativeID: videoID,
                               name: title, artist: column(1), album: column(2),
                               cover: thumbURL(item), durationMS: durationOf(item),
                               ext: "m4a", link: "\(musicOrigin)/watch?v=\(videoID)"))
        }
        return output
    }

    private func parseSearchTracks(_ root: [String: Any]) -> [Song] {
        var output: [Song] = []
        var seen = Set<String>()
        for element in collect("musicResponsiveListItemRenderer", in: root) {
            guard let item = element as? [String: Any] else { continue }
            var videoID = stringValue(item.path("playlistItemData", "videoId"))
            if videoID.isEmpty { videoID = firstVideoID(item) }
            guard !videoID.isEmpty, seen.insert(videoID).inserted else { continue }
            let columns = item["flexColumns"] as? [[String: Any]] ?? []
            func text(_ index: Int) -> String {
                guard index < columns.count else { return "" }
                return runsText(columns[index].path("musicResponsiveListItemFlexColumnRenderer", "text"))
            }
            let title = text(0)
            guard !title.isEmpty else { continue }
            let segments = text(1).components(separatedBy: "•").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let artist = segments.first ?? ""
            let album = segments.count > 1 && !isClock(segments[1]) ? segments[1] : ""
            var duration = 0
            for segment in segments {
                if let seconds = clockSeconds(segment) { duration = seconds; break }
            }
            output.append(Song(id: videoID, source: info.id, nativeID: videoID,
                               name: title, artist: artist, album: album,
                               cover: thumbURL(item), durationMS: duration,
                               ext: "m4a", link: "\(musicOrigin)/watch?v=\(videoID)"))
        }
        return output
    }

    private func firstVideoID(_ item: [String: Any]) -> String {
        for column in item["flexColumns"] as? [[String: Any]] ?? [] {
            let runs = column.path("musicResponsiveListItemFlexColumnRenderer", "text", "runs") as? [[String: Any]] ?? []
            for run in runs {
                let id = stringValue(run.path("navigationEndpoint", "watchEndpoint", "videoId"))
                if !id.isEmpty { return id }
            }
        }
        return ""
    }

    private func durationOf(_ item: [String: Any]) -> Int {
        var texts: [String] = []
        func walk(_ value: Any?) {
            if let dict = value as? [String: Any] {
                if let text = dict["text"] as? String { texts.append(text) }
                for (_, child) in dict { walk(child) }
            } else if let array = value as? [Any] {
                for child in array { walk(child) }
            }
        }
        walk(item["fixedColumns"])
        walk(item["flexColumns"])
        return texts.compactMap { clockSeconds($0) }.first ?? 0
    }

    // MARK: - 音频格式

    private struct AudioFormat {
        let url: String
        let ext: String
        let bitrate: Int
        let quality: AudioQuality
    }

    private func audioFormat(_ player: [String: Any]) -> AudioFormat? {
        guard let streaming = player["streamingData"] as? [String: Any],
              let formats = streaming["adaptiveFormats"] as? [[String: Any]] else { return nil }
        let audio = formats.filter { item in
            let mime = stringValue(item["mimeType"]).lowercased()
            return mime.hasPrefix("audio/") && !stringValue(item["url"]).isEmpty
        }
        guard !audio.isEmpty else { return nil }
        let selected = audio.max { lhs, rhs in
            let l = normalizedBitrate(lhs), r = normalizedBitrate(rhs)
            if l == r {
                let le = ext(lhs) == "m4a" ? 1 : 0
                let re = ext(rhs) == "m4a" ? 1 : 0
                if le == re { return intValue(lhs["itag"]) < intValue(rhs["itag"]) }
                return le < re
            }
            return l < r
        } ?? audio[0]
        let itag = intValue(selected["itag"])
        let quality: AudioQuality
        switch itag {
        case 140, 251: quality = .high
        case 249, 250: quality = .standard
        case 139: quality = .standard
        default:
            let bitrate = normalizedBitrate(selected)
            quality = bitrate >= 120 ? .high : (bitrate >= 64 ? .standard : .standard)
        }
        return AudioFormat(url: stringValue(selected["url"]), ext: ext(selected),
                           bitrate: normalizedBitrate(selected), quality: quality)
    }

    private func normalizedBitrate(_ item: [String: Any]) -> Int {
        let value = intValue(item["bitrate"])
        return value > 10_000 ? value / 1_000 : value
    }

    private func ext(_ item: [String: Any]) -> String {
        let mime = stringValue(item["mimeType"]).lowercased()
        if mime.contains("mp4") || mime.contains("m4a") { return "m4a" }
        if mime.contains("webm") || mime.contains("opus") { return "webm" }
        let path = stringValue(item["url"])
        if let range = path.range(of: "mime=audio%2F", options: .caseInsensitive) {
            let suffix = path[range.upperBound...].prefix(8).lowercased()
            if suffix.contains("mp4") { return "m4a" }
            if suffix.contains("webm") { return "webm" }
        }
        return "m4a"
    }

    private func playabilityReason(_ root: [String: Any]) -> String {
        let direct = stringValue(root.path("playabilityStatus", "reason"))
        if !direct.isEmpty { return direct }
        if let error = collect("playerErrorMessageRenderer", in: root).first as? [String: Any] {
            return runsText(error["reason"])
        }
        return ""
    }

    // MARK: - 链接

    private func extractVideoID(_ link: String) -> String? {
        let patterns = ["v=([A-Za-z0-9_-]{11})", "youtu\\.be/([A-Za-z0-9_-]{11})",
                        "/shorts/([A-Za-z0-9_-]{11})", "/embed/([A-Za-z0-9_-]{11})"]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: link, range: NSRange(location: 0, length: (link as NSString).length)),
               match.numberOfRanges > 1 {
                return (link as NSString).substring(with: match.range(at: 1))
            }
        }
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil ? trimmed : nil
    }

    private func extractPlaylistID(_ link: String) -> String? {
        if let regex = try? NSRegularExpression(pattern: "[?&]list=([A-Za-z0-9_-]+)"),
           let match = regex.firstMatch(in: link, range: NSRange(location: 0, length: (link as NSString).length)),
           match.numberOfRanges > 1 {
            return (link as NSString).substring(with: match.range(at: 1))
        }
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "VL", with: "")
        return trimmed.range(of: "^(PL|RD|OLAK5uy_|LM|WL)[A-Za-z0-9_-]*$", options: .regularExpression) != nil ? trimmed : nil
    }

    // MARK: - JSON 工具

    private func collect(_ key: String, in value: Any) -> [Any] {
        var result: [Any] = []
        if let dict = value as? [String: Any] {
            if let direct = dict[key] { result.append(direct) }
            for (name, child) in dict where name != key { result.append(contentsOf: collect(key, in: child)) }
        } else if let array = value as? [Any] {
            for child in array { result.append(contentsOf: collect(key, in: child)) }
        }
        return result
    }

    private func continuationToken(_ root: [String: Any]) -> String? {
        for element in collect("continuationCommand", in: root) {
            let token = stringValue((element as? [String: Any])?["token"])
            if !token.isEmpty { return token }
        }
        return nil
    }

    private func stringValue(_ value: Any?) -> String {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    private func intValue(_ value: Any?) -> Int {
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) ?? 0 }
        return 0
    }

    private func runsText(_ value: Any?) -> String {
        guard let value else { return "" }
        if let string = value as? String { return string }
        guard let dict = value as? [String: Any] else { return "" }
        if let simple = dict["simpleText"] as? String { return simple }
        guard let runs = dict["runs"] as? [[String: Any]] else { return "" }
        return runs.compactMap { $0["text"] as? String }.joined()
    }

    private func thumbURL(_ value: Any?) -> String {
        guard let value else { return "" }
        let thumbs = collect("thumbnails", in: value)
        for item in thumbs.reversed() {
            guard let array = item as? [[String: Any]], let last = array.last else { continue }
            let url = stringValue(last["url"])
            if !url.isEmpty { return url }
        }
        return ""
    }

    private func isClock(_ text: String) -> Bool {
        text.range(of: "^\\d{1,2}:\\d{2}(:\\d{2})?$", options: .regularExpression) != nil
    }

    private func clockSeconds(_ text: String) -> Int? {
        guard isClock(text) else { return nil }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2: return parts[0] * 60 + parts[1]
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default: return nil
        }
    }
}

private extension Dictionary where Key == String, Value == Any {
    func path(_ keys: String...) -> Any? {
        var current: Any? = self
        for key in keys {
            current = (current as? [String: Any])?[key]
        }
        return current
    }
}
