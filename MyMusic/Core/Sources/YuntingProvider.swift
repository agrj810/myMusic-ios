import Foundation

/// 云听（radio.cn）移植。一个电台就是一个歌单：第一条是直播 HLS，后面是当天回听节目。
/// 上游 `YuntingProvider.kt` 的签名算法与接口路径保持一致。
final class YuntingProvider: MusicSourceProvider {
    let info = ProviderInfo(
        id: "yunting", name: "云听",
        recommendedPlaylists: true, playlistSongs: true, parsePlaylist: true,
        playlistCategories: true, loginRequired: false,
        note: "直播电台 + 央广当天回听，无搜索"
    )

    private let http = ProviderHTTP.shared
    private let apiBase = "https://ytmsout.radio.cn"
    private let signKey = "f0fc4c668392f9f9a447e48584c214ee"
    private let stationPage = "https://www.radio.cn/pc-portal/erji/radioStation.html"

    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        try await stations(categoryID: "0", provinceCode: "0").map { $0.playlist(province: "0") }
    }

    func categories(cookie: String) async throws -> [PlaylistCategory] {
        let types = (try? await categoriesRaw()) ?? []
        let provinces = (try? await provincesRaw()) ?? []
        return types.filter { $0.id != "0" }.map {
            PlaylistCategory(name: $0.categoryName, source: "yunting", group: "类型")
        } + provinces.map {
            PlaylistCategory(name: $0.provinceCode == 0 ? "央广" : $0.provinceName,
                             source: "yunting", group: "地区")
        }
    }

    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem] {
        guard page <= 1 else { return [] }
        let pair = splitCategory(id)
        return try await stations(categoryID: pair.0, provinceCode: pair.1).map { $0.playlist(province: pair.1) }
    }

    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        let pair = splitStation(id)
        guard let station = try await stations(categoryID: "0", provinceCode: pair.1)
            .first(where: { $0.contentID == pair.0 }) else {
            throw ProviderError.api("这个电台不在云听列表里：\(pair.0)")
        }
        var songs = [station.liveSong(province: pair.1)]
        songs.append(contentsOf: try await station.replaySongs(province: pair.1, http: http))
        return songs
    }

    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        let contentID = Self.stationID.firstGroup(in: link)?.0
            ?? link.split(separator: "@").first.map(String.init).flatMap { $0.allSatisfy(\.isNumber) ? $0 : nil }
            ?? ""
        let province = Self.stationProvince.firstGroup(in: link)?.0
            ?? link.split(separator: "@").dropFirst().first.map(String.init).flatMap { $0.allSatisfy(\.isNumber) ? $0 : nil }
            ?? "0"
        guard !contentID.isEmpty else { throw ProviderError.api("不是有效的云听电台链接") }
        guard let station = try await stations(categoryID: "0", provinceCode: province)
            .first(where: { $0.contentID == contentID }) else {
            throw ProviderError.api("找不到这个电台：\(contentID)")
        }
        let playlist = station.playlist(province: province)
        return CollectionResult(kind: .playlist, playlist: playlist,
                                songs: try await playlistSongs(cookie: cookie, id: playlist.id))
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        if song.extra["live"] != "1" {
            let fresh = await replayURL(song)
            let url = fresh.isEmpty ? song.url : fresh
            guard !url.isEmpty else { throw ProviderError.api("回听地址为空：\(song.name)") }
            return PlayableStream(url: url, ext: song.ext.isEmpty ? "m4a" : song.ext)
        }
        let contentID = song.extra["content_id"] ?? song.nativeID
        let province = song.extra["province"] ?? "0"
        let fresh = (try? await stations(categoryID: "0", provinceCode: province))?
            .first(where: { $0.contentID == contentID })?.streamURL ?? ""
        let url = fresh.isEmpty ? song.url : fresh
        guard !url.isEmpty else { throw ProviderError.api("直播地址为空：\(song.name)") }
        return PlayableStream(url: url, ext: "m3u8")
    }

    // MARK: - 接口

    private func categoriesRaw() async throws -> [YtCategory] {
        try await call(path: "/web/appCategory/list/all", params: ["t": "1"])
    }

    private func provincesRaw() async throws -> [YtProvince] {
        try await call(path: "/web/appProvince/list/all", params: ["t": "1"])
    }

    private func stations(categoryID: String, provinceCode: String) async throws -> [YtBroadcast] {
        try await call(path: "/web/appBroadcast/list",
                       params: ["categoryId": categoryID, "provinceCode": provinceCode])
    }

    private func listenBackIDs() async throws -> Set<String> {
        let list: [YtListenBack] = try await call(path: "/web/appBroadcast/listenbackList", params: ["provinceCode": ""])
        return Set(list.map(\.id).filter { !$0.isEmpty })
    }

    private func programs(contentID: String) async throws -> [YtProgram] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return try await call(path: "/web/appProgram/listByDate",
                              params: ["date": formatter.string(from: Date()), "broadcastId": contentID])
    }

    private func replayURL(_ song: Song) async -> String {
        let contentID = song.extra["content_id"] ?? ""
        let programID = song.extra["program_id"] ?? ""
        guard !contentID.isEmpty, !programID.isEmpty else { return "" }
        guard let program = (try? await programs(contentID: contentID))?
            .first(where: { $0.id == programID }) else { return "" }
        return program.playUrlHigh?.nonEmpty ?? program.playUrlLow?.nonEmpty ?? ""
    }

    private func call<T: Decodable>(path: String, params: [String: String]) async throws -> [T] {
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let sorted = params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined(separator: "&")
        let sign = MD5.hash("\(sorted)&timestamp=\(timestamp)&key=\(signKey)").uppercased()
        var url = apiBase + path
        let query = params.keys.sorted().map {
            "\(ProviderHTTP.encode($0))=\(ProviderHTTP.encode(params[$0] ?? ""))"
        }.joined(separator: "&")
        if !query.isEmpty { url += "?" + query }
        let result = try await http.get(url, headers: [
            "Content-Type": "application/json",
            "equipmentId": "0000",
            "platformCode": "WEB",
            "timestamp": timestamp,
            "sign": sign
        ], cookie: cookiePlaceholder)
        guard let root = result.jsonObject else { throw ProviderError.api("云听返回不是 JSON") }
        let code = (root["code"] as? NSNumber)?.intValue ?? -1
        guard code == 0 else {
            throw ProviderError.api((root["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "云听接口返回 \(code)")
        }
        let data = root["data"] as? [[String: Any]] ?? []
        let normalized = try JSONSerialization.data(withJSONObject: data)
        return try JSONDecoder().decode([T].self, from: normalized)
    }

    // The upstream web API accepts anonymous requests; the placeholder keeps the
    // shared `call` signature explicit without leaking a caller cookie.
    private var cookiePlaceholder: String { "" }

    private func splitCategory(_ id: String) -> (String, String) {
        if id.hasPrefix("c") { return (String(id.dropFirst()), "0") }
        if id.hasPrefix("p") { return ("0", String(id.dropFirst())) }
        return ("0", "0")
    }

    private func splitStation(_ id: String) -> (String, String) {
        let parts = id.split(separator: "@", maxSplits: 1).map(String.init)
        return (parts.first ?? id, parts.count > 1 ? parts[1] : "0")
    }

    private static let stationID = try! NSRegularExpression(pattern: #"[?&]id=(\d+)"#)
    private static let stationProvince = try! NSRegularExpression(pattern: #"[?&]province=(\d+)"#)
}

private struct YtCategory: Decodable {
    var id: String = ""
    var categoryName: String = ""
}

private struct YtProvince: Decodable {
    var provinceCode: Int = 0
    var provinceName: String = ""
}

private struct YtBroadcast: Decodable {
    var contentId: String = ""
    var title: String = ""
    var subtitle: String = ""
    var image: String = ""
    var playUrlLow: String?
    var mp3PlayUrlLow: String?
    var mp3PlayUrlHigh: String?
    var playUrlMulti: String?

    enum CodingKeys: String, CodingKey {
        case contentId, title, subtitle, image, playUrlLow, mp3PlayUrlLow, mp3PlayUrlHigh, playUrlMulti
    }

    var contentID: String { contentId }
    var streamURL: String {
        playUrlMulti?.nonEmpty ?? mp3PlayUrlHigh?.nonEmpty ?? mp3PlayUrlLow?.nonEmpty ?? playUrlLow?.nonEmpty ?? ""
    }

    func playlist(province: String) -> PlaylistItem {
        let live = subtitle.replacingOccurrences(of: "正在直播：", with: "")
        let caption = live.isEmpty || live == "暂无节目单" ? "直播中" : "正在直播：\(live)"
        return PlaylistItem(
            id: "\(contentId)@\(province)", source: "yunting", name: title, cover: image,
            trackCount: 0, creator: caption, intro: subtitle,
            link: "https://www.radio.cn/pc-portal/erji/radioStation.html?id=\(contentId)&province=\(province)",
            extra: ["content_id": contentId, "province": province]
        )
    }

    func liveSong(province: String) -> Song {
        let now = subtitle.replacingOccurrences(of: "正在直播：", with: "").trimmingCharacters(in: .whitespaces)
        let titleText = now.isEmpty || now == "暂无节目单" ? "直播 · \(title)" : "直播 · \(now)"
        return Song(
            id: "live:\(contentId)", source: "yunting", nativeID: contentId,
            name: titleText, artist: title, cover: image, durationMS: 0,
            url: streamURL, ext: "m3u8",
            link: "https://www.radio.cn/pc-portal/erji/radioStation.html?id=\(contentId)&province=\(province)",
            extra: ["live": "1", "content_id": contentId, "province": province, "station": title]
        )
    }

    func replaySongs(province: String, http: ProviderHTTP) async throws -> [Song] {
        let ids = (try? await (YuntingProviderBridge.shared.listenBackIDs())) ?? []
        guard ids.contains(contentId) else { return [] }
        let programs = (try? await YuntingProviderBridge.shared.programs(contentID: contentId)) ?? []
        return programs.compactMap { program in
            let url = program.playUrlHigh?.nonEmpty ?? program.playUrlLow?.nonEmpty ?? ""
            guard !url.isEmpty else { return nil }
            let seconds = max(0, Int((program.endTime - program.startTime) / 1000))
            return Song(
                id: "rp:\(program.id)", source: "yunting", nativeID: program.id,
                name: program.programName, artist: title, album: "回听",
                cover: program.image?.nonEmpty ?? image, durationMS: seconds * 1000,
                url: url, ext: "m4a",
                link: "https://www.radio.cn/pc-portal/erji/radioStation.html?id=\(contentId)&province=\(province)",
                extra: ["replay": "1", "content_id": contentId, "program_id": program.id,
                        "start": String(program.startTime), "end": String(program.endTime),
                        "province": province]
            )
        }
    }
}

private struct YtProgram: Decodable {
    var id: String = ""
    var programName: String = ""
    var startTime: Int64 = 0
    var endTime: Int64 = 0
    var playUrlLow: String?
    var playUrlHigh: String?
    var image: String?
}

private final class YuntingProviderBridge {
    static let shared = YuntingProviderBridge()
    private let yt = YuntingProvider()
    func listenBackIDs() async throws -> Set<String> { try await yt.listenBackIDsForBridge() }
    func programs(contentID: String) async throws -> [YtProgram] { try await yt.programsForBridge(contentID: contentID) }
}

private extension YuntingProvider {
    func listenBackIDsForBridge() async throws -> Set<String> {
        let list: [YtListenBack] = try await call(path: "/web/appBroadcast/listenbackList", params: ["provinceCode": ""])
        return Set(list.map(\.id).filter { !$0.isEmpty })
    }
    func programsForBridge(contentID: String) async throws -> [YtProgram] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return try await call(path: "/web/appProgram/listByDate",
                              params: ["date": formatter.string(from: Date()), "broadcastId": contentID])
    }
}

private struct YtListenBack: Decodable { var id: String = "" }

private extension String {
    var nonEmpty: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}

private extension NSRegularExpression {
    func firstGroup(in string: String) -> (String, String?)? {
        let range = NSRange(string.startIndex..., in: string)
        guard let match = firstMatch(in: string, options: [], range: range) else { return nil }
        func group(_ index: Int) -> String? {
            guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: string) else { return nil }
            return String(string[range])
        }
        return (group(1) ?? "", group(2))
    }
}
