import Foundation

@MainActor
public enum MyMusicQishuiBridge {
    public static var isLoggedIn: Bool { QishuiMusicAPI.shared.isLoggedIn }
    public static var nickname: String { QishuiMusicAPI.shared.nickname }

    public static func exportAccount() -> String {
        let credentials = QishuiMusicAPI.shared.credentials
        guard let data = try? JSONSerialization.data(withJSONObject: credentials) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    public static func importAccount(_ value: String) throws {
        guard !value.isEmpty,
              let data = value.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
        try QishuiMusicAPI.shared.restore(dict)
    }

    public static func logout() throws { try QishuiMusicAPI.shared.logout() }

    public static func qrCode() async throws -> [String: String] {
        let qr = try await QishuiMusicAPI.shared.qrCode()
        return ["token": qr.token, "image": qr.image, "url": qr.scanURL.absoluteString,
                "expires": String(qr.expiresAt)]
    }

    public static func pollQR(token: String) async throws -> [String: String] {
        switch try await QishuiMusicAPI.shared.pollQRCode(token: token) {
        case .waiting: return ["state": "waiting"]
        case .scanned: return ["state": "scanned"]
        case .processing: return ["state": "scanned"]
        case .expired: return ["state": "expired"]
        case .confirmed(let credentials):
            try QishuiMusicAPI.shared.restore(credentials)
            return ["state": "confirmed", "account": exportAccount()]
        }
    }

    public static func search(keyword: String, limit: Int, offset: Int) async throws -> [[String: Any]] {
        let result = try await QishuiMusicAPI.shared.search(keyword: keyword, playlists: false,
                                                           limit: limit, offset: offset)
        return result.songs.map(mapSong)
    }

    public static func stream(trackID: String, quality: String) async throws -> [String: Any] {
        let requested: AudioQuality?
        switch quality {
        case "lossless": requested = .lossless
        case "high": requested = .exhigh
        case "standard": requested = .standard
        default: requested = nil
        }
        let resource = try await QishuiMusicAPI.shared.playback(trackID: trackID, quality: requested)
        return ["url": resource.url, "format": resource.format, "bitrate": resource.bitrate ?? 0,
                "quality": resource.quality, "durationMS": resource.durationMS]
    }

    public static func lyrics(trackID: String) async throws -> [String: String] {
        let response = try await QishuiMusicAPI.shared.lyric(trackID: trackID)
        return ["original": response.lrc?.lyric ?? "", "translation": response.tlyric?.lyric ?? ""]
    }

    public static func charts() async throws -> [[String: Any]] {
        try await QishuiMusicAPI.shared.charts().map(mapPlaylist)
    }

    public static func chartSongs(id: String, limit: Int) async throws -> [[String: Any]] {
        guard let chartID = Int(id) else { throw QishuiError.invalidResponse }
        let entries = try await QishuiMusicAPI.shared.chartEntries(id: chartID)
        return entries.prefix(max(1, limit)).map { mapSong($0.song) }
    }

    public static func categoryPlaylists(channel: Int, limit: Int) async throws -> [[String: Any]] {
        try await QishuiMusicAPI.shared.discoveryPlaylists(channel: channel, limit: limit).map(mapPlaylist)
    }

    public static func recommendedPlaylists(limit: Int) async throws -> [[String: Any]] {
        let lists = try await QishuiMusicAPI.shared.recommendedPlaylists(limit: limit)
        return lists.map(mapPlaylist)
    }

    public static func userPlaylists() async throws -> [[String: Any]] {
        let lists = try await QishuiMusicAPI.shared.userPlaylists()
        return lists.map(mapPlaylist)
    }

    public static func playlistSongs(id: String, type: Int) async throws -> [[String: Any]] {
        let ref = QishuiPlaylistReference(playlistID: id, type: type)
        let songs = try await QishuiMusicAPI.shared.playlistSongs(ref)
        return songs.map(mapSong)
    }

    public static func setLiked(trackID: String, liked: Bool) async throws {
        try await QishuiMusicAPI.shared.setLiked(trackID: trackID, liked: liked)
    }

    public static func appendPlaylist(playlistID: String, trackID: String) async throws {
        try await QishuiMusicAPI.shared.appendPlaylistTracks(playlistID: playlistID, trackIDs: [trackID])
    }

    public static func removePlaylist(playlistID: String, trackID: String) async throws {
        try await QishuiMusicAPI.shared.deletePlaylistTracks(playlistID: playlistID, trackIDs: [trackID])
    }

    // MARK: - 会员资料

    public static func membershipLabel() async throws -> String {
        let membership = try await QishuiMusicAPI.shared.membership(credentials: QishuiMusicAPI.shared.credentials)
        switch membership {
        case .qishuiVIP: return "VIP"
        case .none: return ""
        default: return membership.rawValue
        }
    }

    // MARK: - 天天送会员 / 福利

    public static var accountCookie: String {
        QishuiMusicAPI.accountCookie(QishuiMusicAPI.shared.credentials)
    }

    public static func welfareStatus() async throws -> [String: Any] {
        guard isLoggedIn else { throw QishuiError.expiredLogin }
        var components = URLComponents(string: "https://api.qishui.com/luna/commerce/v2/commerce_info")!
        components.queryItems = welfareQuery().map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.httpBody = #"{"includes":["treasure","play_entitlements","activity_free_vip","membership"]}"#.data(using: .utf8)
        applyWelfareHeaders(&request)
        let (data, response) = try await URLSession.shared.data(for: request)
        _ = response
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return parseWelfare(root)
    }

    public static func claimFreeVip() async throws -> [String: Any] {
        guard isLoggedIn else { throw QishuiError.expiredLogin }
        var components = URLComponents(string: "https://api.qishui.com/luna/commerce/v2/apply_free_vip")!
        components.queryItems = welfareQuery().map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        applyWelfareHeaders(&request)
        let (data, response) = try await URLSession.shared.data(for: request)
        _ = response
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = int(root["status_code"])
        let apply = int(root["apply_status"])
        let toast = string(root["toast"])
        let success = status == 0 && apply == 0
        let message: String
        if !toast.isEmpty { message = toast }
        else if success { message = "已领取免费 VIP" }
        else if status == 1_000_003 { message = "未登录汽水音乐" }
        else if apply == 3 { message = "今天已经领过了" }
        else if apply == 13 { message = "活动已结束" }
        else if !string(root["status_info"]).isEmpty { message = string(root["status_info"]) }
        else { message = "领取失败（\(status)）" }
        return ["statusCode": status, "applyStatus": apply, "success": success, "message": message]
    }

    private static func applyWelfareHeaders(_ request: inout URLRequest) {
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("foreground", forHTTPHeaderField: "x-luna-background-type")
        request.setValue("0", forHTTPHeaderField: "x-luna-is-background-req")
        request.setValue("1", forHTTPHeaderField: "x-luna-is-local-user")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131 Safari/537.36", forHTTPHeaderField: "User-Agent")
        let cookie = accountCookie
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
    }

    private static func welfareQuery() -> [String: String] {
        let now = Int(Date().timeIntervalSince1970 * 1000)
        return [
            "aid": "386088", "app_name": "luna_pc", "region": "cn", "geo_region": "cn",
            "os_region": "cn", "sim_region": "", "device_id": String(now), "cdid": "",
            "iid": String(now + 1), "version_name": "3.3.0", "version_code": "30030000",
            "channel": "official", "build_mode": "master", "network_carrier": "",
            "ac": "wifi", "tz_name": "Asia/Shanghai", "resolution": "",
            "device_platform": "windows", "device_type": "Windows", "os_version": "Windows 11",
            "fp": String(now)
        ]
    }

    private static func parseWelfare(_ root: [String: Any]) -> [String: Any] {
        let status = int(root["status_code"])
        let rules = activityRules(root)
        let treasure = root["treasure"] as? [String: Any] ?? [:]
        let entitlements = root["play_entitlements"] as? [String: Any] ?? [:]
        let activity = root["activity_free_vip"] as? [String: Any] ?? [:]
        let membership = root["membership"] as? [String: Any] ?? [:]
        let calendar = activity["calendar_dates"] as? [[String: Any]] ?? []
        let today = todayString()
        let latest = string(activity["latest_apply_date"])
        let claimed = latest == today || calendar.contains { int($0["status"]) == 8 }
        let start = int(activity["start_time_sec"])
        let end = int(activity["end_time_sec"])
        let now = Int(Date().timeIntervalSince1970)
        let taskMinutes = (entitlements["reward_tasks_time_ms"] as? [Any] ?? [])
            .map { max(1, int($0) / 60_000) }
            .sorted()
        return [
            "statusCode": status,
            "statusMsg": string(root["status_info"]).isEmpty ? string(root["status_msg"]) : string(root["status_info"]),
            "entranceAuthorized": (treasure["config"] as? [String: Any])?["entrance_authorize"] as? Bool ?? true,
            "activityActive": start > 0 && end > now && start <= now,
            "activityStart": string(activity["start_date"]),
            "activityEnd": string(activity["end_date"]),
            "appliedCount": int(activity["applied_cnt"]),
            "latestApplyDate": latest,
            "todayClaimed": claimed,
            "pendingDays": calendar.filter { int($0["status"]) == 5 }.count,
            "rules": rules,
            "taskMinutes": taskMinutes,
            "tasksFinished": int(entitlements["reward_tasks_finished"]),
            "vipActive": membership["is_membership"] as? Bool ?? false,
            "vipType": string(membership["membership_type"]),
            "vipExpireAt": int(membership["expire_time"]) * 1000
        ]
    }

    private static func activityRules(_ root: [String: Any]) -> String {
        let activity = root["activity_free_vip"] as? [String: Any] ?? [:]
        let rules = activity["activity_rules"] as? [String: Any] ?? [:]
        return string(rules["content"])
    }

    private static func todayString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private static func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private static func int(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) ?? 0 }
        return 0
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
        if let value = song.qishui {
            row["trackID"] = value.trackID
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
        if let value = item.qishui {
            row["qishuiID"] = value.playlistID
            row["qishuiType"] = value.type
        }
        return row
    }
}
