import Foundation
#if canImport(UIKit)
import UIKit
#endif

public enum MyMusicKugouBridge {
    public static var cookieHeader: String { KugouMusicAuth.shared.cookieHeader }
    public static var isLoggedIn: Bool { KugouMusicAuth.shared.isLoggedIn }
    public static var nickname: String { KugouMusicAuth.shared.nickname }

    public static func qrPayload() async throws -> [String: String] {
        let qr = try await KugouMusicAPI.shared.qrKey()
        return ["key": qr.key, "url": qr.url, "image": qr.image]
    }

    public static func pollQR(key: String) async throws -> [String: String] {
        switch try await KugouMusicAPI.shared.pollQR(key: key) {
        case .waiting: return ["state": "waiting"]
        case .scanned: return ["state": "scanned"]
        case .expired: return ["state": "expired"]
        case .error(let message): return ["state": "failed", "message": message]
        case .success(let credentials):
            KugouMusicAuth.shared.restore(credentials)
            return ["state": "confirmed", "cookie": KugouMusicAuth.shared.cookieHeader]
        }
    }

    public static func logout() {
        KugouMusicAuth.shared.logout()
    }

    public static func search(keyword: String, limit: Int) async throws -> [[String: Any]] {
        let songs = try await KugouMusicAPI.shared.searchSongs(keyword: keyword, limit: max(1, limit))
        return songs.map(mapSong)
    }

    public static func stream(song row: [String: Any], quality: String) async throws -> [String: Any] {
        guard let song = providerSong(from: row) else {
            throw NSError(domain: "myMusic.kugou", code: 400, userInfo: [NSLocalizedDescriptionKey: "酷狗曲目信息不完整"])
        }
        let requested: ProviderAudioQuality
        switch quality {
        case "lossless": requested = .lossless
        case "high": requested = .exhigh
        case "standard": requested = .standard
        default: requested = .exhigh
        }
        guard let result = try await KugouMusicAPI.shared.songURLResult(song: song, quality: requested) else {
            throw NSError(domain: "myMusic.kugou", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: "酷狗没有返回播放地址，可能需要登录或会员"])
        }
        return ["url": result.url, "quality": result.quality?.rawValue ?? requested.rawValue]
    }

    public static func lyrics(song row: [String: Any]) async throws -> String {
        guard let song = providerSong(from: row) else { return "" }
        return await KugouMusicAPI.shared.lyric(song: song)
    }

    public static func userPlaylists() async throws -> [[String: Any]] {
        let items = try await KugouMusicAPI.shared.userPlaylists()
        return items.map(mapPlaylist)
    }

    public static func playlistSongs(id: Int) async throws -> [[String: Any]] {
        let songs = try await KugouMusicAPI.shared.playlistSongs(listID: id)
        return songs.map(mapSong)
    }

    // MARK: - 专辑 / 歌手 / 榜单

    public static func searchAlbums(keyword: String, limit: Int) async throws -> [[String: Any]] {
        let albums = try await KugouMusicAPI.shared.searchAlbums(keyword: keyword, limit: max(1, limit))
        return albums.map(mapAlbum)
    }

    public static func searchArtists(keyword: String, limit: Int) async throws -> [[String: Any]] {
        let artists = try await KugouMusicAPI.shared.searchArtists(keyword: keyword, limit: max(1, limit))
        return artists.map { artist in
            [
                "id": artist.id,
                "name": artist.name,
                "cover": artist.coverURL?.absoluteString ?? ""
            ]
        }
    }

    public static func artistSongs(authorID: String, limit: Int) async throws -> [[String: Any]] {
        let songs = try await KugouMusicAPI.shared.artistSongs(authorID: authorID,
                                                              page: 1,
                                                              limit: max(1, limit))
        return songs.map(mapSong)
    }

    public static func albumSongs(albumID: String) async throws -> [[String: Any]] {
        let album = ProviderAlbum(id: albumID, name: "", artistName: "", coverURL: nil,
                                  source: .kugou, trackCount: nil)
        let songs = try await KugouMusicAPI.shared.albumSongs(album: album)
        return songs.map(mapSong)
    }

    public static func topLists(limit: Int) async throws -> [[String: Any]] {
        let lists = try await KugouMusicAPI.shared.topLists(limit: max(1, limit))
        return lists.map { list in
            [
                "id": list.id,
                "name": list.name,
                "updateFrequency": list.updateFrequency,
                "cover": list.coverURL?.absoluteString ?? ""
            ]
        }
    }

    public static func topListSongs(rankID: Int, limit: Int) async throws -> [[String: Any]] {
        let songs = try await KugouMusicAPI.shared.rankSongs(rankID: rankID, limit: max(1, limit))
        return songs.map(mapSong)
    }

    public static func recommendedPlaylists(limit: Int) async throws -> [[String: Any]] {
        let items = try await KugouMusicAPI.shared.recommendPlaylists(limit: max(1, limit))
        return items.map(mapPlaylist)
    }

    public static func searchPlaylists(keyword: String, page: Int, limit: Int) async throws -> [[String: Any]] {
        let items = try await KugouMusicAPI.shared.searchPlaylists(keyword: keyword,
                                                                  page: max(1, page),
                                                                  limit: max(1, limit))
        return items.map(mapPlaylist)
    }

    // MARK: - 评论

    public static func comments(mixSongID: String, hash: String?, page: Int, limit: Int) async throws -> [String: Any] {
        let result = try await KugouMusicAPI.shared.comments(mixSongID: mixSongID,
                                                            hash: hash,
                                                            page: max(1, page),
                                                            limit: max(1, limit))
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

    // MARK: - 概念版会员福利

    public static func welfareStatus() async throws -> [String: Any] {
        let vip = try await KugouMusicAPI.shared.unionVipStatus()
        let record = try? await KugouMusicAPI.shared.youthRequest("/youth/v1/activity/get_month_vip_record")
        return ["vip": vip, "record": record ?? [:]]
    }

    /// 领取 1 天畅听 VIP；`receive_day` 必须按北京时间，服务端会拒绝过去的日期。
    public static func claimWelfareVip() async throws -> [String: Any] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: Date())
        return try await KugouMusicAPI.shared.youthRequest(
            "/youth/v1/recharge/receive_vip_listen_song",
            params: ["source_id": "90139", "receive_day": day]
        )
    }

    /// 把今天的畅听 VIP 升级成概念版 VIP；失败不影响领取结果。
    public static func upgradeWelfareVip() async throws -> [String: Any] {
        let uid = KugouMusicAuth.shared.userId
        guard !uid.isEmpty else { throw NSError(domain: "myMusic.kugou", code: 401,
                                                userInfo: [NSLocalizedDescriptionKey: "酷狗未登录"]) }
        return try await KugouMusicAPI.shared.youthRequest(
            "/youth/v1/listen_song/upgrade_vip_reward",
            params: ["kugouid": uid, "ad_type": "1"]
        )
    }

    // MARK: - 播放上报

    /// 酷狗 CSCC 播放事件。必须先 start 后 end，服务端才会记一次有效收听。
    public static func reportPlaybackStart(songID: String) async throws {
        try await playbackClient().report(event: .start, songID: songID)
    }

    public static func reportPlaybackEnd(songID: String, durationMS: Int, completed: Bool) async throws {
        try await playbackClient().report(event: .end, songID: songID,
                                         durationMS: max(0, durationMS), completed: completed)
    }

    /// 把一次播放写入酷狗“最近播放”历史；失败不重试，避免重复计数。
    public static func uploadPlaybackHistory(songID: String, playedAt: Date) async throws {
        try await KugouMusicAPI.shared.uploadPlayHistory(songID: songID, playedAt: playedAt)
    }

    // MARK: - 歌单写入

    public static func createPlaylist(name: String, isPrivate: Bool) async throws -> [String: Any] {
        let item = try await KugouMusicAPI.shared.createPlaylist(name: name, isPrivate: isPrivate)
        return mapPlaylist(item)
    }

    public static func addPlaylistSongs(listID: Int, rows: [[String: Any]]) async throws {
        let songs = rows.compactMap(providerSong(from:))
        guard !songs.isEmpty else { throw NSError(domain: "myMusic.kugou", code: 400,
                                                  userInfo: [NSLocalizedDescriptionKey: "缺少可写入的酷狗曲目"]) }
        try await KugouMusicAPI.shared.addSongs(listID: listID, songs: songs)
    }

    public static func deletePlaylistSongs(listID: Int, rows: [[String: Any]]) async throws {
        let songs = rows.compactMap(providerSong(from:))
        guard !songs.isEmpty else { throw NSError(domain: "myMusic.kugou", code: 400,
                                                  userInfo: [NSLocalizedDescriptionKey: "缺少可移除的酷狗曲目"]) }
        try await KugouMusicAPI.shared.deleteSongs(listID: listID, songs: songs)
    }

    private static func playbackClient() throws -> KugouPlaybackLogClient {
        KugouMusicAuth.shared.prepareDevice()
        let credentials = KugouMusicAuth.shared.exportedCredentials
        #if canImport(UIKit)
        let screen = UIScreen.main
        let device = KugouPlaybackLogClient.Device(
            model: UIDevice.current.model,
            system: UIDevice.current.systemVersion,
            width: Int(screen.bounds.width * screen.scale),
            height: Int(screen.bounds.height * screen.scale)
        )
        #else
        let device = KugouPlaybackLogClient.Device(
            model: "Mac", system: ProcessInfo.processInfo.operatingSystemVersionString,
            width: 1440, height: 900
        )
        #endif
        return try KugouPlaybackLogClient(credentials: credentials, device: device)
    }

    private static func mapAlbum(_ album: ProviderAlbum) -> [String: Any] {
        [
            "id": album.id,
            "name": album.name,
            "artist": album.artistName,
            "cover": album.coverURL?.absoluteString ?? "",
            "trackCount": album.trackCount ?? 0
        ]
    }

    private static func mapSong(_ song: ProviderSong) -> [String: Any] {
        var row: [String: Any] = [
            "id": song.id,
            "name": song.name,
            "artist": song.artists,
            "album": song.album,
            "cover": song.coverURL?.absoluteString ?? "",
            "durationMS": Int(song.duration * 1000),
            "fee": song.fee
        ]
        if let hash = song.kugouHash { row["hash"] = hash }
        if let albumAudioId = song.kugouAlbumAudioId { row["albumAudioId"] = albumAudioId }
        if let mixSongID = song.kugouMixSongID { row["mixSongID"] = mixSongID }
        if let albumID = song.kugouAlbumId { row["albumID"] = albumID }
        if let hashes = song.kugouQualityHashes { row["qualityHashes"] = hashes }
        return row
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

    private static func providerSong(from row: [String: Any]) -> ProviderSong? {
        guard let id = row["id"] as? Int,
              let name = row["name"] as? String, !name.isEmpty,
              let artist = row["artist"] as? String,
              let album = row["album"] as? String,
              let hash = row["hash"] as? String, !hash.isEmpty else { return nil }
        let cover = (row["cover"] as? String).flatMap(URL.init(string:))
        let duration = TimeInterval((row["durationMS"] as? Int ?? 0) / 1000)
        let qualityHashes = row["qualityHashes"] as? [String: String]
        return ProviderSong(
            id: id, name: name, artists: artist, album: album,
            coverURL: cover, duration: duration, source: .kugou,
            kugouHash: hash,
            kugouAlbumAudioId: row["albumAudioId"] as? String,
            kugouMixSongID: row["mixSongID"] as? String,
            kugouAlbumId: row["albumID"] as? String,
            kugouQualityHashes: qualityHashes,
            fee: row["fee"] as? Int ?? 0
        )
    }
}
