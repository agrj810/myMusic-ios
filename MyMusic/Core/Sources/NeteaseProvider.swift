import Foundation

/// 网易云音乐。当前使用网页版公开接口；登录、评论、云盘等能力在后续阶段补齐。
final class NeteaseProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "netease",
        name: "网易云音乐",
        search: true,
        download: true,
        lyrics: true,
        searchPlaylist: true,
        recommendedPlaylists: true,
        playlistSongs: true,
        searchAlbum: true,
        searchArtist: true,
        albumSongs: true,
        qrLogin: true,
        playlistCategories: true,
        topLists: true,
        topListSongs: true,
        comments: true,
        loginRequired: false,
        note: "公开接口 + 扫码登录；评论与专辑曲目待补齐"
    )

    private let api = NetEaseAPI.shared
    private let http = ProviderHTTP.shared
    private let base = "https://music.163.com"
    private var sessions: [String: String] = [:]

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        let offset = max(0, page - 1) * limit
        let result = try await api.search(keyword: keyword, type: .song, offset: offset, limit: limit)
        return SongSearchPage(songs: result.songs, page: page, hasMore: result.songs.count >= limit)
    }

    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let offset = max(0, page - 1) * limit
        return try await api.search(keyword: keyword, type: .playlist, offset: offset, limit: limit).playlists
    }

    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary] {
        let offset = max(0, page - 1) * limit
        let result = try await api.search(keyword: keyword, type: .album, offset: offset, limit: limit)
        return result.albums.map {
            AlbumSummary(id: $0.id, name: $0.name, source: "netease", cover: $0.cover,
                         artist: $0.artist, trackCount: $0.trackCount)
        }
    }

    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let offset = max(0, page - 1) * limit
        return try await api.search(keyword: keyword, type: .artist, offset: offset, limit: limit).artists
    }

    func topLists(cookie: String) async throws -> [TopList] {
        try await api.topLists().map {
            TopList(id: $0.id, name: $0.name, source: "netease", cover: $0.cover,
                    updateFrequency: $0.updateFrequency, trackCount: $0.trackCount,
                    playCount: $0.playCount)
        }
    }

    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        try await api.playlistDetail(id: id).songs
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        try await api.playlistDetail(id: id).songs
    }

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        try await api.recommendedPlaylists()
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        try await api.categories().map { PlaylistCategory(name: $0.name, source: "netease") }
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let offset = max(0, page - 1) * limit
        return try await api.categoryPlaylists(category: id, offset: offset, limit: limit)
    }

    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        try await api.albumDetail(id: id).songs
    }

    func albumDetail(cookie: String, id: String) async throws -> AlbumDetail {
        let value = try await api.albumDetail(id: id)
        return AlbumDetail(summary: value.summary, songs: value.songs)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        var nativeID = ""
        if let components = URLComponents(string: value),
           let item = components.queryItems?.first(where: { $0.name == "id" })?.value,
           !item.isEmpty {
            nativeID = item
        } else if value.allSatisfy(\.isNumber), !value.isEmpty {
            nativeID = value
        }
        guard !nativeID.isEmpty else { throw ProviderError.badURL }
        let song = try await api.songDetail(id: nativeID)
        if let url = try? await api.streamURL(for: song), !url.absoluteString.isEmpty {
            var copy = song
            copy.url = url.absoluteString
            copy.ext = url.pathExtension
            return copy
        }
        return song
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        if let path = song.localPath, FileManager.default.fileExists(atPath: path) {
            return PlayableStream(url: URL(fileURLWithPath: path).absoluteString,
                                  ext: (path as NSString).pathExtension, quality: .auto)
        }
        guard quality == .auto || quality == .standard || quality == .high else {
            throw ProviderError.unsupported("网易云 \(quality.label)")
        }
        let bitrate: Int = quality == .standard ? 128000 : 320000
        let url = try await api.streamURL(for: song, bitrate: bitrate)
        return PlayableStream(url: url.absoluteString,
                              ext: url.pathExtension, bitrate: bitrate,
                              quality: quality == .auto ? .high : quality)
    }

    func availableQualities(cookie: String) async throws -> [AudioQualityOption] {
        [AudioQualityOption(quality: .auto, label: "自动"),
         AudioQualityOption(quality: .standard, label: "标准", detail: "128 kbps"),
         AudioQualityOption(quality: .high, label: "高音质", detail: "320 kbps")]
    }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        try await api.lyrics(for: song)
    }

    func comments(cookie: String, song: Song, page: Int, limit: Int) async throws -> SongCommentPage {
        let nativeID = song.nativeID.isEmpty ? song.id.replacingOccurrences(of: "netease:", with: "") : song.nativeID
        let offset = max(0, page - 1) * limit
        let url = "\(base)/api/v1/resource/comments/R_SO_4_\(nativeID)?limit=\(min(50, max(1, limit)))&offset=\(offset)"
        let result = try await http.get(url, headers: ["Referer": base, "Accept": "application/json"], cookie: cookie)
        guard let root = result.jsonObject else { throw ProviderError.empty }
        let hot = root["hotComments"] as? [[String: Any]] ?? []
        let normal = root["comments"] as? [[String: Any]] ?? []
        let merged = (page == 1 ? hot : []) + normal
        let comments = merged.compactMap { item -> SongComment? in
            guard let user = item["user"] as? [String: Any] else { return nil }
            let content = item["content"] as? String ?? ""
            guard !content.isEmpty else { return nil }
            return SongComment(
                id: String(item["commentId"] as? Int ?? 0),
                user: user["nickname"] as? String ?? "",
                avatar: user["avatarUrl"] as? String ?? "",
                content: content,
                time: String(item["time"] as? Int ?? 0),
                likedCount: item["likedCount"] as? Int ?? 0
            )
        }
        let total = root["total"] as? Int ?? comments.count
        return SongCommentPage(comments: comments, page: page,
                               hasMore: comments.count >= limit && offset + comments.count < total,
                               total: total)
    }

    // MARK: - 扫码登录 / 账号

    func createLogin(type: String) async throws -> QRLoginSession {
        let result = try await http.get("\(base)/api/login/qrcode/unikey?type=1",
                                         headers: ["Referer": base, "Accept": "application/json"])
        guard let root = result.jsonObject, let key = root["unikey"] as? String, !key.isEmpty else {
            throw ProviderError.api(rootMessage(result) ?? "网易云扫码登录初始化失败")
        }
        sessions[key] = key
        return QRLoginSession(
            sessionID: key,
            qrImage: "",
            qrURL: "\(base)/login?codekey=\(key)",
            expiresAt: Date().addingTimeInterval(300)
        )
    }

    func checkLogin(sessionID: String) async throws -> QRLoginResult {
        let result = try await http.get("\(base)/api/login/qrcode/client/login?key=\(ProviderHTTP.encode(sessionID))&type=1",
                                         headers: ["Referer": base, "Accept": "application/json"])
        guard let root = result.jsonObject else {
            return QRLoginResult(state: .failed, message: "网易云返回为空")
        }
        switch (root["code"] as? Int) ?? 0 {
        case 800:
            return QRLoginResult(state: .expired, message: "二维码已过期，请刷新")
        case 801:
            return QRLoginResult(state: .waiting, message: "等待扫码")
        case 802:
            return QRLoginResult(state: .scanned, message: "已扫码，请在手机上确认")
        case 803:
            let cookie = CookieTool.merge([result.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")])
            guard !cookie.isEmpty else {
                return QRLoginResult(state: .failed, message: "登录成功但未拿到 Cookie")
            }
            sessions.removeValue(forKey: sessionID)
            return QRLoginResult(state: .confirmed, cookie: cookie, message: "登录成功")
        default:
            return QRLoginResult(state: .failed, message: rootMessage(result) ?? "网易云登录失败")
        }
    }

    func cancelLogin(sessionID: String) { sessions.removeValue(forKey: sessionID) }

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        let result = try await http.get("\(base)/api/nuser/account/get",
                                         headers: ["Referer": base, "Accept": "application/json"],
                                         cookie: cookie)
        guard let root = result.jsonObject, let profile = root["profile"] as? [String: Any] else {
            throw ProviderError.loginRequired
        }
        return ProviderAccount(
            nickname: profile["nickname"] as? String ?? "网易云用户",
            avatar: profile["avatarUrl"] as? String ?? "",
            detail: profile["signature"] as? String ?? "",
            isVIP: false
        )
    }

    func logout() async {
        sessions.removeAll()
    }

    private func rootMessage(_ result: HTTPResult) -> String? {
        if let message = result.jsonObject?["message"] as? String { return message }
        if let msg = result.jsonObject?["msg"] as? String { return msg }
        return nil
    }
}
