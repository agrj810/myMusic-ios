import Foundation

/// music.op.wiki（MHub）聚合音源。
///
/// 上游把它当作多平台兜底：服务端搜索后会按平台给出曲目，播放时逐首准备音频。
/// 这里先移植搜索、平台列表、取流、歌词、推荐与热歌；账号歌单写入在后续阶段补齐。
final class MHubProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "mhub",
        name: "music.op.wiki",
        search: true,
        download: true,
        lyrics: true,
        parseSong: true,
        recommendedPlaylists: true,
        playlistSongs: true,
        parsePlaylist: true,
        albumSongs: true,
        parseAlbum: true,
        userPlaylists: true,
        passwordLogin: true,
        playlistCategories: true,
        hotSongs: true,
        note: "多平台兜底源；登录后同步并修改自己的歌单"
    )

    private let base = "https://music.op.wiki"
    private let http = ProviderHTTP.shared
    private let lock = NSLock()
    private var platformCache: (Date, [Platform])?
    private var preparedCache: [String: Prepared] = [:]

    private struct Platform: Sendable {
        let id: String
        let label: String
    }

    private struct Prepared: Sendable {
        let url: String
        let ext: String
        let bitrate: Int
        let quality: AudioQuality
        let at: Date
    }

    private struct TaskHandle: Sendable {
        let statusURL: String
        let audioURL: String
    }

    private static let fallbackPlatforms: [Platform] = [
        .init(id: "applemusic", label: "Apple Music"),
        .init(id: "youtubemusic", label: "YouTube Music"),
        .init(id: "netease", label: "网易云"),
        .init(id: "tencent", label: "QQ 音乐"),
        .init(id: "bilibili", label: "Bilibili"),
        .init(id: "spotify", label: "Spotify"),
    ]

    // MARK: - 搜索

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        guard page == 1, !keyword.isEmpty else { return SongSearchPage(songs: [], page: page, hasMore: false) }
        let platforms = await loadPlatforms()
        let perPlatform = max(1, min(10, limit))
        let batches = await withTaskGroup(of: [Song].self) { group -> [[Song]] in
            for platform in platforms {
                group.addTask { [weak self] in
                    guard let self else { return [] }
                    return (try? await self.searchPlatformSongs(platform: platform.id, keyword: keyword, limit: perPlatform)) ?? []
                }
            }
            var values: [[Song]] = []
            for await songs in group { values.append(songs) }
            return values
        }
        let merged = batches.flatMap { $0 }
        return SongSearchPage(songs: merged, page: 1, hasMore: merged.count >= limit)
    }

    private func loadPlatforms() async -> [Platform] {
        if let values = cachedPlatforms() { return values }
        let result = try? await http.get("\(base)/api/v1/platforms", headers: ["Accept": "application/json"])
        var parsed: [Platform] = []
        if let array = result?.jsonArray {
            parsed = array.compactMap { object in
                guard let id = object["id"] as? String, !id.isEmpty else { return nil }
                return Platform(id: id, label: object["label"] as? String ?? id)
            }
        }
        let values = parsed.isEmpty ? Self.fallbackPlatforms : parsed
        storePlatforms(values)
        return values
    }

    private func cachedPlatforms() -> [Platform]? {
        lock.lock(); defer { lock.unlock() }
        guard let cache = platformCache, Date().timeIntervalSince(cache.0) < 6 * 3600 else { return nil }
        return cache.1
    }

    private func storePlatforms(_ values: [Platform]) {
        lock.lock(); platformCache = (Date(), values); lock.unlock()
    }

    func searchPlatformSongs(platform: String, keyword: String, limit: Int) async throws -> [Song] {
        let url = "\(base)/api/v1/search?platform=\(ProviderHTTP.encode(platform))&q=\(ProviderHTTP.encode(keyword))&limit=\(limit)"
        let result = try await http.get(url, headers: ["Accept": "application/json"])
        guard let array = result.jsonArray else { return [] }
        return array.compactMap { object in
            guard let native = object["id"] as? String, !native.isEmpty else { return nil }
            let title = (object["song"] as? String) ?? (object["title"] as? String) ?? ""
            let artist = (object["singer"] as? String) ?? (object["artist"] as? String) ?? ""
            let cover = object["cover"] as? String ?? ""
            return Song(
                id: "mhub:\(platform):\(native)",
                source: "mhub",
                nativeID: native,
                name: title,
                artist: artist,
                cover: cover,
                ext: "m4a",
                link: songLink(platform: platform, id: native),
                extra: ["platform": platform]
            )
        }
    }

    // MARK: - 取流

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let platform = song.extra["platform"] ?? "applemusic"
        let key = "\(platform):\(song.nativeID)"
        if quality != .auto && ![.standard, .high, .lossless].contains(quality) {
            throw ProviderError.unsupported("music.op.wiki \(quality.label)")
        }
        if let cached = cachedPrepared(key: key, quality: quality) {
            return PlayableStream(url: cached.url, ext: cached.ext, bitrate: cached.bitrate,
                                  quality: cached.quality)
        }

        let handle = try await createPlayback(platform: platform, song: song)
        let prepared = try await awaitPlayback(handle)
        storePrepared(key: key, value: prepared)
        if quality != .auto && prepared.quality.rank < quality.rank {
            throw ProviderError.api("music.op.wiki 返回的音质是 \(prepared.quality.label)，达不到 \(quality.label)")
        }
        return PlayableStream(url: prepared.url, ext: prepared.ext, bitrate: prepared.bitrate,
                              quality: prepared.quality)
    }

    func invalidateStreams() {
        lock.lock(); preparedCache.removeAll(); lock.unlock()
    }

    private func cachedPrepared(key: String, quality: AudioQuality) -> Prepared? {
        lock.lock(); defer { lock.unlock() }
        guard let cached = preparedCache[key],
              Date().timeIntervalSince(cached.at) < 20 * 3600,
              quality == .auto || cached.quality.rank >= quality.rank else { return nil }
        return cached
    }

    private func storePrepared(key: String, value: Prepared) {
        lock.lock(); preparedCache[key] = value; lock.unlock()
    }

    private func createPlayback(platform: String, song: Song) async throws -> TaskHandle {
        let body: [String: Any] = [
            "platform": platform,
            "query": song.nativeID,
            "selected_id": song.nativeID,
            "quality": "high",
            "include_cover": false,
            "title": song.name,
            "artist": song.artist,
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let raw = String(data: data, encoding: .utf8) ?? "{}"
        let result: HTTPResult
        do {
            result = try await http.postJSON("\(base)/api/v1/playbacks", body: raw,
                                             headers: ["Accept": "application/json"])
        } catch let error as ProviderError {
            if case .http(let code, _) = error, code == 429 {
                throw ProviderError.api("music.op.wiki 正在限流，请稍后再试")
            }
            throw error
        }
        guard let root = result.jsonObject else {
            throw ProviderError.api("music.op.wiki 音源准备失败：\(result.text.prefix(160))")
        }
        let playback = root["playback"] as? [String: Any] ?? root
        if (playback["status"] as? String) == "failed" {
            throw ProviderError.api(playback["error"] as? String ?? "音源准备失败")
        }
        let statusPath = (root["status_url"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "/api/v1/playbacks/\((playback["id"] as? String) ?? "")"
        let audioPath = ProviderHTTP.absolute(base, playback["audio_url"] as? String ?? "")
        return TaskHandle(statusURL: ProviderHTTP.absolute(base, statusPath), audioURL: audioPath)
    }

    private func awaitPlayback(_ handle: TaskHandle) async throws -> Prepared {
        let deadline = Date().addingTimeInterval(150)
        var lastURL = handle.audioURL
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let result = try? await http.get(handle.statusURL, headers: ["Accept": "application/json"])
            guard let root = result?.jsonObject else { continue }
            if let audio = root["audio_url"] as? String, !audio.isEmpty {
                lastURL = ProviderHTTP.absolute(base, audio)
            }
            switch root["status"] as? String {
            case "completed":
                let url = ProviderHTTP.absolute(base, (root["audio_url"] as? String) ?? lastURL)
                guard !url.isEmpty else { throw ProviderError.api("音源已就绪但没有播放地址") }
                let ext = normalizedExtension(root["content_type"] as? String, root["format"] as? String)
                let bitrate = normalizedBitrate(root["bitrate"])
                return Prepared(url: url, ext: ext, bitrate: bitrate,
                                quality: quality(ext: ext, bitrate: bitrate), at: Date())
            case "failed":
                throw ProviderError.api(root["error"] as? String ?? "音源准备失败")
            default:
                continue
            }
        }
        throw ProviderError.api("音源准备超时，请稍后重试")
    }

    // MARK: - 歌词 / 推荐

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let platform = song.extra["platform"] ?? "applemusic"
        var query: [(String, String)] = [
            ("platform", platform),
            ("track_id", song.nativeID),
            ("title", song.name),
            ("artist", song.artist),
        ]
        if song.durationMS > 0 { query.append(("duration", String(song.durationMS))) }
        let url = "\(base)/api/v1/lyrics?\(ProviderHTTP.query(query))"
        let result = try await http.get(url, headers: ["Accept": "application/json"])
        guard let root = result.jsonObject else { return LyricDoc() }
        if (root["available"] as? String) == "false" { return LyricDoc() }
        let plain = root["plain"] as? String ?? ""
        guard !plain.isEmpty else { return LyricDoc() }
        return LRCParser.parse(original: plain, translation: nil)
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        var value = id
        if value.hasPrefix("mhub:") { value = String(value.dropFirst(5)) }
        if value.hasPrefix("rec:") { value = String(value.dropFirst(4)) }
        guard !value.isEmpty else { throw ProviderError.api("music.op.wiki 歌单 id 为空") }
        let resolved = try await resolveCollection(url: value)
        return resolved
    }

    private func stringValue(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func resolveCollection(url: String) async throws -> [Song] {
        let request = "\(base)/api/v1/collections/resolve?platform=applemusic&url=\(ProviderHTTP.encode(url))"
        let result = try await http.get(request, headers: ["Accept": "application/json"])
        guard let root = result.jsonObject,
              let items = root["items"] as? [[String: Any]] else {
            throw ProviderError.api("music.op.wiki 歌单解析失败")
        }
        let songs = items.compactMap { item -> Song? in
            let sourceId = stringValue(item["id"])
            guard !sourceId.isEmpty else { return nil }
            let rawPlatform = stringValue(item["platform"])
            let platform = rawPlatform.isEmpty ? "applemusic" : rawPlatform
            let title = stringValue(item["song"])
            let fallbackTitle = stringValue(item["title"])
            let singer = stringValue(item["singer"])
            let fallbackSinger = stringValue(item["artist"])
            return Song(
                id: "mhub:\(platform):\(sourceId)",
                source: "mhub",
                nativeID: sourceId,
                name: title.isEmpty ? fallbackTitle : title,
                artist: singer.isEmpty ? fallbackSinger : singer,
                cover: stringValue(item["cover"]),
                ext: "m4a",
                link: songLink(platform: platform, id: sourceId),
                extra: ["platform": platform]
            )
        }
        if songs.isEmpty { throw ProviderError.empty }
        return songs
    }

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        let url = "\(base)/api/v1/recommendations/home?platform=applemusic&limit=20"
        let result = try await http.get(url, headers: ["Accept": "application/json"])
        guard let root = result.jsonObject,
              let items = root["playlists"] as? [[String: Any]] else { return [] }
        return items.compactMap { object in
            let url = object["url"] as? String ?? ""
            let id = url.isEmpty ? (object["recommendation_id"] as? String ?? "") : url
            guard !id.isEmpty else { return nil }
            return PlaylistItem(
                id: "mhub:rec:\(id)",
                source: "mhub",
                name: object["name"] as? String ?? "推荐歌单",
                cover: object["cover"] as? String ?? "",
                trackCount: 0,
                creator: object["curator"] as? String ?? "music.op.wiki",
                intro: object["description"] as? String ?? "",
                link: url,
                extra: ["platform": "applemusic", "recommend": "1"]
            )
        }
    }

    func hotSongs(cookie: String, limit: Int) async throws -> [Song] {
        try await hotSongs(platform: "applemusic", limit: limit)
    }

    /// 指定平台的推荐歌曲，供 MHubPlatformProvider 使用。
    func hotSongs(platform platformID: String, limit: Int) async throws -> [Song] {
        let url = "\(base)/api/v1/recommendations?platform=\(ProviderHTTP.encode(platformID))&limit=\(max(1, min(50, limit)))"
        let result = try await http.get(url, headers: ["Accept": "application/json"])
        guard let array = result.jsonArray else { return [] }
        return array.compactMap { object in
            guard let native = object["id"] as? String, !native.isEmpty else { return nil }
            let platform = object["platform"] as? String ?? platformID
            return Song(
                id: "mhub:\(platform):\(native)",
                source: "mhub",
                nativeID: native,
                name: object["song"] as? String ?? object["title"] as? String ?? "",
                artist: object["singer"] as? String ?? object["artist"] as? String ?? "",
                cover: object["cover"] as? String ?? "",
                ext: "m4a",
                link: songLink(platform: platform, id: native),
                extra: ["platform": platform]
            )
        }
    }

    // MARK: - 链接解析

    func parseSong(cookie: String, link: String) async throws -> Song {
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = Self.youTubeID(value) {
            return Song(id: "mhub:youtubemusic:\(id)", source: "mhub", nativeID: id, name: "",
                        ext: "m4a", link: "https://music.youtube.com/watch?v=\(id)",
                        extra: ["platform": "youtubemusic"])
        }
        if let id = Self.appleID(value) {
            return Song(id: "mhub:applemusic:\(id)", source: "mhub", nativeID: id, name: "",
                        ext: "m4a", link: value, extra: ["platform": "applemusic"])
        }
        throw ProviderError.badURL
    }

    // MARK: - 工具

    func songLink(platform: String, id: String) -> String {
        switch platform {
        case "applemusic": return "https://music.apple.com/song/\(id)"
        case "youtubemusic": return "https://music.youtube.com/watch?v=\(id)"
        case "netease": return "https://music.163.com/song?id=\(id)"
        case "tencent": return "https://y.qq.com/n/ryqq/songDetail/\(id)"
        case "bilibili": return "https://www.bilibili.com/video/\(id)"
        default: return ""
        }
    }

    private func normalizedExtension(_ contentType: String?, _ format: String?) -> String {
        let type = (contentType ?? "").lowercased()
        if type.contains("flac") { return "flac" }
        if type.contains("mpeg") || type.contains("mp3") { return "mp3" }
        if type.contains("mp4") || type.contains("m4a") { return "m4a" }
        let value = (format ?? "").lowercased()
        return value.isEmpty ? "m4a" : value
    }

    private func normalizedBitrate(_ value: Any?) -> Int {
        let raw: Int
        if let int = value as? Int { raw = int }
        else if let string = value as? String, let int = Int(string) { raw = int }
        else { return 0 }
        return raw > 1000 ? raw / 1000 : raw
    }

    private func quality(ext: String, bitrate: Int) -> AudioQuality {
        if ext == "flac" || bitrate >= 900 { return .lossless }
        if bitrate >= 256 { return .high }
        if bitrate > 0 { return .standard }
        return .auto
    }

    private static func appleID(_ value: String) -> String? {
        let patterns = [
            #"music\.apple\.com/[^\s]*?/song/[^\s/]*/(\d+)"#,
            #"music\.apple\.com/[^\s]*?id=(\d+)"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
               let range = Range(match.range(at: 1), in: value) {
                return String(value[range])
            }
        }
        if value.allSatisfy(\.isNumber), !value.isEmpty { return value }
        return nil
    }

    private static func youTubeID(_ value: String) -> String? {
        let patterns = [#"youtu\.be/([A-Za-z0-9_-]{6,})"#, #"v=([A-Za-z0-9_-]{6,})"#]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
               let range = Range(match.range(at: 1), in: value) {
                return String(value[range])
            }
        }
        return nil
    }
}
