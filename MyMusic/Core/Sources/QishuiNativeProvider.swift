import Foundation
import CodaCore

/// 汽水音乐原生账号层：匿名搜索/歌单/听歌模式继续用 SodaProvider，
/// 登录后的整曲取流、歌词、个人歌单、喜欢与歌单写入走 CodaCore 的 QishuiMusicAPI。
final class QishuiNativeProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "soda", name: "汽水音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        searchPlaylist: true, recommendedPlaylists: true, playlistSongs: true,
        parsePlaylist: true, userPlaylists: true, qrLogin: true,
        playlistCategories: true, topLists: true, topListSongs: true, hotSongs: true,
        listeningModes: true, playlistWrite: true, playlistReorder: true,
        loginRequired: false,
        note: "原生汽水账号；登录后可播放整曲与写入个人歌单"
    )

    private let fallback = SodaProvider()
    /// 未登录时原生推荐必然 1000006；失败后 5 分钟内不再重复请求/刷日志。
    private var nativeRecommendationCooldownUntil: Date?

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        try await fallback.searchSongs(cookie: cookie, keyword: keyword, page: page, limit: limit)
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        await importAccountIfNeeded(cookie)
        if let trackID = song.extra["track_id"] ?? song.extra["qishui_track_id"], !trackID.isEmpty {
            do {
                let row = try await run { try await MyMusicQishuiBridge.stream(trackID: trackID, quality: quality.rawValue) }
                guard let url = row["url"] as? String, !url.isEmpty else { throw ProviderError.unavailable }
                let actual = (row["quality"] as? String).flatMap(AudioQuality.init(rawValue:)) ?? quality
                return PlayableStream(url: url, ext: row["format"] as? String ?? "m4a",
                                      bitrate: row["bitrate"] as? Int ?? 0, quality: actual)
            } catch {
                // 未登录或只剩试听时回落到匿名 30 秒 preview，由聚合层继续换源。
            }
        }
        return try await fallback.stream(cookie: cookie, song: song, quality: quality)
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        await importAccountIfNeeded(cookie)
        guard let trackID = song.extra["track_id"] ?? song.extra["qishui_track_id"], !trackID.isEmpty else {
            return try await fallback.lyrics(cookie: cookie, song: song)
        }
        do {
            let value = try await run { try await MyMusicQishuiBridge.lyrics(trackID: trackID) }
            guard let original = value["original"], !original.isEmpty else { throw ProviderError.empty }
            return LRCParser.parse(original: original,
                                   translation: value["translation"].flatMap { $0.isEmpty ? nil : $0 })
        } catch {
            return try await fallback.lyrics(cookie: cookie, song: song)
        }
    }

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        try await fallback.searchPlaylists(cookie: cookie, keyword: keyword, page: page, limit: limit)
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        if id.hasPrefix("soda:pl:") {
            await importAccountIfNeeded(cookie)
            let parts = id.replacingOccurrences(of: "soda:pl:", with: "").split(separator: ":")
            guard let playlistID = parts.first.map(String.init) else { throw ProviderError.badURL }
            let type = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
            // 原生歌单详情在未登录/type 不匹配时会返回空数组；继续用匿名
            // 歌单详情兜底，至少能拿到试听曲目，不要把详情页直接判死。
            do {
                let rows = try await run { try await MyMusicQishuiBridge.playlistSongs(id: playlistID, type: type) }
                let songs = rows.compactMap(nativeSong)
                if !songs.isEmpty { return songs }
                AppLog.shared.warning("详情", "soda 原生歌单为空，改用匿名详情：\(playlistID) type=\(type)")
            } catch {
                AppLog.shared.warning("详情", "soda 原生歌单失败，改用匿名详情：\(AppLog.describe(error))")
            }
            return try await fallback.playlistSongs(cookie: cookie, id: playlistID)
        }
        return try await fallback.playlistSongs(cookie: cookie, id: id)
    }

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        await importAccountIfNeeded(cookie)
        if nativeRecommendationCooldownUntil.map({ $0 > Date() }) != true {
            do {
                let rows = try await run { try await MyMusicQishuiBridge.recommendedPlaylists(limit: 30) }
                let items = rows.compactMap { row -> PlaylistItem? in
                    guard let id = row["qishuiID"] as? String ?? (row["id"] as? String), !id.isEmpty,
                          let name = row["name"] as? String else { return nil }
                    let type = row["qishuiType"] as? Int ?? 0
                    return PlaylistItem(
                        id: "soda:pl:\(id):\(type)", source: "soda", name: name,
                        cover: row["cover"] as? String ?? "", trackCount: row["trackCount"] as? Int ?? 0,
                        creator: row["creator"] as? String ?? "汽水音乐",
                        extra: ["qishui_id": id, "qishui_type": String(type)]
                    )
                }
                if !items.isEmpty { return items }
                nativeRecommendationCooldownUntil = Date().addingTimeInterval(300)
            } catch {
                nativeRecommendationCooldownUntil = Date().addingTimeInterval(300)
                AppLog.shared.warning("推荐歌单", "soda 原生推荐不可用，改用匿名兜底（5 分钟内不再重试）：\(AppLog.describe(error))")
            }
        }
        // 未登录时原生推荐会返回 1000006；先用公开榜单，再用匿名歌单搜索兜底。
        if let lists = try? await topLists(cookie: cookie), !lists.isEmpty {
            return lists.prefix(12).map { list in
                PlaylistItem(id: list.id, source: "soda", name: list.name, cover: list.cover,
                             trackCount: list.trackCount, playCount: list.playCount,
                             updateFrequency: list.updateFrequency, extra: ["kind": "toplist"])
            }
        }
        for keyword in ["热门", "流行", "每日推荐"] {
            if let items = try? await fallback.searchPlaylists(cookie: cookie, keyword: keyword,
                                                               page: 1, limit: 30), !items.isEmpty {
                return items
            }
        }
        AppLog.shared.warning("推荐歌单", "soda 原生与匿名兜底都没有拿到推荐歌单")
        throw ProviderError.empty
    }

    func listeningModes(cookie: String) async throws -> [ListeningMode] {
        try await fallback.listeningModes(cookie: cookie)
    }

    func listeningModeSongs(cookie: String, mode: ListeningMode) async throws -> [Song] {
        try await fallback.listeningModeSongs(cookie: cookie, mode: mode)
    }


    func topLists(cookie: String) async throws -> [TopList] {
        let rows = try await run { try await MyMusicQishuiBridge.charts() }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            return TopList(id: "soda:chart:\(id)", name: name, source: "soda",
                           cover: row["cover"] as? String ?? "",
                           updateFrequency: "汽水音乐",
                           trackCount: row["trackCount"] as? Int ?? 0)
        }
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        let raw = id.hasPrefix("soda:chart:") ? String(id.dropFirst("soda:chart:".count)) : id
        guard !raw.isEmpty else { throw ProviderError.badURL }
        let rows = try await run { try await MyMusicQishuiBridge.chartSongs(id: raw, limit: 100) }
        return rows.compactMap(nativeSong)
    }

    func hotSongs(cookie: String, limit: Int) async throws -> [Song] {
        let lists = try await topLists(cookie: cookie)
        guard let first = lists.first else { throw ProviderError.empty }
        let songs = try await topListSongs(cookie: cookie, id: first.id)
        return Array(songs.prefix(max(1, limit)))
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        Self.categoryTags.map { tag in
            PlaylistCategory(name: tag.name, source: "soda", group: String(tag.id))
        }
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1, let channel = Int(id), channel >= 0 else { return [] }
        let rows = try await run { try await MyMusicQishuiBridge.categoryPlaylists(channel: channel, limit: 30) }
        return rows.compactMap(playlistItem)
    }

    private func playlistItem(_ row: [String: Any]) -> PlaylistItem? {
        guard let id = row["qishuiID"] as? String ?? (row["id"] as? String), !id.isEmpty,
              let name = row["name"] as? String, !name.isEmpty else { return nil }
        let type = row["qishuiType"] as? Int ?? 0
        return PlaylistItem(id: "soda:pl:\(id):\(type)", source: "soda", name: name,
                            cover: row["cover"] as? String ?? "",
                            trackCount: row["trackCount"] as? Int ?? 0,
                            creator: row["creator"] as? String ?? "汽水音乐",
                            extra: ["qishui_id": id, "qishui_type": String(type)])
    }

    private struct CategoryTag { let id: Int; let name: String }

    private static let categoryTags: [CategoryTag] = [
        CategoryTag(id: 0, name: "每日推荐"),
        CategoryTag(id: 14, name: "流行"),
        CategoryTag(id: 8, name: "华语"),
        CategoryTag(id: 9, name: "欧美"),
        CategoryTag(id: 20, name: "国风"),
        CategoryTag(id: 18, name: "民谣"),
        CategoryTag(id: 15, name: "摇滚"),
        CategoryTag(id: 38, name: "说唱"),
        CategoryTag(id: 16, name: "电子"),
        CategoryTag(id: 19, name: "R&B"),
        CategoryTag(id: 69, name: "治愈"),
        CategoryTag(id: 45, name: "睡前"),
        CategoryTag(id: 40, name: "学习")
    ]

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1 else { return [] }
        await importAccountIfNeeded(cookie)
        let rows = try await run { try await MyMusicQishuiBridge.userPlaylists() }
        return rows.compactMap { row in
            guard let id = row["qishuiID"] as? String, let name = row["name"] as? String else { return nil }
            let type = row["qishuiType"] as? Int ?? 0
            return PlaylistItem(id: "soda:pl:\(id):\(type)", source: "soda", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "汽水音乐",
                                extra: ["qishui_id": id, "qishui_type": String(type)])
        }
    }

    func createLogin(type: String) async throws -> QRLoginSession {
        let qr = try await run { try await MyMusicQishuiBridge.qrCode() }
        return QRLoginSession(sessionID: qr["token"] ?? "", qrImage: qr["image"] ?? "",
                              qrURL: qr["url"] ?? "", expiresAt: Date().addingTimeInterval(180))
    }

    func checkLogin(sessionID: String) async throws -> QRLoginResult {
        let value = try await run { try await MyMusicQishuiBridge.pollQR(token: sessionID) }
        switch value["state"] {
        case "waiting": return QRLoginResult(state: .waiting, message: "等待扫码")
        case "scanned": return QRLoginResult(state: .scanned, message: "已扫码，请在手机上确认")
        case "expired": return QRLoginResult(state: .expired, message: "二维码已过期，请刷新")
        case "confirmed":
            return QRLoginResult(state: .confirmed, cookie: value["account"] ?? "", message: "登录成功")
        default: return QRLoginResult(state: .failed, message: "汽水登录失败")
        }
    }

    func logout() async { try? await run { try MyMusicQishuiBridge.logout() } }

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        await importAccountIfNeeded(cookie)
        let logged = try await run { MyMusicQishuiBridge.isLoggedIn }
        guard !cookie.isEmpty || logged else { throw ProviderError.loginRequired }
        let nickname = try await run { MyMusicQishuiBridge.nickname }
        let badge = (try? await run { try await MyMusicQishuiBridge.membershipLabel() }) ?? ""
        return ProviderAccount(nickname: nickname, detail: badge.isEmpty ? "汽水音乐" : "汽水音乐 · \(badge)",
                               isVIP: !badge.isEmpty)
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        guard let trackID = song.extra["track_id"] ?? song.extra["qishui_track_id"], !trackID.isEmpty else {
            throw ProviderError.unsupported("收藏（缺 trackID）")
        }
        try await run { try await MyMusicQishuiBridge.setLiked(trackID: trackID, liked: true) }
        return trackID
    }

    func uncollectTrack(cookie: String, song: Song) async throws -> String? {
        guard let trackID = song.extra["track_id"] ?? song.extra["qishui_track_id"], !trackID.isEmpty else {
            throw ProviderError.unsupported("取消收藏（缺 trackID）")
        }
        try await run { try await MyMusicQishuiBridge.setLiked(trackID: trackID, liked: false) }
        return trackID
    }

    func playlistWritable(cookie: String, id: String) async throws -> Bool? {
        id.hasPrefix("soda:pl:")
    }

    func addSong(cookie: String, playlistID: String, song: Song) async throws {
        guard let trackID = song.extra["track_id"] ?? song.extra["qishui_track_id"], !trackID.isEmpty else {
            throw ProviderError.unsupported("歌单写入（缺 trackID）")
        }
        let raw = playlistID.replacingOccurrences(of: "soda:pl:", with: "")
        let listID = raw.components(separatedBy: ":").first ?? raw
        try await run { try await MyMusicQishuiBridge.appendPlaylist(playlistID: listID, trackID: trackID) }
    }

    func removeSong(cookie: String, playlistID: String, song: Song) async throws {
        guard let trackID = song.extra["track_id"] ?? song.extra["qishui_track_id"], !trackID.isEmpty else {
            throw ProviderError.unsupported("歌单移除（缺 trackID）")
        }
        let raw = playlistID.replacingOccurrences(of: "soda:pl:", with: "")
        let listID = raw.components(separatedBy: ":").first ?? raw
        try await run { try await MyMusicQishuiBridge.removePlaylist(playlistID: listID, trackID: trackID) }
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        try await fallback.parseSong(cookie: cookie, link: link)
    }

    private func nativeSong(_ row: [String: Any]) -> Song? {
        guard let trackID = row["trackID"] as? String, !trackID.isEmpty,
              let name = row["name"] as? String, !name.isEmpty else { return nil }
        var extra: [String: String] = ["track_id": trackID, "qishui_track_id": trackID]
        if let albumID = row["albumID"] as? String { extra["album_id"] = albumID }
        return Song(id: "soda:\(trackID)", source: "soda", nativeID: trackID, name: name,
                    artist: row["artist"] as? String ?? "", album: row["album"] as? String ?? "",
                    cover: row["cover"] as? String ?? "",
                    durationMS: row["durationMS"] as? Int ?? 0,
                    fee: row["fee"] as? Int ?? 0,
                    link: "https://www.qishui.com/track/\(trackID)", extra: extra)
    }

    private func importAccountIfNeeded(_ cookie: String) async {
        guard !cookie.isEmpty, cookie.trimmingCharacters(in: .whitespaces).hasPrefix("{") else { return }
        try? await run { try MyMusicQishuiBridge.importAccount(cookie) }
    }

    private func run<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try await Task { @MainActor in try await operation() }.value
    }
}
