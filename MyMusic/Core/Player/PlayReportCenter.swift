import Foundation
import Combine
import CodaCore

/// 播放上报。当前能无签名直报的平台：
/// - 酷我：`log.kuwo.cn/music.yl` 的内部埋点，Base64 键值文本，尽力而为；
/// - QQ：`stat6.y.qq.com` 的播放信标，需要数字 `song_id`，MHub 结果通常没有，拿不到就跳过；
/// - 酷狗：CSCC `d.kugou.com` 的 start/end 加密事件，另写最近播放历史；
/// - Subsonic：标准 `scrobble`。
/// 网易云需要 eapi 加密与登录 MUSIC_U，未在 iOS 侧复刻；不伪装成“已全量上报”。
final class PlayReportCenter: ObservableObject {
    static let shared = PlayReportCenter()

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Keys.enabled) }
    }
    @Published private(set) var lastMessage: String?

    private enum Keys {
        static let enabled = "myMusic.playReport.enabled"
        static let guid = "myMusic.playReport.guid"
    }

    private weak var player: AudioPlayer?
    private var timer: Timer?
    private var current: Song?
    private var played: TimeInterval = 0
    private var startedAt = Date()
    private var lastTick = Date()
    private var wasPlaying = false
    private var reportedForCurrent = false
    private var kugouStarted = false

    private init() {
        enabled = UserDefaults.standard.object(forKey: Keys.enabled) as? Bool ?? true
    }

    @MainActor
    func attach(_ player: AudioPlayer) {
        guard self.player !== player else { return }
        self.player = player
        lastTick = Date()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    @MainActor
    func noteTrackChanged(_ song: Song?) {
        if let current, current.id != song?.id {
            finish(reason: .next)
        }
        current = song
        played = 0
        startedAt = Date()
        reportedForCurrent = false
        kugouStarted = false
        lastTick = Date()
    }

    @MainActor
    private func tick() {
        guard let player else { return }
        let now = Date()
        let delta = now.timeIntervalSince(lastTick)
        lastTick = now
        if player.current?.id != current?.id {
            noteTrackChanged(player.current)
        }
        if player.isPlaying {
            played += min(max(delta, 0), 2)
            maybeStartKugou()
        } else if wasPlaying {
            finish(reason: .pause)
        }
        wasPlaying = player.isPlaying
    }

    private enum EndReason { case pause, next, finished }

    @MainActor
    private func finish(reason: EndReason) {
        guard enabled, let current, !reportedForCurrent, played >= 3 else { return }
        reportedForCurrent = true
        let source = SourceCatalog.canonical(current.source)
        switch source {
        case "kuwo": sendKuwo(current)
        case "qq": sendQQ(current, reason: reason)
        case "subsonic": sendSubsonic(current, completed: reason == .finished)
        case "kugou": sendKugou(current, reason: reason)
        default: break
        }
    }

    @MainActor
    private func sendKuwo(_ song: Song) {
        guard let rid = song.extra["rid"] ?? (song.nativeID.isEmpty ? nil : song.nativeID) else { return }
        let cookie = cookieValues(for: "kuwo")
        let fields: [String: String] = [
            "SRC": "web_2.0", "ACT": "PLAY_MUSIC", "T": "0", "PROD": "web", "PLAT": "WIN32",
            "VER": "2.0", "FROM": "www", "UI": cookie["userid"] ?? "", "U": cookie["sid"] ?? "",
            "DUR": "\(max(0, song.durationMS / 1000))", "PT": "\(Int(played))", "FMT": "mp3", "BR": "",
            "PSRC": "web->歌曲播放->(\(rid))", "LSRC": "", "OSV": "", "NE": "2", "PTYPE": "1", "RID": rid
        ]
        let text = "2<" + fields.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: "|") + ">"
        guard let data = text.data(using: .utf8) else { return }
        var request = URLRequest(url: URL(string: "https://log.kuwo.cn/music.yl")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("text/plain;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(data.base64EncodedString().utf8)
        let seconds = Int(played)
        Task { @MainActor in
            _ = try? await URLSession.shared.data(for: request)
            lastMessage = "已上报酷我播放（\(seconds) 秒）"
        }
    }

    @MainActor
    private func kugouSongID(_ song: Song) -> String? {
        let raw = song.extra["mix_song_id"] ?? song.extra["album_audio_id"] ?? ""
        guard !raw.isEmpty, raw != "0", Int64(raw) != nil else { return nil }
        return raw
    }

    @MainActor
    private func maybeStartKugou() {
        guard enabled, !kugouStarted, played >= 3,
              let song = current, SourceCatalog.canonical(song.source) == "kugou",
              let songID = kugouSongID(song) else { return }
        kugouStarted = true
        Task { @MainActor in
            do {
                try await MyMusicKugouBridge.reportPlaybackStart(songID: songID)
                lastMessage = "已开始上报酷狗播放"
            } catch {
                lastMessage = "酷狗上报未登录或失败：\(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func sendKugou(_ song: Song, reason: EndReason) {
        guard let songID = kugouSongID(song) else { return }
        let seconds = Int(played)
        let completed = reason == .finished
        let start = startedAt
        Task { @MainActor in
            // 历史与收听统计是两条独立链路；任一失败都不重放已发出的写请求。
            try? await MyMusicKugouBridge.uploadPlaybackHistory(songID: songID, playedAt: start)
            do {
                try await MyMusicKugouBridge.reportPlaybackEnd(songID: songID,
                                                               durationMS: max(0, seconds * 1000),
                                                               completed: completed)
                lastMessage = "已上报酷狗播放（\(seconds) 秒）"
            } catch {
                lastMessage = "酷狗结束上报失败：\(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func sendSubsonic(_ song: Song, completed: Bool) {
        guard let provider = SourceRegistry.shared.provider("subsonic") as? SubsonicProvider else { return }
        let seconds = Int(played)
        Task { @MainActor in
            do {
                try await provider.scrobble(song, completed: completed)
                lastMessage = "已上报 Subsonic 播放（\(seconds) 秒）"
            } catch {
                lastMessage = "Subsonic 上报失败：\(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func sendQQ(_ song: Song, reason: EndReason) {
        guard let songID = song.extra["song_id"], songID.allSatisfy(\.isNumber) else { return }
        let guid = UserDefaults.standard.string(forKey: Keys.guid) ?? {
            let value = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            UserDefaults.standard.set(value, forKey: Keys.guid)
            return value
        }()
        var components = URLComponents(string: "https://stat6.y.qq.com/pc/fcgi-bin/cgi_music_webreport.fcg")!
        components.queryItems = [
            .init(name: "Count", value: "1"), .init(name: "Fqq", value: "0"),
            .init(name: "Fguid", value: guid), .init(name: "Ffromtag1", value: "10050"),
            .init(name: "Ffromtag2", value: songID), .init(name: "Fsong_id", value: songID),
            .init(name: "Fplay_time", value: "\(Int(played))"),
            .init(name: "Fstart_time", value: "\(Int(startedAt.timeIntervalSince1970))"),
            .init(name: "Ftype", value: "3"), .init(name: "Fversion", value: "1"),
            .init(name: "Fid1", value: "0")
        ]
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        let seconds = Int(played)
        Task { @MainActor in
            _ = try? await URLSession.shared.data(for: request)
            lastMessage = "已上报 QQ 播放（\(seconds) 秒）"
        }
    }

    private func cookieValues(for source: String) -> [String: String] {
        let raw = SecretStore.migrate(key: "cookie-\(source)",
                                      from: "myMusic.cookie.\(source)") ?? ""
        return raw.split(separator: ";").reduce(into: [:]) { result, part in
            let pieces = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pieces.count == 2 else { return }
            result[pieces[0].trimmingCharacters(in: .whitespaces)] = pieces[1].trimmingCharacters(in: .whitespaces)
        }
    }
}
