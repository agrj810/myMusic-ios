import Foundation

@MainActor
public enum MyMusicBodianBridge {
    public static var isLoggedIn: Bool { BodianMusicAPI.shared.isLoggedIn }
    public static var nickname: String { BodianMusicAPI.shared.nickname }

    public static func exportAccount() -> String {
        let credentials = BodianMusicAPI.shared.credentials
        guard let data = try? JSONSerialization.data(withJSONObject: credentials) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    public static func importAccount(_ value: String) throws {
        guard !value.isEmpty,
              let data = value.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
        try BodianMusicAPI.shared.restore(dict)
    }

    public static func logout() throws {
        try BodianMusicAPI.shared.logout()
    }

    public static func qrCode() async throws -> [String: String] {
        let qr = try await BodianMusicAPI.shared.qrCode()
        return ["key": qr.key, "url": qr.scanURL.absoluteString]
    }

    public static func pollQR(key: String) async throws -> [String: String] {
        switch try await BodianMusicAPI.shared.pollQRCode(key) {
        case .waiting: return ["state": "waiting"]
        case .scanned: return ["state": "scanned"]
        case .expired: return ["state": "expired"]
        case .confirmed(let credentials):
            try BodianMusicAPI.shared.restore(credentials)
            return ["state": "confirmed", "account": exportAccount()]
        }
    }

    public static func search(keyword: String, limit: Int, offset: Int) async throws -> [[String: Any]] {
        let result = try await BodianMusicAPI.shared.searchSongs(keyword: keyword, limit: limit, offset: offset)
        return result.songs.map(mapSong)
    }

    public static func stream(song row: [String: Any], quality: String) async throws -> [String: Any] {
        guard let song = providerSong(from: row), let reference = song.bodian else {
            throw NSError(domain: "myMusic.bodian", code: 400, userInfo: [NSLocalizedDescriptionKey: "波点曲目缺少 musicID"])
        }
        let requested: AudioQuality?
        switch quality {
        case "lossless": requested = .lossless
        case "high": requested = .exhigh
        case "standard": requested = .standard
        default: requested = nil
        }
        let resource = try await BodianMusicAPI.shared.playback(reference, quality: requested)
        return ["url": resource.url, "format": resource.format, "bitrate": resource.bitrate,
                "quality": resource.quality.rawValue, "durationMS": resource.durationMS]
    }

    public static func lyrics(song row: [String: Any]) async throws -> [String: String] {
        guard let song = providerSong(from: row), let reference = song.bodian else { return [:] }
        let response = try await BodianMusicAPI.shared.lyric(musicID: reference.musicID)
        return ["original": response.lrc?.lyric ?? "", "translation": response.tlyric?.lyric ?? ""]
    }

    public static func recommendedPlaylists(limit: Int) async throws -> [[String: Any]] {
        try await BodianMusicAPI.shared.recommendedPlaylists(limit: limit).map(mapPlaylist)
    }

    public static func charts() async throws -> [[String: Any]] {
        try await BodianMusicAPI.shared.charts().map { mapPlaylist($0.playlist) }
    }

    public static func chartSongs(id: String, limit: Int) async throws -> [[String: Any]] {
        try await BodianMusicAPI.shared.chartTopSongs(id, limit: limit).map(mapSong)
    }

    public static func categories() async -> [[String: Any]] {
        BodianMusicAPI.playlistCategories.map { item in
            ["id": String(item.id), "name": item.name, "group": String(item.id)]
        }
    }

    public static func categoryPlaylists(categoryID: Int, limit: Int, offset: Int) async throws -> [[String: Any]] {
        let result = try await BodianMusicAPI.shared.categoryPlaylists(categoryID, limit: limit, offset: offset)
        return result.playlists.map(mapPlaylist)
    }

    public static func userPlaylists() async throws -> [[String: Any]] {
        let lists = try await BodianMusicAPI.shared.userPlaylists()
        return lists.map(mapPlaylist)
    }

    public static func playlistSongs(id: String, source: Int) async throws -> [[String: Any]] {
        let reference = BodianPlaylistReference(playlistID: id, source: source)
        let result = try await BodianMusicAPI.shared.playlistDetail(reference)
        return result.songs.map(mapSong)
    }

    public static func setLiked(musicID: String, liked: Bool) async throws {
        try await BodianMusicAPI.shared.setLiked(musicID: musicID, liked: liked)
    }

    public static func editPlaylist(id: String, musicIDs: [String], adding: Bool) async throws {
        try await BodianMusicAPI.shared.editPlaylist(id, musicIDs: musicIDs, adding: adding)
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
        if let value = song.bodian {
            row["musicID"] = value.musicID
            if let freeSign = value.freeSign { row["freeSign"] = freeSign }
            if let albumID = value.albumID { row["albumID"] = albumID }
        }
        return row
    }

    private static func mapPlaylist(_ item: ProviderPlaylist) -> [String: Any] {
        var row: [String: Any] = [
            "id": String(item.id),
            "name": item.name,
            "cover": item.coverURL?.absoluteString ?? "",
            "trackCount": item.trackCount,
            "creator": item.creatorName
        ]
        if let value = item.bodian {
            row["bodianID"] = value.playlistID
            row["source"] = value.source
        }
        return row
    }

    private static func providerSong(from row: [String: Any]) -> ProviderSong? {
        guard let name = row["name"] as? String, !name.isEmpty,
              let musicID = row["musicID"] as? String, !musicID.isEmpty else { return nil }
        let reference = BodianTrackReference(
            musicID: musicID,
            freeSign: row["freeSign"] as? String,
            albumID: row["albumID"] as? String
        )
        let cover = (row["cover"] as? String).flatMap(URL.init(string:))
        return ProviderSong(
            id: row["id"] as? Int ?? 0,
            name: name,
            artists: row["artist"] as? String ?? "",
            album: row["album"] as? String ?? "",
            coverURL: cover,
            duration: TimeInterval((row["durationMS"] as? Int ?? 0) / 1000),
            source: .bodian,
            bodian: reference,
            fee: row["fee"] as? Int ?? 0
        )
    }
}
