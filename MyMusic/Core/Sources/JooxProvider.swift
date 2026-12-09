import Foundation

/// JOOX iOS 移植。搜索走 openjoox v3；取流与歌词走 openjoox2 track（带 `secret` 签名）。
/// 签名盐与上游 `JooxProvider.kt` 一致：`Jo0x@t3Nc3nT` + 排序参数（percent-encoded）的 MD5。
final class JooxProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "joox", name: "JOOX",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, playlistSongs: true, parsePlaylist: true,
        loginRequired: false
    )

    private let http = ProviderHTTP.shared
    private let country = "sg"
    private let lang = "zh_cn"
    private let home = "https://www.joox.com"
    private let searchAPI = "https://cache.api.joox.com/openjoox/v3/search"
    private let trackAPI = "https://cache.api.joox.com/openjoox2/v1/track"
    private let salt = "Jo0x@t3Nc3nT"
    private let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let result = try await http.get(searchAPI + "?" + ProviderHTTP.query([
            ("country", country), ("lang", lang), ("keyword", keyword)
        ]), headers: ["User-Agent": userAgent], cookie: "")
        guard let root = result.jsonObject, let sections = root["section_list"] as? [[String: Any]] else {
            throw ProviderError.api("JOOX 搜索返回格式异常")
        }
        var songs: [Song] = []
        for section in sections {
            guard let items = section["item_list"] as? [[String: Any]] else { continue }
            for item in items {
                for wrapper in (item["song"] as? [[String: Any]] ?? []) {
                    guard let info = wrapper["song_info"] as? [String: Any],
                          let id = string(info["id"]).nonEmpty else { continue }
                    songs.append(song(info, id: id))
                }
            }
        }
        return SongSearchPage(songs: songs, page: page, hasMore: songs.count >= limit)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let id = Self.songLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 JOOX 歌曲链接")
        }
        let track = try await fetchTrack(cookie: cookie, songID: normalize(id))
        return Song(
            id: track.id, source: "joox", nativeID: track.id, name: track.name,
            artist: track.artist, album: track.album, cover: track.cover,
            durationMS: track.duration * 1000,
            link: "https://www.joox.com/sg/single/\(track.id)", extra: ["songid": track.id]
        )
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let id = song.extra["songid"] ?? song.nativeID
        let track = try await fetchTrack(cookie: cookie, songID: id)
        guard let url = track.urls.first else { throw ProviderError.api("JOOX 没有返回播放地址") }
        return PlayableStream(url: url, ext: "mp3", bitrate: quality == .lossless ? 0 : 320, quality: quality)
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [AudioQualityOption(quality: .high, label: "高品质", detail: "320 kbps")]
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let id = song.extra["songid"] ?? song.nativeID
        let track = try await fetchTrack(cookie: cookie, songID: id)
        guard let text = track.lyric.nonEmpty else { throw ProviderError.empty }
        let decoded = decodeBase64(text) ?? text
        return LRCParser.parse(original: decoded, translation: nil)
    }

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let result = try await http.get(searchAPI + "?" + ProviderHTTP.query([
            ("country", country), ("lang", lang), ("keyword", keyword)
        ]), headers: ["User-Agent": userAgent], cookie: "")
        guard let root = result.jsonObject, let sections = root["section_list"] as? [[String: Any]] else { return [] }
        var playlists: [PlaylistItem] = []
        for section in sections {
            for item in (section["item_list"] as? [[String: Any]] ?? []) {
                guard let editor = item["editor_playlist"] as? [String: Any],
                      let id = string(editor["id"]).nonEmpty else { continue }
                playlists.append(PlaylistItem(
                    id: id, source: "joox", name: string(editor["name"]),
                    cover: image(editor["images"]), link: "https://www.joox.com/sg/playlist/\(id)"
                ))
            }
        }
        return playlists
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let url = "https://www.joox.com/sg/playlist/\(id)"
        let result = try await http.get(url, headers: ["User-Agent": userAgent], cookie: "")
        guard let data = nextData(from: result.text) else { throw ProviderError.api("JOOX 歌单页面解析失败") }
        let props = data["props"] as? [String: Any]
        let pageProps = props?["pageProps"] as? [String: Any]
        let page = (pageProps?["content"] as? [String: Any])?["page"] as? [String: Any]
        let all = (page?["allPlaylistTracks"] as? [String: Any])
            ?? (pageProps?["allPlaylistTracks"] as? [String: Any])
        let tracks = ((all?["tracks"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
        return tracks.compactMap { item -> Song? in
            guard let trackID = string(item["id"]).nonEmpty else { return nil }
            let artists = (item["artist_list"] as? [[String: Any]] ?? item["artistList"] as? [[String: Any]] ?? [])
                .compactMap { string($0["name"]) }.joined(separator: "、")
            return Song(
                id: trackID, source: "joox", nativeID: trackID,
                name: string(item["name"]).ifEmpty(string(item["title"])),
                artist: artists, album: string(item["album_name"]).ifEmpty(string(item["albumName"])),
                cover: image(item["images"]), durationMS: int(item["play_duration"]) * 1000,
                link: "https://www.joox.com/sg/single/\(trackID)", extra: ["songid": trackID]
            )
        }
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        guard let id = Self.playlistLink.firstGroup(in: link)?.0 else {
            throw ProviderError.api("不是有效的 JOOX 歌单链接")
        }
        let songs = try await playlistSongs(cookie: cookie, id: id)
        let playlist = PlaylistItem(
            id: id, source: "joox", name: "JOOX 歌单", trackCount: songs.count,
            link: "https://www.joox.com/sg/playlist/\(id)"
        )
        return CollectionResult(kind: .playlist, playlist: playlist, songs: songs)
    }

    // MARK: - Track

    private struct Track {
        var id: String
        var name: String
        var artist: String
        var album: String
        var cover: String
        var duration: Int
        var urls: [String]
        var lyric: String
    }

    private func fetchTrack(cookie: String, songID: String) async throws -> Track {
        let id = normalize(songID)
        guard !id.isEmpty else { throw ProviderError.api("JOOX song id 为空") }
        let params: [(String, String)] = [
            ("country", country), ("lang", lang), ("lyric", "1"), ("fs", "1"),
            ("im", "0"), ("uid", "142420656"), ("usk", "2a5d97d05dc8fe238150184eaf3519ad"),
            ("id", id)
        ]
        let joined = params.map { "\($0.0)=\(jooxEncode($0.1))" }.joined(separator: "&")
        let secret = MD5.hash(salt + joined)
        let query = params.dropLast().map { "\($0.0)=\(jooxEncode($0.1))" }.joined(separator: "&")
            + "&secret=" + secret
        let url = "\(trackAPI)/\(id.replacingOccurrences(of: "/", with: "_"))?" + query
        let result = try await http.get(url, headers: [
            "User-Agent": userAgent, "Accept": "application/json, text/plain, */*",
            "Origin": home, "Referer": home + "/"
        ], cookie: cookie)
        guard let root = result.jsonObject, root["name"] != nil else {
            throw ProviderError.api("JOOX track 返回为空")
        }
        let artist = (root["artist_list"] as? [[String: Any]] ?? []).compactMap { string($0["name"]) }.joined(separator: "、")
        let urls = (root["play_url_list"] as? [String] ?? []).map {
            $0.replacingOccurrences(of: "&amp;", with: "&")
        }
        return Track(
            id: string(root["id"]).ifEmpty(id), name: string(root["name"]),
            artist: artist, album: string(root["album_name"]),
            cover: image(root["images"]), duration: int(root["play_duration"]),
            urls: urls, lyric: string(root["lrc_content"])
        )
    }

    // MARK: - 工具

    private func song(_ info: [String: Any], id: String) -> Song {
        let artist = (info["artist_list"] as? [[String: Any]] ?? []).compactMap { string($0["name"]) }.joined(separator: "、")
        return Song(
            id: id, source: "joox", nativeID: id, name: string(info["name"]),
            artist: artist, album: string(info["album_name"]), cover: image(info["images"]),
            durationMS: int(info["play_duration"]) * 1000,
            link: "https://www.joox.com/sg/single/\(id)", extra: ["songid": id]
        )
    }

    private func image(_ value: Any?) -> String {
        guard let list = value as? [[String: Any]], let first = list.first else { return "" }
        return string(first["url"])
    }

    private func nextData(from html: String) -> [String: Any]? {
        guard let match = Self.nextData.firstGroup(in: html)?.0 else { return nil }
        let data = Data(match.utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func normalize(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "%3D", with: "=")
            .replacingOccurrences(of: "%2F", with: "/")
    }

    private func jooxEncode(_ value: String) -> String {
        var output = ""
        for byte in value.utf8 {
            let scalar = Character(UnicodeScalar(byte))
            if scalar.isLetter || scalar.isNumber || "-._~!*'()".contains(scalar) {
                output.append(scalar)
            } else {
                output += String(format: "%%%02X", byte)
            }
        }
        return output
    }

    private func decodeBase64(_ value: String) -> String? {
        let cleaned = value.replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard let data = Data(base64Encoded: cleaned, options: [.ignoreUnknownCharacters]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func int(_ value: Any?) -> Int { Int(string(value)) ?? 0 }

    private static let songLink = try! NSRegularExpression(pattern: #"joox\.com/.*/single/([^/?#]+)"#)
    private static let playlistLink = try! NSRegularExpression(pattern: #"joox\.com/.*/playlist/([^/?#]+)"#)
    private static let nextData = try! NSRegularExpression(pattern: #"<script[^>]*id="__NEXT_DATA__"[^>]*>([\s\S]*?)</script>"#)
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
    func ifEmpty(_ fallback: String) -> String { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : self }
}
