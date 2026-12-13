import Foundation

/// 汽水音乐（Soda Music）iOS 移植（搜索/详情/歌词/30 秒试听）。
///
/// PC 网页接口要求 `X-Helios` / `X-Medusa` 签名；上游和 Coda 都使用公开的
/// SodaM signer。整曲需要汽水账号与 DRM，匿名只能拿到 preview，所以这里把
/// `download` 标成 false，并把试听地址交给自动换源继续找完整音源。
final class SodaProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "soda", name: "汽水音乐",
        search: true, lyrics: true, parseSong: true,
        searchPlaylist: true, playlistSongs: true, parsePlaylist: true,
        listeningModes: true,
        loginRequired: false,
        note: "匿名搜索/试听；整曲需汽水账号与 DRM"
    )

    private let http = ProviderHTTP.shared
    private let api = "https://api.qishui.com"
    private let signer = "http://103.236.75.83:8899/sign"
    private let signerToken = "b356ad402bc31ee9e5a99cfdbf41eaa39961a562251c3359"
    private let browserUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let body = try await signedGet(path: "/luna/pc/search/track", extra: [
            "q": keyword, "cursor": "\(max(0, (page - 1) * limit))", "count": "\(min(limit, 20))"
        ])
        let resources = (body["result_groups"] as? [[String: Any]] ?? [])
            .flatMap { $0["data"] as? [[String: Any]] ?? [] }
        let songs = resources.compactMap { resource -> Song? in
            let entity = resource["entity"] as? [String: Any] ?? resource
            let track = ((entity["track_wrapper"] as? [String: Any])?["track"] as? [String: Any])
                ?? entity["track"] as? [String: Any] ?? [:]
            return song(track)
        }
        return SongSearchPage(songs: songs, page: page, hasMore: songs.count >= limit)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let id = Self.trackLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的汽水歌曲链接")
        }
        let body = try await trackBody(id: id)
        guard let track = body["track"] as? [String: Any], let song = song(track) else {
            throw ProviderError.api("汽水曲目不存在")
        }
        return song
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let id = song.extra["track_id"] ?? song.nativeID
        let body = try await trackBody(id: id)
        guard let player = body["track_player"] as? [String: Any],
              let modelValue = player["video_model"] else {
            throw ProviderError.api("汽水没有返回播放资源")
        }
        var model: Any = modelValue
        if let text = modelValue as? String {
            model = (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) ?? [:]
        }
        guard let url = firstMediaURL(model) else {
            throw ProviderError.api("汽水该曲没有可播放地址（可能需要登录或 VIP）")
        }
        let full = int((body["track"] as? [String: Any])?["duration"])
        let playable = int(((body["track"] as? [String: Any])?["playable_range"] as? [String: Any])?["duration"])
        let preview = full > 0 && playable > 0 && playable < full - 1000
        return PlayableStream(url: url, ext: "mp4", quality: preview ? .preview : .standard)
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let id = song.extra["track_id"] ?? song.nativeID
        let body = try await trackBody(id: id)
        guard let content = ((body["lyric"] as? [String: Any])?["content"] as? String ?? "").nonEmpty else {
            throw ProviderError.empty
        }
        return LRCParser.parse(original: krcToLRC(content), translation: nil)
    }

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let body = try await signedGet(path: "/luna/pc/search/playlist", extra: [
            "q": keyword, "cursor": "\(max(0, (page - 1) * limit))", "count": "\(min(limit, 20))"
        ])
        let resources = (body["result_groups"] as? [[String: Any]] ?? [])
            .flatMap { $0["data"] as? [[String: Any]] ?? [] }
        return resources.compactMap { resource in
            let entity = resource["entity"] as? [String: Any] ?? resource
            guard let playlist = entity["playlist"] as? [String: Any],
                  let id = string(playlist["id"]).nonEmpty else { return nil }
            return PlaylistItem(
                id: id, source: "soda", name: string(playlist["name"]),
                cover: image(playlist["url_cover"]), trackCount: int(playlist["count_tracks"]),
                creator: string((playlist["owner"] as? [String: Any])?["nickname"]),
                link: "https://www.qishui.com/playlist/\(id)"
            )
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        var cursor = "0"
        var songs: [Song] = []
        for _ in 0..<4 {
            let body = try await signedGet(path: "/luna/pc/playlist/detail", extra: [
                "playlist_id": id, "cursor": cursor, "count": "50"
            ])
            let data = body["data"] as? [String: Any] ?? body
            let resources = data["media_resources"] as? [[String: Any]] ?? []
            songs.append(contentsOf: resources.compactMap { resource in
                let entity = resource["entity"] as? [String: Any] ?? resource
                let track = ((entity["track_wrapper"] as? [String: Any])?["track"] as? [String: Any])
                    ?? entity["track"] as? [String: Any] ?? [:]
                return song(track)
            })
            guard boolean(data["has_more"]) else { break }
            let next = string(body["next_cursor"] ?? data["next_cursor"])
            guard !next.isEmpty, next != cursor else { break }
            cursor = next
        }
        return songs
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = Self.playlistLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的汽水歌单链接")
        }
        let songs = try await playlistSongs(cookie: cookie, id: id)
        let playlist = PlaylistItem(
            id: id, source: "soda", name: "汽水歌单", trackCount: songs.count,
            link: "https://www.qishui.com/playlist/\(id)"
        )
        return CollectionResult(kind: .playlist, playlist: playlist, songs: songs)
    }

    // MARK: - 听歌模式

    func listeningModes(cookie: String) async throws -> [ListeningMode] {
        let body = try await signedGet(path: "/luna/pc/feed/mode", extra: [:])
        guard int(body["status_code"]) == 0 else {
            throw ProviderError.api("汽水听歌模式读取失败")
        }
        var modes: [ListeningMode] = []
        var seen = Set<String>()

        let bar = (body["feed_mode_bar"] as? [String: Any])?["feed_mode"] as? [[String: Any]] ?? []
        for entry in bar where string(entry["type"]) == "preference_mode" {
            let entity = entry["entity"] as? [String: Any] ?? [:]
            let preference = string((entity["feed_preference_mode"] as? [String: Any])?["mode"])
            guard !preference.isEmpty, seen.insert("pref:\(preference)").inserted else { continue }
            modes.append(ListeningMode(
                id: "pref:\(preference)",
                name: string(entry["text"]).isEmpty ? "推荐" : string(entry["text"]),
                source: "soda", cover: image(entry["url_info"]),
                subtitle: "按你的口味推荐", group: "推荐",
                extra: ["preference_mode": preference]
            ))
        }

        let blocks = body["feed_mode_block"] as? [[String: Any]] ?? []
        for block in blocks {
            let group = string(block["title"]).isEmpty ? "场景音乐" : string(block["title"])
            let entries = block["feed_mode"] as? [[String: Any]] ?? []
            for entry in entries where string(entry["type"]) == "scene_mode" {
                let entity = entry["entity"] as? [String: Any] ?? [:]
                let scene = entity["feed_scene_mode"] as? [String: Any] ?? [:]
                let sceneID = int(scene["scene_mode_id"])
                let name = string(entry["text"]).trimmingCharacters(in: .whitespaces)
                guard sceneID >= 0, !name.isEmpty, seen.insert("scene:\(sceneID)").inserted else { continue }
                var extra = ["scene_mode_id": String(sceneID)]
                let sub = string(scene["sub_queue_type"])
                if !sub.isEmpty { extra["sub_queue_type"] = sub }
                modes.append(ListeningMode(
                    id: "scene:\(sceneID)", name: name, source: "soda",
                    cover: image(entry["url_info"]), group: group, extra: extra
                ))
            }
        }
        guard !modes.isEmpty else { throw ProviderError.empty }
        return modes
    }

    func listeningModeSongs(cookie: String, mode: ListeningMode) async throws -> [Song] {
        let scene = Int(mode.extra["scene_mode_id"] ?? "")
        let preference = mode.extra["preference_mode"] ?? ""
        guard scene != nil || !preference.isEmpty else {
            throw ProviderError.api("无效的汽水听歌模式")
        }
        var preferencePayload: [String: Any] = [:]
        if let scene { preferencePayload["scene_mode_id"] = scene }
        else { preferencePayload["preference_mode"] = preference }
        let payload: [String: Any] = [
            "played_media": [],
            "is_first_request": true,
            "is_did_first_request": true,
            "feed_counts": ["mix_session_count": 1],
            "feed_preference": preferencePayload,
            "count": 10
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let bodyText = String(decoding: data, as: UTF8.self)
        let body = try await signedPost(path: "/luna/pc/feed/song-tab", body: bodyText, cookie: cookie)
        let items = body["items"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        let songs = items.compactMap { item -> Song? in
            guard string(item["type"]) == "track" else { return nil }
            let entity = item["entity"] as? [String: Any] ?? [:]
            let wrapper = entity["track_wrapper"] as? [String: Any] ?? [:]
            guard let track = wrapper["track"] as? [String: Any],
                  let song = self.song(track), seen.insert(song.id).inserted else { return nil }
            return song
        }
        guard !songs.isEmpty else {
            throw ProviderError.api("「\(mode.name)」暂时没有歌曲")
        }
        return songs
    }

    // MARK: - Track

    private func trackBody(id: String) async throws -> [String: Any] {
        guard !id.isEmpty else { throw ProviderError.api("汽水 track_id 为空") }
        return try await signedGet(path: "/luna/pc/track_v2", extra: [
            "track_id": id, "media_type": "track"
        ])
    }

    private func song(_ track: [String: Any]) -> Song? {
        guard let id = string(track["id"]).nonEmpty else { return nil }
        let album = track["album"] as? [String: Any] ?? [:]
        let artists = (track["artists"] as? [[String: Any]] ?? [])
            .compactMap { string($0["name"] ?? $0["simple_display_name"]) }
            .filter { !$0.isEmpty }.joined(separator: "、")
        return Song(
            id: "soda:\(id)", source: "soda", nativeID: id, name: string(track["name"]),
            artist: artists, album: string(album["name"]), cover: image(album["url_cover"]),
            durationMS: int(track["duration"]), fee: 0,
            link: "https://www.qishui.com/track/\(id)",
            extra: ["track_id": id, "album_id": string(album["id"])]
        )
    }

    private func firstMediaURL(_ node: Any) -> String? {
        if let dict = node as? [String: Any] {
            for key in ["main_url", "main_play_url", "url", "backup_url"] {
                if let value = dict[key] as? String, let url = mediaURL(value) { return url }
            }
            for value in dict.values {
                if let url = firstMediaURL(value) { return url }
            }
        }
        if let list = node as? [Any] {
            for value in list {
                if let url = firstMediaURL(value) { return url }
            }
        }
        return nil
    }

    private func mediaURL(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("http://") { return "https://" + trimmed.dropFirst(7) }
        if trimmed.hasPrefix("https://") { return trimmed }
        return nil
    }

    private func krcToLRC(_ krc: String) -> String {
        var output: [String] = []
        for line in krc.components(separatedBy: .newlines) {
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let head = String(line[line.index(after: line.startIndex)..<close])
            let parts = head.split(separator: ",").map(String.init)
            guard let startMS = parts.first.flatMap(Int.init) else { continue }
            var text = String(line[line.index(after: close)...])
            text = text.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let seconds = Double(startMS) / 1000
            let minutes = Int(seconds) / 60
            let remainder = seconds - Double(minutes * 60)
            output.append(String(format: "[%02d:%05.2f]%@", minutes, remainder, text))
        }
        return output.joined(separator: "\n")
    }

    // MARK: - Signed HTTP

    private func signedGet(path: String, extra: [String: String]) async throws -> [String: Any] {
        let timestamp = Int64(Date().timeIntervalSince1970 * 1000)
        let identity = DeviceIdentityStore.shared.soda
        let device = identity.deviceId
        var params: [String: String] = [
            "aid": "386088", "app_name": "luna_pc", "region": "cn",
            "geo_region": "cn", "os_region": "cn", "sim_region": "",
            "device_id": device, "cdid": "", "iid": identity.installId,
            "version_name": "3.3.0", "version_code": "30030000", "channel": "official",
            "build_mode": "master", "network_carrier": "", "ac": "wifi",
            "tz_name": "Asia/Shanghai", "resolution": "", "device_platform": "windows",
            "device_type": "Windows", "os_version": "Windows 11",
            "fp": identity.reportDeviceId.isEmpty ? device : identity.reportDeviceId
        ]
        for (key, value) in extra { params[key] = value }
        let query = params.keys.sorted().map {
            "\(ProviderHTTP.encode($0))=\(ProviderHTTP.encode(params[$0] ?? ""))"
        }.joined(separator: "&")
        let url = api + path + "?" + query
        var headers = [
            "User-Agent": "LunaPC/3.3.0(359450208)",
            "x-luna-background-type": "foreground",
            "x-luna-is-background-req": "0",
            "x-luna-is-local-user": "1"
        ]
        let signBody: [String: Any] = [
            "url": url, "method": "GET", "body": "", "headers": headers, "ts_ms": timestamp
        ]
        let signData = try JSONSerialization.data(withJSONObject: signBody)
        let signResult = try await http.postJSON(signer, body: String(decoding: signData, as: UTF8.self), headers: [
            "Authorization": "Bearer \(signerToken)"
        ], cookie: "")
        guard let signed = signResult.jsonObject, (signed["ok"] as? Bool) != false,
              let signedHeaders = signed["headers"] as? [String: Any] else {
            throw ProviderError.api("汽水签名服务不可用")
        }
        for (key, value) in signedHeaders { if let value = value as? String { headers[key] = value } }
        var finalURL = url
        for key in ["ms_token", "a_bogus"] {
            if let value = signed[key] as? String, !value.isEmpty {
                finalURL += "&\(key)=\(ProviderHTTP.encode(value))"
            }
        }
        let result = try await http.get(finalURL, headers: headers, cookie: "")
        guard let body = result.jsonObject else {
            throw ProviderError.api("汽水返回不是 JSON（可能被风控）")
        }
        return body
    }

    private func signedPost(path: String, body: String, cookie: String) async throws -> [String: Any] {
        let timestamp = Int64(Date().timeIntervalSince1970 * 1000)
        let identity = DeviceIdentityStore.shared.soda
        let device = identity.deviceId
        let params: [String: String] = [
            "aid": "386088", "app_name": "luna_pc", "region": "cn",
            "geo_region": "cn", "os_region": "cn", "sim_region": "",
            "device_id": device, "cdid": "", "iid": identity.installId,
            "version_name": "3.3.0", "version_code": "30030000", "channel": "official",
            "build_mode": "master", "network_carrier": "", "ac": "wifi",
            "tz_name": "Asia/Shanghai", "resolution": "", "device_platform": "windows",
            "device_type": "Windows", "os_version": "Windows 11",
            "fp": identity.reportDeviceId.isEmpty ? device : identity.reportDeviceId
        ]
        let query = params.keys.sorted().map {
            "\(ProviderHTTP.encode($0))=\(ProviderHTTP.encode(params[$0] ?? ""))"
        }.joined(separator: "&")
        let url = api + path + "?" + query
        var headers = [
            "User-Agent": "LunaPC/3.3.0(359450208)",
            "x-luna-background-type": "foreground",
            "x-luna-is-background-req": "0",
            "x-luna-is-local-user": "1",
            "Content-Type": "application/json"
        ]
        let signBody: [String: Any] = [
            "url": url, "method": "POST", "body": body, "headers": headers, "ts_ms": timestamp
        ]
        let signData = try JSONSerialization.data(withJSONObject: signBody)
        let signResult = try await http.postJSON(signer, body: String(decoding: signData, as: UTF8.self), headers: [
            "Authorization": "Bearer \(signerToken)"
        ], cookie: "")
        guard let signed = signResult.jsonObject, (signed["ok"] as? Bool) != false,
              let signedHeaders = signed["headers"] as? [String: Any] else {
            throw ProviderError.api("汽水签名服务不可用")
        }
        for (key, value) in signedHeaders { if let value = value as? String { headers[key] = value } }
        var finalURL = url
        for key in ["ms_token", "a_bogus"] {
            if let value = signed[key] as? String, !value.isEmpty {
                finalURL += "&\(key)=\(ProviderHTTP.encode(value))"
            }
        }
        let result = try await http.postJSON(finalURL, body: body, headers: headers, cookie: cookie)
        guard let root = result.jsonObject else {
            throw ProviderError.api("汽水返回不是 JSON（可能被风控）")
        }
        return root
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func int(_ value: Any?) -> Int { Int(string(value)) ?? 0 }
    private func boolean(_ value: Any?) -> Bool { ["1", "true"].contains(string(value).lowercased()) }

    private func image(_ value: Any?) -> String {
        if let text = value as? String { return text }
        guard let object = value as? [String: Any] else { return "" }
        let uri = string(object["uri"])
        let template = string(object["template_prefix"])
        if !uri.isEmpty, !template.isEmpty, !uri.contains("://") {
            return "https://p3-luna.douyinpic.com/img/\(uri)~\(template)-resize:960:960.png"
        }
        if let urls = object["urls"] as? [String], let first = urls.first(where: { !$0.isEmpty }) {
            return first
        }
        return string(object["url"] ?? object["uri"])
    }

    private static let trackLink = try! NSRegularExpression(pattern: #"qishui\.com/track/([0-9A-Za-z]+)"#)
    private static let playlistLink = try! NSRegularExpression(pattern: #"qishui\.com/playlist/([0-9A-Za-z]+)"#)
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
