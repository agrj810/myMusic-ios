import Foundation

/// QQ 音乐 App 扫码（MQTT）是一次性长连接，不像 ptlogin 那样可以无状态轮询。
/// 这里把二维码和后台等待任务收在一起，App 切到 QQ 音乐再切回来也不会丢。
private actor QQMusicAppLoginCoordinator {
    private var qr: QQMusicAdditionalLogin.MusicAppQR?
    private var cookie: String?
    private var errorMessage: String?
    private var task: Task<Void, Never>?

    func create() async throws -> String {
        cancel()
        let value = try await QQMusicAdditionalLogin.createMusicAppQR()
        qr = value
        cookie = nil
        errorMessage = nil
        task = Task { [weak self] in
            do {
                let login = try await QQMusicAdditionalLogin.waitMusicApp(value,
                                                                          onSubscribed: {},
                                                                          onScanned: {})
                await self?.finish(credentials: login.credentials, nickname: login.nickname)
            } catch {
                await self?.fail(error)
            }
        }
        return value.image.base64EncodedString()
    }

    func poll() -> [String: String] {
        if let cookie, !cookie.isEmpty {
            return ["state": "confirmed", "cookie": cookie]
        }
        if let errorMessage {
            return ["state": "failed", "message": errorMessage]
        }
        if qr == nil { return ["state": "expired"] }
        return ["state": "waiting"]
    }

    func cancel() {
        task?.cancel()
        task = nil
        qr = nil
        cookie = nil
        errorMessage = nil
    }

    private func finish(credentials: [String: String], nickname: String) {
        QQMusicAuth.shared.importCookies(credentials, nickname: nickname)
        cookie = QQMusicAuth.shared.cookieHeader
        task = nil
    }

    private func fail(_ error: Error) {
        errorMessage = error.localizedDescription
        task = nil
    }
}

/// myMusic iOS 与 CodaCore 之间的 QQ 音乐桥。
/// CodaCore 内部类型不公开，这里只暴露可跨模块传递的基础类型。
public enum MyMusicQQBridge {
    public static var cookieHeader: String {
        QQMusicAuth.shared.cookieHeader
    }

    public static var isLoggedIn: Bool {
        QQMusicAuth.shared.isLoggedIn
    }

    public static var nickname: String {
        QQMusicAuth.shared.nickname
    }

    private static let appLogin = QQMusicAppLoginCoordinator()

    public static func qrImageBase64(channel: String = "qq") async throws -> String {
        if channel == "qqmusic" {
            return try await appLogin.create()
        }
        let data = try await QQMusicAuth.shared.fetchQRCode()
        return data.base64EncodedString()
    }

    public static func cancelLogin(channel: String) async {
        if channel == "qqmusic" { await appLogin.cancel() }
    }

    public static func pollQR(channel: String = "qq") async throws -> [String: String] {
        if channel == "qqmusic" {
            return await appLogin.poll()
        }
        switch try await QQMusicAuth.shared.poll() {
        case .waiting:
            return ["state": "waiting"]
        case .scanned:
            return ["state": "scanned"]
        case .expired:
            return ["state": "expired"]
        case .error(let message):
            return ["state": "failed", "message": message]
        case .success(let nickname):
            return ["state": "confirmed", "nickname": nickname, "cookie": QQMusicAuth.shared.cookieHeader]
        }
    }

    public static func importCookie(_ header: String) {
        let dict = QQMusicAuth.parseCookieHeader(header)
        guard !dict.isEmpty else { return }
        QQMusicAuth.shared.importCookies(dict, nickname: nil)
    }

    public static func logout() {
        QQMusicAuth.shared.logout()
    }

    public static func search(keyword: String, limit: Int, offset: Int) async throws -> [[String: Any]] {
        let songs = try await QQMusicAPI.shared.searchSongs(keyword: keyword,
                                                            limit: max(1, limit),
                                                            offset: max(0, offset))
        return songs.map { song in
            [
                "id": song.id,
                "mid": song.qqMid ?? "",
                "mediaMid": song.qqMediaMid ?? "",
                "name": song.name,
                "artist": song.artists,
                "album": song.album,
                "cover": song.coverURL?.absoluteString ?? "",
                "durationMS": Int(song.duration * 1000),
                "fee": song.fee
            ]
        }
    }

    public static func stream(songmid: String, mediaMid: String?, quality: String) async throws -> [String: Any] {
        let requested: ProviderAudioQuality
        switch quality {
        case "lossless": requested = .lossless
        case "high": requested = .exhigh
        case "standard": requested = .standard
        default: requested = .exhigh
        }
        guard let result = try await QQMusicAPI.shared.songURLResult(songmid: songmid,
                                                                    mediaMid: mediaMid,
                                                                    quality: requested) else {
            throw NSError(domain: "myMusic.qq", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: "QQ 音乐没有返回播放地址，可能需要会员或登录"])
        }
        return ["url": result.url, "br": result.br, "bitrate": bitrate(for: result.br)]
    }

    public static func lyrics(songmid: String) async throws -> [String: String] {
        let value = try await QQMusicAPI.shared.lyric(songmid: songmid)
        return ["original": value.original ?? "", "translation": value.translation ?? ""]
    }

    public static func favoriteSongs(limit: Int) async throws -> [[String: Any]] {
        let songs = try await QQMusicAPI.shared.favoriteSongs(limit: limit)
        return songs.map(mapSong)
    }

    public static func userPlaylists() async throws -> [[String: Any]] {
        let items = try await QQMusicAPI.shared.userPlaylists(uin: QQMusicAuth.shared.playlistUin)
        return items.map { item in
            [
                "id": item.id,
                "name": item.name,
                "cover": item.coverURL?.absoluteString ?? "",
                "trackCount": item.trackCount,
                "creator": item.creatorName,
                "description": ""
            ]
        }
    }

    public static func playlistSongs(id: Int) async throws -> [[String: Any]] {
        let songs = try await QQMusicAPI.shared.playlistSongs(listID: id)
        return songs.map(mapSong)
    }

    public static func invalidateStreams() {
        QQMusicAPI.shared.discardPlaybackAddresses()
    }

    public static func like(songID: Int, songmid: String, liked: Bool) async throws {
        try await QQMusicAPI.shared.like(songID: songID, songmid: songmid, liked: liked)
    }

    // MARK: - 专辑 / 歌手 / 榜单

    public static func searchAlbums(keyword: String, limit: Int) async throws -> [[String: Any]] {
        let albums = try await QQMusicAPI.shared.searchAlbums(keyword: keyword, limit: max(1, limit))
        return albums.map { album in
            [
                "id": album.id,
                "name": album.name,
                "artist": album.artistName,
                "cover": album.coverURL?.absoluteString ?? "",
                "trackCount": album.trackCount ?? 0
            ]
        }
    }

    public static func searchArtists(keyword: String, limit: Int) async throws -> [[String: Any]] {
        let artists = try await QQMusicAPI.shared.searchArtists(keyword: keyword, limit: max(1, limit))
        return artists.map { artist in
            [
                "id": artist.id,
                "name": artist.name,
                "cover": artist.coverURL?.absoluteString ?? ""
            ]
        }
    }

    public static func artistSongs(mid: String, name: String, limit: Int) async throws -> [[String: Any]] {
        let songs = try await QQMusicAPI.shared.artistHotSongs(mid: mid.isEmpty ? nil : mid,
                                                               name: name,
                                                               limit: max(1, limit))
        return songs.map(mapSong)
    }

    public static func artistAlbums(mid: String, name: String, limit: Int) async throws -> [[String: Any]] {
        let albums = try await QQMusicAPI.shared.artistAlbums(mid: mid.isEmpty ? nil : mid,
                                                              name: name,
                                                              limit: max(1, limit))
        return albums.map { album in
            [
                "id": album.id,
                "name": album.name,
                "artist": album.artistName,
                "cover": album.coverURL?.absoluteString ?? "",
                "trackCount": album.trackCount ?? 0
            ]
        }
    }

    public static func albumSongs(mid: String) async throws -> [[String: Any]] {
        let songs = try await QQMusicAPI.shared.albumSongs(mid: mid)
        return songs.map(mapSong)
    }

    public static func topLists() async throws -> [[String: Any]] {
        let lists = try await QQMusicAPI.shared.topLists()
        return lists.map { list in
            [
                "id": list.id,
                "name": list.name,
                "subTitle": list.subTitle,
                "cover": list.coverURL?.absoluteString ?? ""
            ]
        }
    }

    public static func topListSongs(topid: Int, limit: Int) async throws -> [[String: Any]] {
        let songs = try await QQMusicAPI.shared.topListSongs(topid: topid, limit: max(1, limit))
        return songs.map(mapSong)
    }

    public static func recommendedPlaylists(limit: Int) async throws -> [[String: Any]] {
        let items = try await QQMusicAPI.shared.discoveryPlaylists(limit: max(1, limit))
        return items.map(mapPlaylist)
    }

    // MARK: - QQ 云盘（只读）

    public static func cloudEntries() async throws -> [String: Any] {
        let entries = try await QQMusicAPI.shared.cloudEntries()
        return [
            "songs": entries.compactMap { entry in entry.song.map(mapSong) },
            "files": entries.map { entry in
                ["fileID": entry.fileID, "name": entry.fileName,
                 "playable": entry.song != nil] as [String: Any]
            }
        ]
    }

    // MARK: - 歌单分类

    public static func playlistCategories() async throws -> [[String: Any]] {
        try await QQMusicAPI.shared.playlistCategories().map {
            ["id": String($0.id), "name": $0.name]
        }
    }

    public static func categoryPlaylists(id: Int, page: Int) async throws -> [String: Any] {
        let result = try await QQMusicAPI.shared.categoryPlaylists(id: id, page: max(1, page))
        return ["playlists": result.items.map(mapPlaylist), "hasMore": result.more]
    }

    // MARK: - 评论

    public static func comments(songID: Int, page: Int, limit: Int) async throws -> [String: Any] {
        let result = try await QQMusicAPI.shared.comments(songID: songID,
                                                         limit: max(1, limit),
                                                         pagenum: max(0, page - 1))
        return [
            "comments": result.comments.map(mapComment),
            "total": result.total
        ]
    }

    private static func mapComment(_ item: ProviderSongComment) -> [String: Any] {
        [
            "id": String(item.id),
            "content": item.content,
            "nickname": item.nickname,
            "avatar": item.avatarURL?.absoluteString ?? "",
            "time": Int(item.time.timeIntervalSince1970 * 1000),
            "likedCount": item.likedCount
        ]
    }

    // MARK: - 歌单写入

    public static func createPlaylist(name: String, isPrivate: Bool) async throws -> [String: Any] {
        let item = try await QQMusicAPI.shared.createPlaylist(name: name, isPrivate: isPrivate)
        return mapPlaylist(item)
    }

    public static func updatePlaylistTracks(tid: Int, songIDs: [Int], adding: Bool) async throws {
        try await QQMusicAPI.shared.updatePlaylistTracks(tid: tid, songIDs: songIDs, adding: adding)
    }

    private static func mapPlaylist(_ item: ProviderPlaylist) -> [String: Any] {
        [
            "id": item.id,
            "name": item.name,
            "cover": item.coverURL?.absoluteString ?? "",
            "trackCount": item.trackCount,
            "creator": item.creatorName
        ]
    }

    private static func mapSong(_ song: ProviderSong) -> [String: Any] {
        [
            "id": song.id,
            "mid": song.qqMid ?? "",
            "mediaMid": song.qqMediaMid ?? "",
            "name": song.name,
            "artist": song.artists,
            "album": song.album,
            "cover": song.coverURL?.absoluteString ?? "",
            "durationMS": Int(song.duration * 1000),
            "fee": song.fee
        ]
    }

    private static func bitrate(for br: String) -> Int {
        switch br {
        case "F000": return 999
        case "M800": return 320
        case "C400": return 128
        case "M500": return 128
        default: return 128
        }
    }
}
