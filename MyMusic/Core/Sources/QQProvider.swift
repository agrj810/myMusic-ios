import Foundation
import CodaCore

/// QQ 音乐：搜索、取流、歌词、收藏、个人歌单通过 CodaCore 的原生 QQ 协议实现。
/// 公开接口不需要登录；登录后的 VIP/会员曲目依赖 QQMusicAuth 的 Cookie。
final class QQProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "qq", name: "QQ 音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, recommendedPlaylists: true, playlistSongs: true,
        searchAlbum: true, searchArtist: true, albumSongs: true, parseAlbum: true,
        userPlaylists: true, qrLogin: true,
        playlistCategories: true,
        topLists: true, topListSongs: true, playlistWrite: true, comments: true,
        loginRequired: true, note: "原生 QQ 协议；扫码登录后可取会员曲目、个人歌单与收藏"
    )

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        importCookieIfNeeded(cookie)
        let safeLimit = min(50, max(1, limit))
        let rows = try await MyMusicQQBridge.search(keyword: keyword, limit: safeLimit,
                                                   offset: max(0, page - 1) * safeLimit)
        let songs = rows.compactMap(song(from:))
        return SongSearchPage(songs: songs, page: max(1, page), hasMore: songs.count >= safeLimit)
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        importCookieIfNeeded(cookie)
        let mid = song.extra["qq_mid"] ?? song.nativeID
        guard !mid.isEmpty else { throw ProviderError.badURL }
        let qualityValue: String
        switch quality {
        case .lossless: qualityValue = "lossless"
        case .high: qualityValue = "high"
        case .standard: qualityValue = "standard"
        default: qualityValue = "high"
        }
        let result = try await MyMusicQQBridge.stream(songmid: mid,
                                                      mediaMid: song.extra["qq_media_mid"],
                                                      quality: qualityValue)
        guard let url = result["url"] as? String, !url.isEmpty else {
            throw ProviderError.unavailable
        }
        let bitrate = result["bitrate"] as? Int ?? 0
        let actual: AudioQuality = bitrate >= 900 ? .lossless : (bitrate >= 256 ? .high : .standard)
        if quality != .auto && actual.rank < quality.rank {
            throw ProviderError.api("QQ 音乐返回的音质是 \(actual.label)，达不到 \(quality.label)")
        }
        return PlayableStream(url: url, ext: url.contains(".flac") ? "flac" : "m4a",
                              bitrate: bitrate, quality: actual)
    }

    func invalidateStreams() {
        MyMusicQQBridge.invalidateStreams()
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [AudioQualityOption(quality: .standard, label: "标准"),
         AudioQualityOption(quality: .high, label: "高品质"),
         AudioQualityOption(quality: .lossless, label: "无损")]
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        let mid = song.extra["qq_mid"] ?? song.nativeID
        guard !mid.isEmpty else { throw ProviderError.empty }
        let result = try await MyMusicQQBridge.lyrics(songmid: mid)
        let original = result["original"] ?? ""
        let translation = result["translation"] ?? ""
        guard !original.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: original,
                               translation: translation.isEmpty ? nil : translation)
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1 else { return [] }
        let rows = try await MyMusicQQBridge.userPlaylists()
        return rows.compactMap { row in
            guard let id = row["id"] as? Int, let name = row["name"] as? String else { return nil }
            return PlaylistItem(id: "qq:pl:\(id)", source: "qq", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "QQ 音乐",
                                extra: ["qq_tid": String(id)])
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let raw = id.replacingOccurrences(of: "qq:pl:", with: "")
        guard let tid = Int(raw) else { throw ProviderError.badURL }
        let rows = try await MyMusicQQBridge.playlistSongs(id: tid)
        return rows.compactMap(song(from:))
    }

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.recommendedPlaylists(limit: 30)
        return rows.compactMap { row in
            guard let id = row["id"] as? Int, id > 0,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistItem(id: "qq:pl:\(id)", source: "qq", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "QQ 音乐",
                                extra: ["qq_tid": String(id)])
        }
    }

    struct CloudItem: Identifiable {
        var id: String
        var name: String
        var song: Song?
    }

    func cloudItems(cookie: String) async throws -> [CloudItem] {
        importCookieIfNeeded(cookie)
        guard !cookie.isEmpty else { throw ProviderError.notLoggedIn }
        let result = try await MyMusicQQBridge.cloudEntries()
        let songs = (result["songs"] as? [[String: Any]] ?? []).compactMap(song(from:))
        let files = result["files"] as? [[String: Any]] ?? []
        return files.map { row in
            let fileID = row["fileID"] as? String ?? UUID().uuidString
            let name = row["name"] as? String ?? ""
            let matched = songs.first { $0.name == name }
            return CloudItem(id: fileID, name: name.isEmpty ? (matched?.name ?? "未命名") : name,
                             song: matched)
        }
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.playlistCategories()
        return rows.compactMap { row in
            guard let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistCategory(name: name, source: "qq", group: row["id"] as? String ?? "")
        }
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard let categoryID = Int(id), categoryID > 0 else { return [] }
        let result = try await MyMusicQQBridge.categoryPlaylists(id: categoryID, page: page)
        let rows = result["playlists"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let playlistID = row["id"] as? Int, playlistID > 0,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistItem(id: "qq:pl:\(playlistID)", source: "qq", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "QQ 音乐",
                                extra: ["qq_tid": String(playlistID)])
        }
    }

    // MARK: - 专辑 / 歌手 / 榜单

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        guard page == 1 else { return [] }
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.searchAlbums(keyword: keyword, limit: max(1, limit))
        return rows.compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return AlbumSummary(id: "qq:album:\(id)", name: name, source: "qq",
                                cover: row["cover"] as? String ?? "",
                                artist: row["artist"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0)
        }
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1 else { return [] }
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.searchArtists(keyword: keyword, limit: max(1, limit))
        return rows.compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistItem(id: "qq:artist:\(id)", source: "qq", name: name,
                                cover: row["cover"] as? String ?? "",
                                creator: "QQ 音乐", extra: ["artist_id": id])
        }
    }

    func artistSongs(cookie: String, id: String) async throws -> [Song] {
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.artistSongs(mid: id, name: "", limit: 120)
        return rows.compactMap(song(from:))
    }

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.albumSongs(mid: id)
        return rows.compactMap(song(from:))
    }

    func parseAlbum(cookie: String, link: String) async throws -> CollectionResult {
        let raw: String
        if let range = link.range(of: "/albumDetail/") {
            raw = String(link[range.upperBound...])
        } else if let range = link.range(of: "albummid=") {
            raw = String(link[range.upperBound...])
        } else {
            throw ProviderError.badURL
        }
        let noQuery = raw.components(separatedBy: "?").first ?? raw
        let mid = noQuery.components(separatedBy: "&").first ?? noQuery
        guard !mid.isEmpty, mid.range(of: #"^[0-9A-Za-z]+$"#, options: .regularExpression) != nil else {
            throw ProviderError.badURL
        }
        let summary = AlbumSummary(id: "qq:album:\(mid)", name: "QQ 音乐专辑",
                                   source: "qq", artist: "")
        return CollectionResult(kind: .album, album: summary,
                                songs: try await albumSongs(cookie: cookie, id: mid))
    }

    func topLists(cookie: String) async throws -> [TopList] {
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.topLists()
        return rows.compactMap { row in
            guard let id = row["id"] as? Int, let name = row["name"] as? String, !name.isEmpty else { return nil }
            return TopList(id: "qq:top:\(id)", name: name, source: "qq",
                           cover: row["cover"] as? String ?? "",
                           updateFrequency: row["subTitle"] as? String ?? "")
        }
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        guard let topid = Int(id.replacingOccurrences(of: "qq:top:", with: "")) else {
            throw ProviderError.badURL
        }
        importCookieIfNeeded(cookie)
        let rows = try await MyMusicQQBridge.topListSongs(topid: topid, limit: 100)
        return rows.compactMap(song(from:))
    }

    // MARK: - 歌单写入

    func playlistWritable(cookie: String, id: String) async throws -> Bool? {
        importCookieIfNeeded(cookie)
        guard MyMusicQQBridge.isLoggedIn else { return false }
        return id.hasPrefix("qq:pl:")
    }

    func addSong(cookie: String, playlistID: String, song: Song) async throws {
        importCookieIfNeeded(cookie)
        guard let tid = Int(playlistID.replacingOccurrences(of: "qq:pl:", with: "")) else {
            throw ProviderError.badURL
        }
        guard let songID = Int(song.extra["qq_songid"] ?? ""), songID > 0 else {
            throw ProviderError.unsupported("加入 QQ 歌单（缺 songid）")
        }
        try await MyMusicQQBridge.updatePlaylistTracks(tid: tid, songIDs: [songID], adding: true)
    }

    func removeSong(cookie: String, playlistID: String, song: Song) async throws {
        importCookieIfNeeded(cookie)
        guard let tid = Int(playlistID.replacingOccurrences(of: "qq:pl:", with: "")) else {
            throw ProviderError.badURL
        }
        guard let songID = Int(song.extra["qq_songid"] ?? ""), songID > 0 else {
            throw ProviderError.unsupported("移出 QQ 歌单（缺 songid）")
        }
        try await MyMusicQQBridge.updatePlaylistTracks(tid: tid, songIDs: [songID], adding: false)
    }

    func createLogin(type: String) async throws -> QRLoginSession {
        let channel = type.split(separator: ":").last.map(String.init) ?? "qq"
        AppLog.shared.info("登录", "QQ 二维码请求中 channel=\(channel)")
        do {
            let image = try await MyMusicQQBridge.qrImageBase64(channel: channel)
            guard !image.isEmpty else { throw ProviderError.api("QQ 二维码内容为空") }
            AppLog.shared.info("登录", "QQ 二维码已生成 \(image.count) bytes")
            let id = channel == "qqmusic" ? "qqmusic-qr-\(UUID().uuidString)" : "qq-qr-\(UUID().uuidString)"
            return QRLoginSession(sessionID: id, qrImage: image, qrURL: "",
                                  expiresAt: Date().addingTimeInterval(180))
        } catch {
            AppLog.shared.error("登录", "QQ 二维码生成失败", error)
            throw error
        }
    }

    func checkLogin(sessionID: String) async throws -> QRLoginResult {
        let channel = sessionID.hasPrefix("qqmusic-") ? "qqmusic" : "qq"
        let value: [String: String]
        do {
            value = try await MyMusicQQBridge.pollQR(channel: channel)
        } catch {
            AppLog.shared.warning("登录", "QQ 轮询失败：\(AppLog.describe(error))")
            throw error
        }
        if value["state"] == "scanned" {
            AppLog.shared.info("登录", "QQ 二维码已扫码，等待手机确认")
        }
        if value["state"] == "confirmed" {
            AppLog.shared.info("登录", "QQ 登录成功")
        }
        if value["state"] == "failed" {
            AppLog.shared.error("登录", "QQ 登录失败：\(value["message"] ?? "未知原因")")
        }
        switch value["state"] {
        case "waiting": return QRLoginResult(state: .waiting, message: "等待扫码")
        case "scanned": return QRLoginResult(state: .scanned, message: "已扫码，请在手机上确认")
        case "expired": return QRLoginResult(state: .expired, message: "二维码已过期，请刷新")
        case "failed": return QRLoginResult(state: .failed, message: value["message"] ?? "QQ 登录失败")
        case "confirmed":
            let cookie = value["cookie"] ?? ""
            guard !cookie.isEmpty else { return QRLoginResult(state: .failed, message: "登录成功但未拿到 Cookie") }
            return QRLoginResult(state: .confirmed, cookie: cookie, message: "登录成功")
        default: return QRLoginResult(state: .waiting, message: "等待扫码")
        }
    }

    func cancelLogin(sessionID: String) {
        guard sessionID.hasPrefix("qqmusic-") else { return }
        Task { await MyMusicQQBridge.cancelLogin(channel: "qqmusic") }
    }

    func logout() async {
        MyMusicQQBridge.logout()
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        guard let songID = Int(song.extra["qq_songid"] ?? ""), !song.nativeID.isEmpty else {
            throw ProviderError.unsupported("收藏（缺 songid）")
        }
        try await MyMusicQQBridge.like(songID: songID, songmid: song.nativeID, liked: true)
        return song.nativeID
    }

    func uncollectTrack(cookie: String, song: Song) async throws -> String? {
        guard let songID = Int(song.extra["qq_songid"] ?? ""), !song.nativeID.isEmpty else {
            throw ProviderError.unsupported("取消收藏（缺 songid）")
        }
        try await MyMusicQQBridge.like(songID: songID, songmid: song.nativeID, liked: false)
        return song.nativeID
    }

    func comments(cookie: String, song: Song, page: Int, limit: Int) async throws -> SongCommentPage {
        importCookieIfNeeded(cookie)
        guard let songID = Int(song.extra["qq_songid"] ?? ""), songID > 0 else {
            throw ProviderError.unsupported("QQ 评论（缺 songid）")
        }
        let result = try await MyMusicQQBridge.comments(songID: songID, page: page, limit: limit)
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
        importCookieIfNeeded(cookie)
        guard !cookie.isEmpty || MyMusicQQBridge.isLoggedIn else { throw ProviderError.loginRequired }
        return ProviderAccount(nickname: MyMusicQQBridge.nickname.isEmpty ? "QQ 音乐用户" : MyMusicQQBridge.nickname,
                               detail: "QQ 音乐")
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        let raw: String
        if let range = link.range(of: "/songDetail/") {
            raw = String(link[range.upperBound...])
        } else if let range = link.range(of: "songmid=") {
            raw = String(link[range.upperBound...])
        } else {
            throw ProviderError.badURL
        }
        let noQuery = raw.components(separatedBy: "?").first ?? raw
        let mid = noQuery.components(separatedBy: "&").first ?? noQuery
        guard !mid.isEmpty, mid.range(of: #"^[0-9A-Za-z]+$"#, options: .regularExpression) != nil else {
            throw ProviderError.badURL
        }
        return Song(id: "qq:\(mid)", source: "qq", nativeID: mid, name: "QQ 音乐曲目",
                    link: link, extra: ["qq_mid": mid])
    }

    private func importCookieIfNeeded(_ cookie: String) {
        guard !cookie.isEmpty, cookie != MyMusicQQBridge.cookieHeader else { return }
        MyMusicQQBridge.importCookie(cookie)
    }

    private func song(from row: [String: Any]) -> Song? {
        guard let mid = row["mid"] as? String, !mid.isEmpty,
              let name = row["name"] as? String, !name.isEmpty else { return nil }
        let songID = row["id"] as? Int ?? 0
        return Song(id: "qq:\(mid)", source: "qq", nativeID: mid, name: name,
                    artist: row["artist"] as? String ?? "",
                    album: row["album"] as? String ?? "",
                    cover: row["cover"] as? String ?? "",
                    durationMS: row["durationMS"] as? Int ?? 0,
                    fee: row["fee"] as? Int ?? 0,
                    link: "https://y.qq.com/n/ryqq/songDetail/\(mid)",
                    extra: ["qq_mid": mid,
                            "qq_media_mid": row["mediaMid"] as? String ?? "",
                            "qq_songid": String(songID)])
    }
}
