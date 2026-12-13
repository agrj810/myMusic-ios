import Foundation

/// 洛雪兼容音源：对齐 Coda 的 `LXMusicUnblockSource`。
///
/// 洛雪自定义脚本本体是 JS 运行时；这里的目标是用同一批公开解析端点
/// （haitang 的 `wy_song_kw.php` / `kg_song_kw.php`）把网易云、酷狗的歌
/// 换成可直接播放的地址，作为自动换源里的兜底源。搜索和歌词仍借用网易云
/// 的公开接口，因此“洛雪”不会凭空多出一套曲库，只负责取流。
final class LXProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "lx", name: "洛雪音源",
        search: true, download: true, lyrics: true, parseSong: true,
        loginRequired: false,
        note: "洛雪 JS 自定义音源 + HTTP 解析端点；搜索/歌词借用网易云"
    )

    private let http = ProviderHTTP.shared
    private let netease = NeteaseProvider()

    // MARK: - 搜索 / 歌词（借用网易云）

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let page = try await netease.searchSongs(cookie: "", keyword: keyword, page: page, limit: limit)
        return SongSearchPage(songs: page.songs.map(remap), page: page.page, hasMore: page.hasMore)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        remap(try await netease.parseSong(cookie: "", link: link))
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        try await netease.lyrics(cookie: "", song: remapToNetease(song))
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [
            AudioQualityOption(quality: .standard, label: "标准"),
            AudioQualityOption(quality: .high, label: "高音质"),
            AudioQualityOption(quality: .lossless, label: "无损")
        ]
    }

    // MARK: - 取流

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        // 优先用用户导入的洛雪 JS 脚本（JavaScriptCore 直接跑官方脚本），
        // 脚本没配或都失败时再退回内置的 HTTP 解析端点。
        if let js = await LXJSSourceStore.shared.resolve(song: song, quality: quality) {
            return js
        }
        let level = Self.level(for: quality)
        var lastError: Error?
        for platform in platforms(for: song) {
            do {
                if let value = try await resolve(platform: platform, id: platform.id, level: level, song: song) {
                    return value
                }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        throw ProviderError.api("洛雪端点没有返回可播放地址")
    }

    private struct PlatformLookup {
        var kind: String
        var id: String
    }

    private func platforms(for song: Song) -> [PlatformLookup] {
        var values: [PlatformLookup] = []
        let hash = song.extra["hash"] ?? song.extra["kugou_hash"] ?? ""
        if !hash.isEmpty { values.append(.init(kind: "kg", id: hash.uppercased())) }
        if !song.nativeID.isEmpty { values.append(.init(kind: "wy", id: song.nativeID)) }
        return values
    }

    private func resolve(platform: PlatformLookup, id: String, level: String, song: Song) async throws -> PlayableStream? {
        let fileName = platform.kind == "kg" ? "kg_song_kw.php" : "wy_song_kw.php"
        let scripts = LxScriptStore.shared.enabledScripts
        guard !scripts.isEmpty else { throw ProviderError.api("洛雪没有启用任何解析源") }
        for script in scripts {
            guard var components = URLComponents(string: script.baseURL) else { continue }
            let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components.path = "/" + (basePath.isEmpty ? fileName : basePath + "/" + fileName)
            components.queryItems = [
                URLQueryItem(name: "type", value: "json"),
                URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "level", value: level)
            ]
            guard let url = components.url else { continue }
            do {
                let result = try await http.get(url.absoluteString, headers: ["Accept": "application/json"], cookie: "")
                guard let body = result.jsonObject,
                      let code = (body["code"] as? NSNumber)?.intValue, code == 200,
                      let data = body["data"] as? [String: Any],
                      let address = (data["url"] as? String).flatMap(Self.mediaURL),
                      Self.sameRecording(song, candidate: data) else {
                    continue
                }
                let ext = URL(string: address)?.pathExtension.lowercased() ?? ""
                let resolvedQuality: AudioQuality
                if ext == "flac" { resolvedQuality = .lossless }
                else if level == "exhigh" { resolvedQuality = .high }
                else { resolvedQuality = .standard }
                return PlayableStream(url: address, ext: ext, quality: resolvedQuality,
                                      extra: ["lx_endpoint": script.name, "lx_platform": platform.kind,
                                              "lx_level": level])
            } catch {
                continue
            }
        }
        return nil
    }

    private static func level(for quality: AudioQuality) -> String {
        switch quality {
        case .standard, .preview: return "standard"
        case .high: return "exhigh"
        case .lossless, .hires, .spatial, .auto: return "lossless"
        }
    }

    private static func mediaURL(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("http://") { return "https://" + trimmed.dropFirst(7) }
        return trimmed.hasPrefix("https://") ? trimmed : nil
    }

    private static func sameRecording(_ song: Song, candidate: [String: Any]) -> Bool {
        let title = normalize(string(candidate["name"]))
        let artist = normalize(string(candidate["artist"]))
        let wantedTitle = normalize(song.name)
        let wantedArtist = normalize(song.artist)
        guard !title.isEmpty else { return false }
        let titleMatches = title == wantedTitle || title.contains(wantedTitle) || wantedTitle.contains(title)
        guard titleMatches else { return false }
        if artist.isEmpty || wantedArtist.isEmpty { return true }
        let wantedFirst = wantedArtist.split(separator: "、").first.map(String.init) ?? wantedArtist
        return artist.contains(wantedFirst) || wantedFirst.contains(artist)
    }

    private static func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private static func normalize(_ value: String) -> String {
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return String(folded.filter { $0.isLetter || $0.isNumber }).lowercased()
    }

    private func remap(_ song: Song) -> Song {
        var value = song
        value.source = "lx"
        value.id = "lx:\(song.nativeID)"
        value.extra["lx_origin"] = song.source
        value.extra["lx_origin_id"] = song.nativeID
        return value
    }

    private func remapToNetease(_ song: Song) -> Song {
        var value = song
        value.source = "netease"
        value.id = "netease:\(song.nativeID)"
        return value
    }
}
