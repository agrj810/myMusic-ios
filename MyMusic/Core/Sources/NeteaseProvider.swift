import Foundation
import AVFoundation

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
    private let anonymousDeviceID = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(52))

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
        let key = try await createLoginKey()
        sessions[key] = key
        AppLog.shared.info("登录", "网易云二维码已生成 key=\(key.prefix(8))")
        return QRLoginSession(
            sessionID: key,
            qrImage: "",
            qrURL: "\(base)/login?codekey=\(key)",
            expiresAt: Date().addingTimeInterval(300)
        )
    }

    /// 网易云客户端扫码用的是 type=3；eapi 与 Coda 上游保持一致，
    /// 普通 `/api` 接口作为兜底，避免某个网关临时拒绝 eapi 时二维码直接生成失败。
    private func createLoginKey() async throws -> String {
        if let result = try? await eapiAnonymous("/login/qrcode/unikey", payload: ["type": 3]),
           let root = result.jsonObject,
           let key = root["unikey"] as? String, !key.isEmpty {
            return key
        }
        let result = try await http.get("\(base)/api/login/qrcode/unikey?type=3",
                                        headers: ["Referer": base, "Accept": "application/json"])
        guard let root = result.jsonObject, let key = root["unikey"] as? String, !key.isEmpty else {
            throw ProviderError.api(rootMessage(result) ?? "网易云扫码登录初始化失败")
        }
        return key
    }

    func checkLogin(sessionID: String) async throws -> QRLoginResult {
        let result = try await qrCheckResult(key: sessionID)
        guard let root = result.jsonObject else {
            return QRLoginResult(state: .failed, message: "网易云返回为空")
        }
        switch (root["code"] as? Int) ?? 0 {
        case 800:
            AppLog.shared.info("登录", "网易云二维码已过期")
            return QRLoginResult(state: .expired, message: "二维码已过期，请刷新")
        case 801:
            return QRLoginResult(state: .waiting, message: "等待扫码")
        case 802:
            AppLog.shared.info("登录", "网易云二维码已扫码，等待手机确认")
            return QRLoginResult(state: .scanned, message: "已扫码，请在手机上确认")
        case 803:
            AppLog.shared.info("登录", "网易云 803，Cookie：\(result.cookies.keys.sorted().joined(separator: ","))")
            var cookie = CookieTool.merge([result.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")])
            if cookie.isEmpty, let raw = root["cookie"] as? String {
                cookie = CookieTool.merge([raw])
            }
            guard !cookie.isEmpty else {
                return QRLoginResult(state: .failed, message: "登录成功但未拿到 Cookie")
            }
            sessions.removeValue(forKey: sessionID)
            return QRLoginResult(state: .confirmed, cookie: cookie, message: "登录成功")
        default:
            return QRLoginResult(state: .failed, message: rootMessage(result) ?? "网易云登录失败")
        }
    }

    private func qrCheckResult(key: String) async throws -> HTTPResult {
        if let result = try? await eapiAnonymous("/login/qrcode/client/login",
                                                  payload: ["key": key, "type": 3]),
           result.jsonObject?["code"] != nil {
            return result
        }
        return try await http.get(
            "\(base)/api/login/qrcode/client/login?key=\(ProviderHTTP.encode(key))&type=3",
            headers: ["Referer": base, "Accept": "application/json"]
        )
    }

    /// 未登录状态下的 eapi：没有 MUSIC_U，只带设备头和二维码参数。
    /// 扫码成功后 Set-Cookie 由 ProviderHTTP 吸收，再交给 CookieTool 合并。
    private func eapiAnonymous(_ path: String, payload: [String: Any]) async throws -> HTTPResult {
        let now = Date().timeIntervalSince1970
        let header: [String: String] = [
            "os": "pc",
            "appver": "3.1.17.204416",
            "osver": "Microsoft-Windows-10-Professional-build-19045-64bit",
            "deviceId": anonymousDeviceID,
            "versioncode": "140",
            "mobilename": "",
            "buildver": String(Int(now)),
            "resolution": "1920x1080",
            "channel": "netease",
            "requestId": "\(Int(now * 1000))_\(String(format: "%04d", Int.random(in: 0...9999)))",
            "__csrf": ""
        ]
        var body = payload
        body["header"] = header
        body["e_r"] = false
        let json = try JSONSerialization.data(withJSONObject: body)
        let fields = NeteaseCrypto.eapi(apiPath: "/api" + path, payload: json)
        let cookie = header.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        return try await http.postForm(
            "https://interface.music.163.com/eapi" + path,
            fields: fields,
            headers: [
                "Referer": base,
                "Accept": "application/json",
                "User-Agent": "NeteaseMusic 9.0.90/5038 (iPhone; iOS 16.2; zh_CN)"
            ],
            cookie: cookie
        )
    }

    func cancelLogin(sessionID: String) { sessions.removeValue(forKey: sessionID) }

    func accountInfo(cookie: String) async throws -> ProviderAccount {
        let result = try await http.get("\(base)/api/nuser/account/get",
                                         headers: ["Referer": base, "Accept": "application/json"],
                                         cookie: cookie)
        guard let root = result.jsonObject, let profile = root["profile"] as? [String: Any] else {
            throw ProviderError.loginRequired
        }
        let account = root["account"] as? [String: Any] ?? [:]
        let uid = (profile["userId"] as? Int).map(String.init)
            ?? (account["id"] as? Int).map(String.init)
            ?? (account["id"] as? String ?? "")
        return ProviderAccount(
            nickname: profile["nickname"] as? String ?? "网易云用户",
            avatar: profile["avatarUrl"] as? String ?? "",
            detail: profile["signature"] as? String ?? "",
            isVIP: (profile["vipType"] as? Int ?? 0) > 0,
            uid: uid
        )
    }

    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        let uid = try await currentUID(cookie: cookie)
        let offset = max(0, page - 1) * max(1, limit)
        let root = try await eapi("/user/playlist", payload: [
            "uid": uid,
            "limit": max(1, limit),
            "offset": offset,
            "includeVideo": true
        ], cookie: cookie)
        let list = root["playlist"] as? [[String: Any]] ?? []
        return list.compactMap(playlistItem)
    }

    func similarSongs(cookie: String, song: Song, limit: Int) async throws -> [Song] {
        let nativeID = song.nativeID.isEmpty
            ? song.id.replacingOccurrences(of: "netease:", with: "")
            : song.nativeID
        guard let id = Int64(nativeID), id > 0 else { return [] }
        let root = try await eapi("/v1/discovery/simiSong", payload: [
            "songid": id,
            "limit": max(1, min(100, limit)),
            "offset": 0
        ], cookie: cookie)
        let list = root["songs"] as? [[String: Any]] ?? []
        return list.compactMap(neteaseSong)
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        try await setTrackLiked(cookie: cookie, song: song, liked: true)
        return nil
    }

    func uncollectTrack(cookie: String, song: Song) async throws -> String? {
        try await setTrackLiked(cookie: cookie, song: song, liked: false)
        return nil
    }

    func playlistWritable(cookie: String, id: String) async throws -> Bool? {
        guard !cookie.isEmpty else { throw ProviderError.loginRequired }
        return true
    }

    func addSong(cookie: String, playlistID: String, song: Song) async throws {
        try await mutatePlaylist(cookie: cookie, playlistID: playlistID, song: song, op: "add")
    }

    func removeSong(cookie: String, playlistID: String, song: Song) async throws {
        try await mutatePlaylist(cookie: cookie, playlistID: playlistID, song: song, op: "del")
    }

    private func setTrackLiked(cookie: String, song: Song, liked: Bool) async throws {
        guard !cookie.isEmpty else { throw ProviderError.loginRequired }
        let id = song.nativeID.isEmpty
            ? song.id.replacingOccurrences(of: "netease:", with: "")
            : song.nativeID
        guard !id.isEmpty else { throw ProviderError.api("缺少网易云歌曲 ID") }
        let root = try await eapi("/radio/like", payload: [
            "alg": "itembased",
            "trackId": id,
            "like": liked,
            "time": "3"
        ], cookie: cookie)
        let code = root["code"] as? Int ?? 200
        guard code == 200 else {
            throw ProviderError.api(root["message"] as? String ?? "网易云收藏失败（\(code)）")
        }
    }

    private func mutatePlaylist(cookie: String, playlistID: String, song: Song, op: String) async throws {
        guard !cookie.isEmpty else { throw ProviderError.loginRequired }
        let pid = playlistID.replacingOccurrences(of: "netease:pl:", with: "")
        let trackID = song.nativeID.isEmpty
            ? song.id.replacingOccurrences(of: "netease:", with: "")
            : song.nativeID
        guard let pidValue = Int64(pid), let trackValue = Int64(trackID) else {
            throw ProviderError.api("歌单或歌曲不是网易云 ID")
        }
        let ids = "[\(trackValue)]"
        var root = try await eapi("/playlist/manipulate/tracks", payload: [
            "op": op, "pid": pidValue, "trackIds": ids, "imme": "true"
        ], cookie: cookie)
        var code = root["code"] as? Int ?? 200
        // 网易云对“已经在歌单里”返回 512；按参考实现把 ID 复制一份重试。
        if code == 512 && op == "add" {
            root = try await eapi("/playlist/manipulate/tracks", payload: [
                "op": op, "pid": pidValue, "trackIds": "[\(trackValue),\(trackValue)]", "imme": "true"
            ], cookie: cookie)
            code = root["code"] as? Int ?? 200
        }
        guard code == 200 else {
            throw ProviderError.api(root["message"] as? String ?? "网易云歌单写入失败（\(code)）")
        }
    }

    private func currentUID(cookie: String) async throws -> Int64 {
        let result = try await http.get("\(base)/api/nuser/account/get",
                                        headers: ["Referer": base, "Accept": "application/json"],
                                        cookie: cookie)
        guard let root = result.jsonObject else { throw ProviderError.loginRequired }
        if let profile = root["profile"] as? [String: Any],
           let id = profile["userId"] as? Int, id > 0 { return Int64(id) }
        if let account = root["account"] as? [String: Any],
           let id = account["id"] as? Int, id > 0 { return Int64(id) }
        throw ProviderError.loginRequired
    }

    private func playlistItem(_ dict: [String: Any]) -> PlaylistItem? {
        guard let id = intValue(dict["id"]), let name = dict["name"] as? String, !name.isEmpty else { return nil }
        let creator = (dict["creator"] as? [String: Any])?["nickname"] as? String ?? "网易云音乐"
        let subscribed: Bool = {
            if let value = dict["subscribed"] as? Bool { return value }
            if let value = dict["subscribed"] as? Int { return value != 0 }
            return false
        }()
        return PlaylistItem(
            id: "netease:pl:\(id)",
            source: "netease",
            name: name,
            cover: dict["coverImgUrl"] as? String ?? dict["picUrl"] as? String ?? "",
            trackCount: dict["trackCount"] as? Int ?? 0,
            playCount: dict["playCount"] as? Int ?? dict["playcount"] as? Int ?? 0,
            creator: creator,
            intro: dict["description"] as? String ?? dict["copywriter"] as? String ?? "",
            link: "https://music.163.com/#/playlist?id=\(id)",
            extra: [
                "subscribed": subscribed ? "true" : "false",
                "privacy": String(dict["privacy"] as? Int ?? 0),
                "specialType": String(dict["specialType"] as? Int ?? 0)
            ]
        )
    }

    private func neteaseSong(_ dict: [String: Any]) -> Song? {
        guard let id = intValue(dict["id"]), let name = dict["name"] as? String, !name.isEmpty else { return nil }
        let artists = dict["ar"] as? [[String: Any]] ?? dict["artists"] as? [[String: Any]] ?? []
        let artist = artists.compactMap { $0["name"] as? String }.joined(separator: "、")
        let albumDict = dict["al"] as? [String: Any] ?? dict["album"] as? [String: Any] ?? [:]
        let album = albumDict["name"] as? String ?? ""
        let cover = albumDict["picUrl"] as? String ?? albumDict["pic"] as? String ?? ""
        let duration = dict["dt"] as? Int ?? dict["duration"] as? Int ?? 0
        let fee = dict["fee"] as? Int ?? 0
        return Song(id: "netease:\(id)", source: "netease", nativeID: String(id),
                    name: name, artist: artist, album: album, cover: cover,
                    durationMS: duration, fee: fee,
                    link: "https://music.163.com/#/song?id=\(id)")
    }

    private func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? Int64 { return Int(value) }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private func cookiePairs(_ cookie: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in cookie.split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pieces.count == 2 else { continue }
            out[pieces[0].trimmingCharacters(in: .whitespaces)] = pieces[1].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    /// 网易云 eapi 请求：加密参数 + 登录态 Cookie + 移动端 Header。
    private func eapi(_ path: String, payload: [String: Any], cookie: String) async throws -> [String: Any] {
        guard !cookie.isEmpty else { throw ProviderError.loginRequired }
        let pairs = cookiePairs(cookie)
        let csrf = pairs["__csrf"] ?? ""
        var header: [String: Any] = [
            "os": "pc",
            "appver": "3.1.17.204416",
            "osver": "Microsoft-Windows-10-Professional-build-19045-64bit",
            "deviceId": String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(52)),
            "versioncode": "140",
            "mobilename": "",
            "buildver": String(Int(Date().timeIntervalSince1970)),
            "resolution": "1920x1080",
            "channel": "netease",
            "requestId": "\(Int(Date().timeIntervalSince1970 * 1000))_\(String(format: "%04d", Int.random(in: 0...9999)))",
            "__csrf": csrf
        ]
        for key in ["MUSIC_U", "NMTID"] {
            if let value = pairs[key] { header[key] = value }
        }
        var body = payload
        body["header"] = header
        body["e_r"] = false
        let json = try JSONSerialization.data(withJSONObject: body)
        let fields = NeteaseCrypto.eapi(apiPath: "/api" + path, payload: json)
        let result = try await http.postForm(
            "https://interface.music.163.com/eapi" + path,
            fields: fields,
            headers: [
                "Referer": base,
                "Accept": "application/json",
                "User-Agent": "NeteaseMusic 9.0.90/5038 (iPhone; iOS 16.2; zh_CN)"
            ],
            cookie: cookie
        )
        guard let root = result.jsonObject else { throw ProviderError.empty }
        let code = root["code"] as? Int ?? 200
        if code == 301 || code == 401 { throw ProviderError.loginRequired }
        guard code == 200 else {
            throw ProviderError.api(root["message"] as? String ?? root["msg"] as? String ?? "网易云接口错误（\(code)）")
        }
        return root
    }

    func logout() async {
        sessions.removeAll()
    }


    // MARK: - 网易云盘

    /// 把本机下载的音频上传到网易云盘。只上传用户主动选择的本地文件。
    func uploadCloud(cookie: String, fileAt url: URL, title: String? = nil,
                     artist: String? = nil, album: String? = nil) async throws -> String {
        guard !cookie.isEmpty else { throw ProviderError.loginRequired }
        let file = try await CloudAudioFile.prepare(url,
                                                    title: title, artist: artist, album: album)
        defer { try? FileManager.default.removeItem(at: file.directory) }

        let check = try await eapi("/cloud/upload/check", payload: [
            "bitrate": "999000", "ext": "", "length": file.size,
            "md5": file.md5, "songId": "0", "version": 1
        ], cookie: cookie)
        let needUpload = boolValue(check["needUpload"])
        let checkSongID = stringValue(check["songId"])
        let tokenPayload: [String: Any] = [
            "bucket": "", "ext": file.ext, "filename": file.stem,
            "local": false, "nos_product": 3, "type": "audio", "md5": file.md5
        ]
        let metadata = try await eapi("/nos/token/alloc", payload: tokenPayload, cookie: cookie)
        guard let result = metadata["result"] as? [String: Any] else {
            throw ProviderError.api("网易云盘没有返回上传凭证")
        }
        let resourceID = stringValue(result["resourceId"])

        if needUpload {
            let bucket = "jd-musicrep-privatecloud-audio-public"
            var payload = tokenPayload
            payload["bucket"] = bucket
            let uploadToken = try await eapi("/nos/token/alloc", payload: payload, cookie: cookie)
            guard let tokenResult = uploadToken["result"] as? [String: Any],
                  let objectKey = tokenResult["objectKey"] as? String,
                  let token = tokenResult["token"] as? String, !objectKey.isEmpty, !token.isEmpty else {
                throw ProviderError.api("网易云盘上传凭证不完整")
            }
            try await uploadToNOS(file: file, bucket: bucket, objectKey: objectKey,
                                 token: token)
        }

        let info = try await eapi("/upload/cloud/info/v2", payload: [
            "md5": file.md5, "songid": checkSongID, "filename": file.filename,
            "song": file.title, "artist": file.artist, "album": file.album,
            "bitrate": "999000", "resourceId": resourceID
        ], cookie: cookie)
        let cloudSongID = stringValue(info["songId"])
        guard !cloudSongID.isEmpty, cloudSongID != "0" else {
            throw ProviderError.api("网易云盘没有返回云歌曲 ID")
        }
        _ = try await eapi("/cloud/pub/v2", payload: ["songid": cloudSongID], cookie: cookie)
        return cloudSongID
    }

    private func uploadToNOS(file: CloudAudioFile, bucket: String, objectKey: String,
                             token: String) async throws {
        var components = URLComponents(string: "https://wanproxy.127.net/lbs")!
        components.queryItems = [
            URLQueryItem(name: "version", value: "1.0"),
            URLQueryItem(name: "bucketname", value: bucket)
        ]
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hosts = object["upload"] as? [String], let first = hosts.first,
              var target = URLComponents(string: first),
              let host = target.host,
              host == "127.net" || host.hasSuffix(".127.net") || host.hasSuffix(".netease.com") else {
            throw ProviderError.api("无法获取网易云盘上传服务器")
        }
        target.scheme = "https"
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        guard let key = objectKey.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw ProviderError.badURL
        }
        target.percentEncodedPath = "/\(bucket)/\(key)"
        target.queryItems = [
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "complete", value: "true"),
            URLQueryItem(name: "version", value: "1.0")
        ]
        guard let url = target.url else { throw ProviderError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue(token, forHTTPHeaderField: "x-nos-token")
        request.setValue(file.md5, forHTTPHeaderField: "Content-MD5")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(file.size), forHTTPHeaderField: "Content-Length")
        let (receipt, uploadResponse) = try await URLSession.shared.upload(for: request, fromFile: file.url)
        guard let http = uploadResponse as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ProviderError.http((uploadResponse as? HTTPURLResponse)?.statusCode ?? 0, "网易云盘文件传输失败")
        }
        if let object = try? JSONSerialization.jsonObject(with: receipt) as? [String: Any],
           let code = object["errCode"] as? Int, code != 0 {
            throw ProviderError.api("网易云盘文件传输失败（\(code)）")
        }
    }

    private func boolValue(_ value: Any?) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? Int { return value != 0 }
        if let value = value as? String { return value == "1" || value.lowercased() == "true" }
        return false
    }

    private func stringValue(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? Int { return String(value) }
        if let value = value as? Int64 { return String(value) }
        return ""
    }

    private func rootMessage(_ result: HTTPResult) -> String? {
        if let message = result.jsonObject?["message"] as? String { return message }
        if let msg = result.jsonObject?["msg"] as? String { return msg }
        return nil
    }
}
