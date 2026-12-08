import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// 单实例播放器：AVPlayer + 后台播放 + 锁屏控制 + 歌词时间轴。
/// Android 版用 ExoPlayer/Media3，iOS 侧对应 AVPlayer；均衡器等后续可用 AVAudioEngine 接。
@MainActor
final class AudioPlayer: NSObject, ObservableObject {
    enum RepeatMode: String, CaseIterable, Identifiable, Codable {
        case sequence
        case repeatOne
        case shuffle

        var id: String { rawValue }
        var label: String {
            switch self {
            case .sequence: return "顺序播放"
            case .repeatOne: return "单曲循环"
            case .shuffle: return "随机播放"
            }
        }
        var icon: String {
            switch self {
            case .sequence: return "repeat"
            case .repeatOne: return "repeat.1"
            case .shuffle: return "shuffle"
            }
        }
    }

    @Published private(set) var current: Song?
    @Published private(set) var queue: [Song] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var lyrics = LyricDoc()
    @Published private(set) var activeLyricIndex = 0
    @Published private(set) var errorMessage: String?
    @Published var repeatMode: RepeatMode = .sequence
    @Published private(set) var sleepTimerEnd: Date?

    struct ResolvedTrack {
        var song: Song
        var url: URL
    }

    /// AppModel 注入：平台歌曲 → 可播放 URL 与换源后的歌曲。本地歌曲自己解析。
    var resolver: (@MainActor (Song) async throws -> ResolvedTrack)?
    /// AppModel 注入：按歌曲所属音源取歌词；为空时回退到网易云公开接口。
    var lyricsResolver: (@MainActor (Song) async throws -> LyricDoc)?
    /// 切歌回调（主题取色、最近播放、预加载下一首）。
    var onSongChange: ((Song) -> Void)?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var artworkCache: [String: UIImage] = [:]
    private var wasPlayingBeforeInterruption = false
    private var lyricTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var resolvedURLs: [String: URL] = [:]
    private var sleepTimerTask: Task<Void, Never>?
    private var restoredPosition: Double = 0
    private var lastPersist = Date.distantPast
    private let queueKey = "myMusic.playbackQueue.v2"

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    var hasNext: Bool { queue.count > 1 || repeatMode != .sequence }

    override init() {
        super.init()
        configureSession()
        configureRemoteCommands()
        installTimeObserver()
        installNotifications()
        restoreQueue()
    }

    // MARK: - 对外操作

    func play(songs: [Song], startAt: Int = 0) {
        guard !songs.isEmpty else { return }
        queue = songs
        index = min(max(0, startAt), songs.count - 1)
        current = songs[index]
        resolvedURLs = [:]
        restoredPosition = 0
        persistQueue()
        Task { await loadCurrent(autoPlay: true) }
    }

    func playSingle(_ song: Song) {
        play(songs: [song])
    }

    func togglePlay() {
        guard current != nil else { return }
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
        persistQueue()
    }

    func resume() {
        guard current != nil else { return }
        if player.currentItem == nil {
            Task { await loadCurrent(autoPlay: true) }
            return
        }
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func next(userInitiated: Bool = true) {
        guard !queue.isEmpty else { return }
        if repeatMode == .repeatOne, !userInitiated {
            seek(to: 0)
            resume()
            return
        }
        if repeatMode == .shuffle, queue.count > 1 {
            var nextIndex = index
            while nextIndex == index { nextIndex = Int.random(in: 0..<queue.count) }
            select(index: nextIndex)
        } else if index + 1 < queue.count {
            select(index: index + 1)
        } else {
            select(index: 0)
        }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if position > 3 {
            seek(to: 0)
            return
        }
        select(index: index > 0 ? index - 1 : queue.count - 1)
    }

    func select(index newIndex: Int) {
        guard queue.indices.contains(newIndex) else { return }
        index = newIndex
        current = queue[newIndex]
        restoredPosition = 0
        persistQueue()
        Task { await loadCurrent(autoPlay: true) }
    }

    /// 「下一首播放」：插到当前歌曲之后，不打断正在播放的这首。
    func playNext(_ song: Song) {
        guard !queue.isEmpty else {
            playSingle(song)
            return
        }
        let currentID = current?.id
        queue.removeAll { $0.id == song.id && $0.id != currentID }
        if let currentID, let idx = queue.firstIndex(where: { $0.id == currentID }) {
            index = idx
        }
        let target = min(max(0, index) + 1, queue.count)
        queue.insert(song, at: target)
        persistQueue()
    }

    func jump(to song: Song) {
        if let found = queue.firstIndex(where: { $0.id == song.id }) {
            select(index: found)
        } else {
            queue.insert(song, at: min(index + 1, queue.count))
            select(index: queue.firstIndex(where: { $0.id == song.id }) ?? 0)
        }
        persistQueue()
    }

    func seek(to seconds: Double) {
        guard current != nil else { return }
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        position = target
        refreshActiveLyric()
        updateNowPlaying()
        persistQueue()
    }

    func clearError() { errorMessage = nil }

    /// 定时关闭：到点暂停。再次设置会覆盖上一个计时器。
    func setSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        guard let minutes, minutes > 0 else {
            sleepTimerEnd = nil
            return
        }
        sleepTimerEnd = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTimerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.pause()
                self?.sleepTimerEnd = nil
            }
        }
    }

    var sleepTimerRemainingText: String {
        guard let end = sleepTimerEnd else { return "未设置" }
        let seconds = max(0, Int(end.timeIntervalSinceNow))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func removeFromQueue(at offsets: IndexSet) {
        queue.remove(atOffsets: offsets)
        if queue.isEmpty {
            stop()
            return
        }
        index = min(index, queue.count - 1)
        current = queue[index]
        persistQueue()
    }

    func stop() {
        sleepTimerTask?.cancel()
        sleepTimerEnd = nil
        loadTask?.cancel()
        lyricTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        current = nil
        queue = []
        lyrics = LyricDoc()
        duration = 0
        position = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        UserDefaults.standard.removeObject(forKey: queueKey)
    }

    // MARK: - 加载

    private func loadCurrent(autoPlay: Bool) async {
        guard var song = current else { return }
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        lyrics = LyricDoc()
        activeLyricIndex = 0
        position = 0
        duration = song.durationSeconds
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url: URL
                if let local = song.localPath, FileManager.default.fileExists(atPath: local) {
                    url = URL(fileURLWithPath: local)
                } else if let cached = await PlaybackCache.shared.cachedFile(for: song) {
                    url = cached
                } else if let cached = self.resolvedURLs[song.id] {
                    url = cached
                } else {
                    guard let resolver = self.resolver else { throw MusicAPIError.unavailable }
                    let resolved = try await resolver(song)
                    url = resolved.url
                    if resolved.song.source != song.source || resolved.song.nativeID != song.nativeID {
                        var played = resolved.song
                        played.extra["origin_source"] = song.source
                        played.extra["origin_id"] = song.nativeID
                        self.queue[self.index] = played
                        self.current = played
                        song = played
                    }
                    self.resolvedURLs[song.id] = url
                }
                try Task.checkCancellation()
                let item = AVPlayerItem(url: url)
                self.player.replaceCurrentItem(with: item)
                self.duration = max(song.durationSeconds, 0)
                if self.restoredPosition > 0 {
                    let resumeAt = self.restoredPosition
                    self.restoredPosition = 0
                    _ = await self.player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600),
                                               toleranceBefore: .zero, toleranceAfter: .zero)
                    self.position = resumeAt
                }
                if autoPlay {
                    self.player.play()
                    self.isPlaying = true
                    if !url.isFileURL {
                        Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                            guard let self else { return }
                            let actual = CMTimeGetSeconds(self.player.currentItem?.duration ?? .zero)
                            guard actual.isFinite, actual > 61 else { return }
                            await PlaybackCache.shared.store(remoteURL: url, song: song)
                        }
                    }
                }
                self.isLoading = false
                self.onSongChange?(song)
                self.updateNowPlaying()
                self.loadLyrics(for: song)
                self.prefetchNextURL()
                self.persistQueue()
            } catch is CancellationError {
                return
            } catch {
                self.isLoading = false
                self.isPlaying = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func loadLyrics(for song: Song) {
        lyricTask?.cancel()
        if let text = LocalLibrary.lyric(for: song) {
            lyrics = LRCParser.parse(original: text, translation: nil)
            return
        }
        guard !song.isLocal else { return }
        lyricTask = Task { [weak self] in
            guard let self else { return }
            let doc: LyricDoc?
            if let lyricsResolver = self.lyricsResolver {
                doc = try? await lyricsResolver(song)
            } else {
                doc = try? await NetEaseAPI.shared.lyrics(for: song)
            }
            guard let doc else { return }
            try? Task.checkCancellation()
            guard self.current?.id == song.id else { return }
            self.lyrics = doc
            self.refreshActiveLyric()
        }
    }

    private func prefetchNextURL() {
        guard repeatMode != .shuffle, queue.indices.contains(index + 1) else { return }
        let song = queue[index + 1]
        guard song.localPath == nil, resolvedURLs[song.id] == nil, let resolver else { return }
        Task { [weak self] in
            guard let track = try? await resolver(song) else { return }
            self?.resolvedURLs[song.id] = track.url
        }
    }

    // MARK: - 队列持久化

    private struct QueueSnapshot: Codable {
        var queue: [Song]
        var index: Int
        var position: Double
        var repeatMode: RepeatMode
    }

    private func persistQueue() {
        guard !queue.isEmpty else { return }
        lastPersist = Date()
        let snapshot = QueueSnapshot(queue: queue, index: index, position: position,
                                     repeatMode: repeatMode)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: queueKey)
    }

    private func restoreQueue() {
        guard let data = UserDefaults.standard.data(forKey: queueKey),
              let snapshot = try? JSONDecoder().decode(QueueSnapshot.self, from: data),
              !snapshot.queue.isEmpty else { return }
        queue = snapshot.queue
        index = min(max(0, snapshot.index), queue.count - 1)
        current = queue[index]
        repeatMode = snapshot.repeatMode
        restoredPosition = max(0, snapshot.position)
        position = restoredPosition
        duration = current?.durationSeconds ?? 0
        isPlaying = false
    }

    // MARK: - 进度与歌词

    private func installTimeObserver() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                let seconds = CMTimeGetSeconds(time)
                if seconds.isFinite {
                    self.position = max(0, seconds)
                }
                if let item = self.player.currentItem {
                    let value = CMTimeGetSeconds(item.duration)
                    if value.isFinite, value > 0 { self.duration = value }
                }
                self.refreshActiveLyric()
                if self.isPlaying, Date().timeIntervalSince(self.lastPersist) > 8 {
                    self.persistQueue()
                }
            }
        }
    }

    private func refreshActiveLyric() {
        guard !lyrics.isEmpty else { return }
        let index = lyrics.index(at: position)
        if index != activeLyricIndex { activeLyricIndex = index }
    }

    // MARK: - 通知

    private func installNotifications() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleTrackEnd() }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor in
                guard let self else { return }
                if type == .began {
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    self.pause()
                } else if type == .ended {
                    let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                    if options.contains(.shouldResume), self.wasPlayingBeforeInterruption {
                        self.resume()
                    }
                }
            }
        }

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
            if reason == .oldDeviceUnavailable {
                Task { @MainActor in self?.pause() }
            }
        }
    }

    private func handleTrackEnd() {
        if repeatMode == .repeatOne {
            seek(to: 0)
            resume()
        } else {
            next(userInitiated: false)
        }
    }

    // MARK: - 音频会话 / 锁屏

    private func configureSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // 模拟器或受限环境下失败也不阻止播放
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying(artwork: UIImage? = nil) {
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.name,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyAlbumTitle: song.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let image = artwork ?? artworkCache[song.cover] {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if artwork == nil, !song.cover.isEmpty, artworkCache[song.cover] == nil {
            Task { [weak self] in
                guard let image = await ImageStore.shared.image(for: song.cover) else { return }
                self?.artworkCache[song.cover] = image
                self?.updateNowPlaying(artwork: image)
            }
        }
    }
}
