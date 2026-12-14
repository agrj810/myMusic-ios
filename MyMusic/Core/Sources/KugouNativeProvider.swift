import Foundation
import CodaCore

/// 酷狗原生协议：复用 CodaCore 的 KugouMusicAPI，覆盖搜索、取流、歌词、账号歌单与歌单读取。
/// 公开搜索仍保留 `KugouProvider` 作为兜底；本类注册在同 id 上，优先使用原生结果。
final class KugouNativeProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "kugou", name: "酷狗音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, recommendedPlaylists: true, playlistSongs: true,
        searchAlbum: true, searchArtist: true, albumSongs: true, parseAlbum: true,
        userPlaylists: true, qrLogin: true, playlistCategories: true,
        topLists: true, topListSongs: true, playlistWrite: true, comments: true,
        loginRequired: false, note: "原生酷狗协议；登录后可取会员音质、个人歌单与收藏"
    )

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        guard page == 1 else { return SongSearchPage(songs: [], page: page, hasMore: false) }
        let safeLimit = min(50, max(1, limit))
        let rows = try await MyMusicKugouBridge.search(keyword: keyword, limit: safeLimit)
        let songs = rows.compactMap(song(from:))
        return SongSearchPage(songs: songs, page: 1, hasMore: songs.count >= safeLimit)
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        let qualityValue: String
        switch quality {
        case .lossless: qualityValue = "lossless"
        case .high: qualityValue = "high"
        case .standard: qualityValue = "standard"
        default: qualityValue = "high"
        }
        let result = try await MyMusicKugouBridge.stream(song: row(from: song), quality: qualityValue)
        guard let url = result["url"] as? String, !url.isEmpty else { throw ProviderError.unavailable }
        let served = (result["quality"] as? String).flatMap(AudioQuality.init(rawValue:)) ?? quality
        let actual = served == .auto ? (quality == .auto ? .high : quality) : served
        if quality != .auto && actual.rank < quality.rank {
            throw ProviderError.api("酷狗返回的音质是 \(actual.label)，达不到 \(quality.label)")
        }
        let ext = url.contains(".flac") ? "flac" : (url.contains(".m4a") ? "m4a" : "mp3")
        return PlayableStream(url: url, ext: ext,
                              bitrate: actual == .lossless ? 999 : (actual == .high ? 320 : 128),
                              quality: actual)
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let text = try await MyMusicKugouBridge.lyrics(song: row(from: song))
        guard !text.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: text, translation: nil)
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1 else { return [] }
        let rows = try await MyMusicKugouBridge.userPlaylists()
        return rows.compactMap { row in
            guard let id = row["id"] as? Int, let name = row["name"] as? String else { return nil }
            return PlaylistItem(id: "kugou:pl:\(id)", source: "kugou", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "酷狗音乐",
                                extra: ["kugou_list_id": String(id)])
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let raw = id.replacingOccurrences(of: "kugou:pl:", with: "")
            .replacingOccurrences(of: "specialid=", with: "")
        guard let listID = Int(raw) else { throw ProviderError.badURL }
        do {
            let rows = try await MyMusicKugouBridge.playlistSongs(id: listID)
            let songs = rows.compactMap(song(from:))
            if !songs.isEmpty { return songs }
        } catch {
            AppLog.shared.warning("酷狗", "原生歌单读取失败，改用公开接口：\(AppLog.describe(error))")
        }
        // 桥接协议被风控/未登录时，公开的 mobilecdn 接口还能给出曲目。
        return try await KugouProvider().playlistSongs(cookie: cookie, id: raw)
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        let url = "http://mobilecdnbj.kugou.com/api/v3/tag/list?pid=0&apiver=2&plat=0"
        let result = try await http.get(url, headers: [
            "Referer": "https://m.kugou.com/",
            "User-Agent": mobileUA
        ], cookie: cookie)
        guard let root = result.jsonObject,
              intValue(root["status"]) == 1,
              let data = root["data"] as? [String: Any],
              let groups = data["info"] as? [[String: Any]] else {
            throw ProviderError.api("酷狗歌单分类接口异常")
        }
        var values: [PlaylistCategory] = []
        for group in groups {
            let groupName = stringValue(group["name"]).trimmingCharacters(in: .whitespaces)
            let groupID = intValue(group["id"])
            guard groupID > 0, !groupName.isEmpty else { continue }
            values.append(PlaylistCategory(name: groupName, source: "kugou", group: "\(groupID):0"))
            for child in group["children"] as? [[String: Any]] ?? [] {
                let childID = intValue(child["id"])
                let name = stringValue(child["name"]).trimmingCharacters(in: .whitespaces)
                guard childID > 0, !name.isEmpty else { continue }
                values.append(PlaylistCategory(name: name, source: "kugou",
                                               group: "\(childID):\(intValue(child["special_tag_id"]))"))
            }
        }
        if values.isEmpty { throw ProviderError.empty }
        return values
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let parts = id.split(separator: ":")
        guard let category = parts.first.map(String.init), let categoryID = Int(category), categoryID > 0 else {
            throw ProviderError.badURL
        }
        let tagID = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        let size = min(50, max(1, limit))
        let url = "http://mobilecdnbj.kugou.com/api/v3/tag/specialList?" + ProviderHTTP.query([
            ("plat", "0"), ("page", String(max(1, page))), ("tagid", String(tagID)),
            ("pagesize", String(size)), ("ugc", "1"), ("id", String(categoryID)), ("sort", "2")
        ])
        let result = try await http.get(url, headers: [
            "Referer": "https://m.kugou.com/",
            "User-Agent": mobileUA
        ], cookie: cookie)
        guard let root = result.jsonObject,
              intValue(root["status"]) == 1,
              let data = root["data"] as? [String: Any],
              let rows = data["info"] as? [[String: Any]] else {
            throw ProviderError.api("酷狗分类歌单接口异常")
        }
        return rows.compactMap { row in
            let specialID = intValue(row["specialid"])
            let globalID = stringValue(row["global_specialid"])
            let listID = specialID > 0 ? String(specialID) : globalID
            let name = stringValue(row["specialname"]).trimmingCharacters(in: .whitespaces)
            guard !listID.isEmpty, !name.isEmpty else { return nil }
            return PlaylistItem(id: "kugou:pl:\(listID)", source: "kugou", name: name,
                                cover: stringValue(row["imgurl"]).replacingOccurrences(of: "{size}", with: "240"),
                                trackCount: intValue(row["songcount"]),
                                playCount: intValue(row["playcount"]),
                                creator: stringValue(row["username"]).isEmpty
                                    ? stringValue(row["singername"]) : stringValue(row["username"]),
                                intro: stringValue(row["intro"]),
                                link: "https://www.kugou.com/yy/special/single/\(listID).html")
        }
    }

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let rows = try await MyMusicKugouBridge.searchPlaylists(keyword: keyword, page: page, limit: limit)
        return rows.compactMap { row in
            guard let id = row["id"] as? Int, id > 0,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistItem(id: "kugou:pl:\(id)", source: "kugou", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "酷狗音乐",
                                extra: ["kugou_list_id": String(id)])
        }
    }

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        let rows = try await MyMusicKugouBridge.recommendedPlaylists(limit: 20)
        return rows.compactMap { row in
            guard let id = row["id"] as? Int, id > 0,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistItem(id: "kugou:pl:\(id)", source: "kugou", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "酷狗音乐",
                                extra: ["kugou_list_id": String(id)])
        }
    }

    // MARK: - 专辑 / 歌手 / 榜单

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        guard page == 1 else { return [] }
        let rows = try await MyMusicKugouBridge.searchAlbums(keyword: keyword, limit: max(1, limit))
        return rows.compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return AlbumSummary(id: "kugou:album:\(id)", name: name, source: "kugou",
                                cover: row["cover"] as? String ?? "",
                                artist: row["artist"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0)
        }
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1 else { return [] }
        let rows = try await MyMusicKugouBridge.searchArtists(keyword: keyword, limit: max(1, limit))
        return rows.compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistItem(id: "kugou:artist:\(id)", source: "kugou", name: name,
                                cover: row["cover"] as? String ?? "",
                                creator: "酷狗音乐", extra: ["artist_id": id])
        }
    }

    func artistSongs(cookie: String, id: String) async throws -> [Song] {
        let rows = try await MyMusicKugouBridge.artistSongs(authorID: id, limit: 120)
        return rows.compactMap(song(from:))
    }

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        let rows = try await MyMusicKugouBridge.albumSongs(albumID: id)
        return rows.compactMap(song(from:))
    }

    func parseAlbum(cookie: String, link: String) async throws -> CollectionResult {
        let raw: String
        if let range = link.range(of: "/album/") {
            raw = String(link[range.upperBound...])
        } else if let range = link.range(of: "albumid=") {
            raw = String(link[range.upperBound...])
        } else {
            throw ProviderError.badURL
        }
        let noQuery = raw.components(separatedBy: "?").first ?? raw
        let albumID = noQuery.components(separatedBy: "&").first ?? noQuery
        guard !albumID.isEmpty, albumID.allSatisfy({ $0.isNumber }) else { throw ProviderError.badURL }
        let summary = AlbumSummary(id: "kugou:album:\(albumID)", name: "酷狗专辑",
                                   source: "kugou", artist: "")
        return CollectionResult(kind: .album, album: summary,
                                songs: try await albumSongs(cookie: cookie, id: albumID))
    }

    func topLists(cookie: String) async throws -> [TopList] {
        let rows = try await MyMusicKugouBridge.topLists(limit: 20)
        return rows.compactMap { row in
            guard let id = row["id"] as? Int, let name = row["name"] as? String, !name.isEmpty else { return nil }
            return TopList(id: "kugou:top:\(id)", name: name, source: "kugou",
                           cover: row["cover"] as? String ?? "",
                           updateFrequency: row["updateFrequency"] as? String ?? "")
        }
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        guard let rankID = Int(id.replacingOccurrences(of: "kugou:top:", with: "")) else {
            throw ProviderError.badURL
        }
        let rows = try await MyMusicKugouBridge.topListSongs(rankID: rankID, limit: 100)
        return rows.compactMap(song(from:))
    }

    // MARK: - 歌单写入

    func playlistWritable(cookie: String, id: String) async throws -> Bool? {
        guard MyMusicKugouBridge.isLoggedIn else { return false }
        return id.hasPrefix("kugou:pl:")
    }

    func addSong(cookie: String, playlistID: String, song: Song) async throws {
        guard let listID = Int(playlistID.replacingOccurrences(of: "kugou:pl:", with: "")) else {
            throw ProviderError.badURL
        }
        try await MyMusicKugouBridge.addPlaylistSongs(listID: listID, rows: [row(from: song)])
    }

    func removeSong(cookie: String, playlistID: String, song: Song) async throws {
        guard let listID = Int(playlistID.replacingOccurrences(of: "kugou:pl:", with: "")) else {
            throw ProviderError.badURL
        }
        try await MyMusicKugouBridge.deletePlaylistSongs(listID: listID, rows: [row(from: song)])
    }


    func parseSong(cookie: String, link: String) async throws -> Song {
        guard let range = link.range(of: "hash=") else { throw ProviderError.badURL }
        let raw = String(link[range.upperBound...])
        let hash = raw.components(separatedBy: "&").first ?? raw
        guard !hash.isEmpty, hash.range(of: #"^[0-9A-Za-z]+$"#, options: .regularExpression) != nil else {
            throw ProviderError.badURL
        }
        return Song(id: "kugou:\(hash)", source: "kugou", nativeID: hash,
                    name: "酷狗音乐曲目", link: link, extra: ["hash": hash])
    }

    func createLogin(type: String) async throws -> QRLoginSession {
        AppLog.shared.info("登录", "酷狗二维码请求中")
        do {
            let qr = try await MyMusicKugouBridge.qrPayload()
            guard let key = qr["key"], !key.isEmpty else {
                throw ProviderError.api("酷狗二维码生成失败")
            }
            let image = qr["image"] ?? ""
            AppLog.shared.info("登录", "酷狗二维码已生成 key=\(key.prefix(8)) image=\(image.count) bytes")
            return QRLoginSession(sessionID: key,
                                  qrImage: image,
                                  qrURL: qr["url"] ?? "",
                                  expiresAt: Date().addingTimeInterval(180))
        } catch {
            AppLog.shared.error("登录", "酷狗二维码生成失败", error)
            throw error
        }
    }

    func checkLogin(sessionID: String) async throws -> QRLoginResult {
        let value: [String: String]
        do {
            value = try await MyMusicKugouBridge.pollQR(key: sessionID)
        } catch {
            AppLog.shared.warning("登录", "酷狗轮询失败：\(AppLog.describe(error))")
            throw error
        }
        if value["state"] == "scanned" {
            AppLog.shared.info("登录", "酷狗二维码已扫码，等待手机确认")
        }
        if value["state"] == "confirmed" {
            AppLog.shared.info("登录", "酷狗登录成功")
        }
        if value["state"] == "failed" {
            AppLog.shared.error("登录", "酷狗登录失败：\(value["message"] ?? "未知原因")")
        }
        switch value["state"] {
        case "waiting": return QRLoginResult(state: .waiting, message: "等待扫码")
        case "scanned": return QRLoginResult(state: .scanned, message: "已扫码，请在手机上确认")
        case "expired": return QRLoginResult(state: .expired, message: "二维码已过期，请刷新")
        case "failed": return QRLoginResult(state: .failed, message: value["message"] ?? "酷狗登录失败")
        case "confirmed":
            let cookie = value["cookie"] ?? ""
            return QRLoginResult(state: .confirmed, cookie: cookie, message: "登录成功")
        default: return QRLoginResult(state: .waiting, message: "等待扫码")
        }
    }

    func logout() async {
        MyMusicKugouBridge.logout()
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        throw ProviderError.unsupported("酷狗收藏写入")
    }

    func comments(cookie: String, song: Song, page: Int, limit: Int) async throws -> SongCommentPage {
        let mixSongID = song.extra["mix_song_id"].flatMap { $0.isEmpty || $0 == "0" ? nil : $0 }
            ?? song.extra["album_audio_id"] ?? ""
        let hash = song.extra["hash"].flatMap { $0.isEmpty ? nil : $0 } ?? song.nativeID
        let result = try await MyMusicKugouBridge.comments(mixSongID: mixSongID,
                                                           hash: hash,
                                                           page: page,
                                                           limit: limit)
        let rows = result["comments"] as? [[String: Any]] ?? []
        let total = result["total"] as? Int ?? 0
        let comments = rows.compactMap { row -> SongComment? in
            guard let id = row["id"] as? String, let content = row["content"] as? String else { return nil }
            return SongComment(id: id,
                               user: row["nickname"] as? String ?? "",
                               avatar: row["avatar"] as? String ?? "",
                               content: content,
                               time: String(row["time"] as? Int ?? 0),
                               likedCount: row["likedCount"] as? Int ?? 0)
        }
        return SongCommentPage(comments: comments, page: page,
                               hasMore: page * limit < total, total: total)
    }

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        guard !cookie.isEmpty else { throw ProviderError.loginRequired }
        return ProviderAccount(nickname: MyMusicKugouBridge.nickname.isEmpty ? "酷狗用户" : MyMusicKugouBridge.nickname,
                               detail: "酷狗音乐")
    }

    private func song(from row: [String: Any]) -> Song? {
        guard let id = row["id"] as? Int, let name = row["name"] as? String, !name.isEmpty,
              let hash = row["hash"] as? String, !hash.isEmpty else { return nil }
        var extra: [String: String] = [
            "hash": hash,
            "kugou_id": String(id),
            "album_audio_id": row["albumAudioId"] as? String ?? "",
            "mix_song_id": row["mixSongID"] as? String ?? "",
            "album_id": row["albumID"] as? String ?? ""
        ]
        if let hashes = row["qualityHashes"] as? [String: String],
           let data = try? JSONSerialization.data(withJSONObject: hashes) {
            extra["quality_hashes"] = String(data: data, encoding: .utf8)
        }
        return Song(id: "kugou:\(hash)", source: "kugou", nativeID: hash,
                    name: name, artist: row["artist"] as? String ?? "",
                    album: row["album"] as? String ?? "",
                    cover: row["cover"] as? String ?? "",
                    durationMS: row["durationMS"] as? Int ?? 0,
                    fee: row["fee"] as? Int ?? 0,
                    link: "https://www.kugou.com/song/#hash=\(hash)",
                    extra: extra)
    }

    private func row(from song: Song) -> [String: Any] {
        var row: [String: Any] = [
            "id": Int(song.extra["kugou_id"] ?? "") ?? 0,
            "name": song.name,
            "artist": song.artist,
            "album": song.album,
            "cover": song.cover,
            "durationMS": song.durationMS,
            "fee": song.fee,
            "hash": song.extra["hash"] ?? song.nativeID
        ]
        if let value = song.extra["album_audio_id"], !value.isEmpty { row["albumAudioId"] = value }
        if let value = song.extra["mix_song_id"], !value.isEmpty { row["mixSongID"] = value }
        if let value = song.extra["album_id"], !value.isEmpty { row["albumID"] = value }
        if let value = song.extra["quality_hashes"],
           let data = value.data(using: .utf8),
           let hashes = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            row["qualityHashes"] = hashes
        }
        return row
    }

    private let http = ProviderHTTP.shared
    private let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148"

    private func stringValue(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private func intValue(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) ?? 0 }
        return 0
    }
}
