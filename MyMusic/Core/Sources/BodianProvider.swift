import Foundation
import CodaCore

/// 波点音乐：原生搜索、取流、歌词、扫码登录、我喜欢与个人歌单写入。
final class BodianProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "bodian", name: "波点音乐",
        search: true, download: true, lyrics: true, parseSong: true,
        recommendedPlaylists: true, playlistSongs: true, userPlaylists: true, qrLogin: true,
        playlistCategories: true, topLists: true, topListSongs: true, hotSongs: true,
        playlistWrite: true, playlistReorder: true, loginRequired: true, note: "波点原生协议；喜欢与歌单写入需要登录"
    )

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        await importAccountIfNeeded(cookie)
        let safeLimit = min(50, max(1, limit))
        let rows = try await run {
            try await MyMusicBodianBridge.search(keyword: keyword, limit: safeLimit,
                                                 offset: max(0, page - 1) * safeLimit)
        }
        let songs = rows.compactMap(song(from:))
        return SongSearchPage(songs: songs, page: page, hasMore: songs.count >= safeLimit)
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        await importAccountIfNeeded(cookie)
        let qualityValue: String
        switch quality {
        case .lossless: qualityValue = "lossless"
        case .high: qualityValue = "high"
        case .standard: qualityValue = "standard"
        default: qualityValue = "high"
        }
        let result = try await run { try await MyMusicBodianBridge.stream(song: self.row(from: song), quality: qualityValue) }
        guard let url = result["url"] as? String, !url.isEmpty else { throw ProviderError.unavailable }
        let served = (result["quality"] as? String).flatMap(AudioQuality.init(rawValue:)) ?? quality
        let actual = served == .auto ? quality : served
        if quality != .auto && actual.rank < quality.rank {
            throw ProviderError.api("波点返回的音质是 \(actual.label)，达不到 \(quality.label)")
        }
        return PlayableStream(url: url, ext: result["format"] as? String ?? "mp3",
                              bitrate: result["bitrate"] as? Int ?? 0, quality: actual)
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        await importAccountIfNeeded(cookie)
        let value = try await run { try await MyMusicBodianBridge.lyrics(song: self.row(from: song)) }
        guard let original = value["original"], !original.isEmpty else { throw ProviderError.empty }
        return LRCParser.parse(original: original,
                               translation: value["translation"].flatMap { $0.isEmpty ? nil : $0 })
    }

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        let rows = try await run { try await MyMusicBodianBridge.recommendedPlaylists(limit: 30) }
        return rows.compactMap(playlistItem)
    }

    func topLists(cookie: String) async throws -> [TopList] {
        let rows = try await run { try await MyMusicBodianBridge.charts() }
        return rows.compactMap { row in
            guard let id = row["bodianID"] as? String, !id.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            let source = row["source"] as? Int ?? 0
            return TopList(id: "bodian:pl:\(id):\(source)", name: name, source: "bodian",
                           cover: row["cover"] as? String ?? "",
                           updateFrequency: "波点音乐",
                           trackCount: row["trackCount"] as? Int ?? 0)
        }
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        let parts = id.replacingOccurrences(of: "bodian:pl:", with: "").split(separator: ":")
        guard let chartID = parts.first.map(String.init), !chartID.isEmpty else { throw ProviderError.badURL }
        let rows = try await run { try await MyMusicBodianBridge.chartSongs(id: chartID, limit: 100) }
        return rows.compactMap(song(from:))
    }

    func hotSongs(cookie: String, limit: Int) async throws -> [Song] {
        let lists = try await topLists(cookie: cookie)
        guard let first = lists.first else { throw ProviderError.empty }
        let songs = try await topListSongs(cookie: cookie, id: first.id)
        return Array(songs.prefix(max(1, limit)))
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        let rows = await MyMusicBodianBridge.categories()
        return rows.compactMap { row in
            guard let name = row["name"] as? String, !name.isEmpty else { return nil }
            return PlaylistCategory(name: name, source: "bodian", group: row["group"] as? String ?? "")
        }
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard let categoryID = Int(id), page >= 1 else { return [] }
        let offset = (page - 1) * max(1, limit)
        let rows = try await run {
            try await MyMusicBodianBridge.categoryPlaylists(categoryID: categoryID, limit: max(1, limit), offset: offset)
        }
        return rows.compactMap(playlistItem)
    }

    private func playlistItem(_ row: [String: Any]) -> PlaylistItem? {
        guard let id = row["bodianID"] as? String, !id.isEmpty,
              let name = row["name"] as? String, !name.isEmpty else { return nil }
        let source = row["source"] as? Int ?? 5
        return PlaylistItem(id: "bodian:pl:\(id):\(source)", source: "bodian", name: name,
                            cover: row["cover"] as? String ?? "",
                            trackCount: row["trackCount"] as? Int ?? 0,
                            creator: row["creator"] as? String ?? "波点音乐",
                            extra: ["bodian_id": id, "bodian_source": String(source)])
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page == 1 else { return [] }
        await importAccountIfNeeded(cookie)
        let rows = try await run { try await MyMusicBodianBridge.userPlaylists() }
        return rows.compactMap { row in
            guard let id = row["bodianID"] as? String, let name = row["name"] as? String else { return nil }
            let source = row["source"] as? Int ?? 5
            return PlaylistItem(id: "bodian:pl:\(id):\(source)", source: "bodian", name: name,
                                cover: row["cover"] as? String ?? "",
                                trackCount: row["trackCount"] as? Int ?? 0,
                                creator: row["creator"] as? String ?? "波点音乐",
                                extra: ["bodian_id": id, "bodian_source": String(source)])
        }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        await importAccountIfNeeded(cookie)
        let parts = id.replacingOccurrences(of: "bodian:pl:", with: "").split(separator: ":")
        guard let playlistID = parts.first.map(String.init) else { throw ProviderError.badURL }
        let source = parts.count > 1 ? (Int(parts[1]) ?? 5) : 5
        let rows = try await run { try await MyMusicBodianBridge.playlistSongs(id: playlistID, source: source) }
        return rows.compactMap(song(from:))
    }

    func createLogin(type: String) async throws -> QRLoginSession {
        let qr = try await run { try await MyMusicBodianBridge.qrCode() }
        return QRLoginSession(sessionID: qr["key"] ?? "", qrImage: "",
                              qrURL: qr["url"] ?? "", expiresAt: Date().addingTimeInterval(180))
    }

    func checkLogin(sessionID: String) async throws -> QRLoginResult {
        let value = try await run { try await MyMusicBodianBridge.pollQR(key: sessionID) }
        switch value["state"] {
        case "waiting": return QRLoginResult(state: .waiting, message: "等待扫码")
        case "scanned": return QRLoginResult(state: .scanned, message: "已扫码，请在手机上确认")
        case "expired": return QRLoginResult(state: .expired, message: "二维码已过期，请刷新")
        case "confirmed":
            return QRLoginResult(state: .confirmed, cookie: value["account"] ?? "", message: "登录成功")
        default: return QRLoginResult(state: .failed, message: "波点登录失败")
        }
    }

    func logout() async { try? await run { try MyMusicBodianBridge.logout() } }

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        await importAccountIfNeeded(cookie)
        let logged = try await run { MyMusicBodianBridge.isLoggedIn }
        guard !cookie.isEmpty || logged else { throw ProviderError.loginRequired }
        let nickname = try await run { MyMusicBodianBridge.nickname }
        return ProviderAccount(nickname: nickname.isEmpty ? "波点用户" : nickname, detail: "波点音乐")
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        guard let musicID = song.extra["bodian_music_id"], !musicID.isEmpty else {
            throw ProviderError.unsupported("收藏（缺 musicID）")
        }
        try await run { try await MyMusicBodianBridge.setLiked(musicID: musicID, liked: true) }
        return musicID
    }

    func uncollectTrack(cookie: String, song: Song) async throws -> String? {
        guard let musicID = song.extra["bodian_music_id"], !musicID.isEmpty else {
            throw ProviderError.unsupported("取消收藏（缺 musicID）")
        }
        try await run { try await MyMusicBodianBridge.setLiked(musicID: musicID, liked: false) }
        return musicID
    }

    func playlistWritable(cookie: String, id: String) async throws -> Bool? {
        await importAccountIfNeeded(cookie)
        let parts = id.replacingOccurrences(of: "bodian:pl:", with: "").split(separator: ":")
        return parts.count > 1 ? (Int(parts[1]) == 5) : false
    }

    func addSong(cookie: String, playlistID: String, song: Song) async throws {
        guard let musicID = song.extra["bodian_music_id"], !musicID.isEmpty else {
            throw ProviderError.unsupported("歌单写入（缺 musicID）")
        }
        let parts = playlistID.replacingOccurrences(of: "bodian:pl:", with: "").split(separator: ":")
        guard let id = parts.first.map(String.init) else { throw ProviderError.badURL }
        try await run { try await MyMusicBodianBridge.editPlaylist(id: id, musicIDs: [musicID], adding: true) }
    }

    func removeSong(cookie: String, playlistID: String, song: Song) async throws {
        guard let musicID = song.extra["bodian_music_id"], !musicID.isEmpty else {
            throw ProviderError.unsupported("歌单移除（缺 musicID）")
        }
        let parts = playlistID.replacingOccurrences(of: "bodian:pl:", with: "").split(separator: ":")
        guard let id = parts.first.map(String.init) else { throw ProviderError.badURL }
        try await run { try await MyMusicBodianBridge.editPlaylist(id: id, musicIDs: [musicID], adding: false) }
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        let raw = link.components(separatedBy: "music_id=").last
            ?? link.components(separatedBy: "/").last
            ?? ""
        let musicID = raw.components(separatedBy: "&").first ?? raw
        guard !musicID.isEmpty, musicID.allSatisfy({ $0.isNumber }) else { throw ProviderError.badURL }
        return Song(id: "bodian:\(musicID)", source: "bodian", nativeID: musicID,
                    name: "波点音乐曲目", link: link,
                    extra: ["bodian_music_id": musicID])
    }

    private func song(from row: [String: Any]) -> Song? {
        guard let musicID = row["musicID"] as? String, !musicID.isEmpty,
              let name = row["name"] as? String, !name.isEmpty else { return nil }
        var extra: [String: String] = ["bodian_music_id": musicID]
        if let freeSign = row["freeSign"] as? String { extra["bodian_free_sign"] = freeSign }
        if let albumID = row["albumID"] as? String { extra["bodian_album_id"] = albumID }
        return Song(id: "bodian:\(musicID)", source: "bodian", nativeID: musicID,
                    name: name, artist: row["artist"] as? String ?? "",
                    album: row["album"] as? String ?? "",
                    cover: row["cover"] as? String ?? "",
                    durationMS: row["durationMS"] as? Int ?? 0,
                    fee: row["fee"] as? Int ?? 0, extra: extra)
    }

    private func row(from song: Song) -> [String: Any] {
        var row: [String: Any] = [
            "id": Int(song.nativeID) ?? 0,
            "musicID": song.extra["bodian_music_id"] ?? song.nativeID,
            "name": song.name,
            "artist": song.artist,
            "album": song.album,
            "cover": song.cover,
            "durationMS": song.durationMS,
            "fee": song.fee
        ]
        if let value = song.extra["bodian_free_sign"] { row["freeSign"] = value }
        if let value = song.extra["bodian_album_id"] { row["albumID"] = value }
        return row
    }

    private func importAccountIfNeeded(_ cookie: String) async {
        guard !cookie.isEmpty, cookie.trimmingCharacters(in: .whitespaces).hasPrefix("{") else { return }
        try? await run { try MyMusicBodianBridge.importAccount(cookie) }
    }

    private func run<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try await Task { @MainActor in try await operation() }.value
    }
}
