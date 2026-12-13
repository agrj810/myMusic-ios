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
    /// 最近一次 progress 回调的时间，逐字歌词在两次 0.25s 回调之间做插值。
    @Published private(set) var positionUpdatedAt = Date()
    @Published private(set) var duration: Double = 0
    @Published private(set) var lyrics = LyricDoc()
    @Published private(set) var activeLyricIndex = 0
    @Published private(set) var errorMessage: String?
    @Published var repeatMode: RepeatMode = .sequence
    @Published private(set) var sleepTimerEnd: Date?
    @Published private(set) var normalizationGainDB: Float = 0
    @Published private(set) var playbackFormat: String = ""
    /// 0.5–2.0 倍播放速度；锁屏与 Widget 读取同一份状态。
    @Published private(set) var playbackRate: Float = 1.0

    struct ResolvedTrack {
        var song: Song
        var url: URL
        var stream: PlayableStream? = nil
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
    private var equalizerObserver: NSObjectProtocol?
    private var artworkCache: [String: UIImage] = [:]
    private var wasPlayingBeforeInterruption = false
    private var lyricTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var resolvedURLs: [String: URL] = [:]
    /// 最近一次过渡计划，界面用来显示「已按 96 BPM 对齐 6 拍」。
    @Published private(set) var lastAutomixPlan: AutomixPlan?
    private var prefetchAttempted: Set<String> = []
    private var sleepTimerTask: Task<Void, Never>?
    private var restoredPosition: Double = 0
    private var lastPersist = Date.distantPast
    private let queueKey = "myMusic.playbackQueue.v2"
    private var baseVolume: Float = 1
    private var normalizationLinearGain: Float = 1
    private var transitionGain: Float = 1
    private var transitionTask: Task<Void, Never>?
    private var transitionStarted = false
    static let volumeNormalizationKey = "myMusic.player.volumeNormalization"
    static let crossfadeEnabledKey = "myMusic.player.crossfade"
    static let crossfadeDurationKey = "myMusic.player.crossfadeDuration"
    static let playbackRateKey = "myMusic.player.playbackRate"

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    /// K 歌时压低伴奏音量；0…1，退出 K 歌恢复 1。
    var volume: Float {
        get { baseVolume }
        set {
            baseVolume = min(1, max(0, newValue))
            applyVolume()
        }
    }

    var volumeNormalizationEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.volumeNormalizationKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.volumeNormalizationKey)
            refreshVolumeNormalization()
        }
    }

    func refreshVolumeNormalization() {
        updateNormalization(for: current)
    }

    /// 智能过渡：歌曲结束前淡出，下一首开始时淡入。真正的双播放器重叠
    /// 会与现有 MTAudioProcessingTap 均衡器冲突，这里用同一播放器做无缝衔接。
    var crossfadeEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.crossfadeEnabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.crossfadeEnabledKey)
            if !newValue { cancelCrossfade() }
        }
    }

    static let automixBeatAlignKey = "myMusic.player.automixBeatAlign"
    /// 过渡按当前歌的 BPM 对齐到整拍（本地歌只有分析过才有 BPM）。
    var automixBeatAlign: Bool {
        get { UserDefaults.standard.object(forKey: Self.automixBeatAlignKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.automixBeatAlignKey) }
    }

    var crossfadeDuration: Double {
        get {
            let saved = UserDefaults.standard.double(forKey: Self.crossfadeDurationKey)
            return saved > 0 ? min(12, max(2, saved)) : 4
        }
        set { UserDefaults.standard.set(min(12, max(2, newValue)), forKey: Self.crossfadeDurationKey) }
    }

    var playbackRateLabel: String {
        var text = String(format: "%.2f", playbackRate)
        if text.hasSuffix("0") { text.removeLast() }
        return text + "×"
    }

    /// 0.5–2.0 倍。用 AVPlayer 的 rate 而不是重新解码，改速时保持当前播放位置。
    func setPlaybackRate(_ value: Float) {
        let clamped = min(2.0, max(0.5, value))
        playbackRate = clamped
        UserDefaults.standard.set(clamped, forKey: Self.playbackRateKey)
        if isPlaying {
            player.rate = clamped
        }
        updateNowPlaying()
        persistQueue()
    }

    private func applyVolume() {
        player.volume = min(1, max(0, baseVolume * normalizationLinearGain * transitionGain))
    }

    private func startFadeIn() {
        guard crossfadeEnabled else { transitionGain = 1; applyVolume(); return }
        transitionTask?.cancel()
        transitionGain = 0
        applyVolume()
        transitionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let steps = 12
            for step in 1...steps {
                guard !Task.isCancelled else { return }
                self.transitionGain = Float(step) / Float(steps)
                self.applyVolume()
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            self.transitionGain = 1
            self.applyVolume()
            self.transitionStarted = false
        }
    }

    /// 实际淡出提前量：与 startCrossfadeOut 用的同一个计划，保证淡出正好落在曲末。
    private var automixLeadSeconds: Double {
        AutomixPlanner.plan(for: current, target: crossfadeDuration,
                            aligned: automixBeatAlign).fadeSeconds
    }

    private func startCrossfadeOut() {
        guard crossfadeEnabled, !transitionStarted, isPlaying, duration > 8 else { return }
        transitionStarted = true
        transitionTask?.cancel()
        transitionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let plan = AutomixPlanner.plan(for: self.current, target: self.crossfadeDuration,
                                           aligned: self.automixBeatAlign)
            lastAutomixPlan = plan
            let seconds = plan.fadeSeconds
            let steps = max(8, Int(seconds * 8))
            for step in 1...steps {
                guard !Task.isCancelled, self.isPlaying else { return }
                self.transitionGain = max(0, 1 - Float(step) / Float(steps))
                self.applyVolume()
                try? await Task.sleep(nanoseconds: UInt64(seconds / Double(steps) * 1_000_000_000))
            }
            self.transitionGain = 0
            self.applyVolume()
            self.next(userInitiated: false)
        }
    }

    private func cancelCrossfade() {
        transitionTask?.cancel()
        transitionTask = nil
        transitionStarted = false
        transitionGain = 1
        applyVolume()
    }

    private func updateNormalization(for song: Song?) {
        let enabled = volumeNormalizationEnabled
        normalizationGainDB = enabled ? VolumeNormalization.gainDB(song) : 0
        normalizationLinearGain = enabled ? VolumeNormalization.linearGain(song) : 1
        applyVolume()
    }

    var hasNext: Bool { queue.count > 1 || repeatMode != .sequence }

    override init() {
        super.init()
        // 弱网下让 AVPlayer 先攒够一点缓冲再开播，宁可起播慢半秒，
        // 也不要播两秒停一下、时间轴 2→4→7 地跳。
        player.automaticallyWaitsToMinimizeStalling = true
        configureSession()
        configureRemoteCommands()
        installTimeObserver()
        installNotifications()
        if let saved = UserDefaults.standard.object(forKey: Self.playbackRateKey) as? NSNumber {
            playbackRate = min(2, max(0.5, saved.floatValue))
        }
        restoreQueue()
    }

    // MARK: - 对外操作

    func play(songs: [Song], startAt: Int = 0) {
        guard !songs.isEmpty else { return }
        queue = songs
        index = min(max(0, startAt), songs.count - 1)
        current = songs[index]
        resolvedURLs = [:]
        prefetchAttempted = []
        restoredPosition = 0
        cancelCrossfade()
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
        cancelCrossfade()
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
        player.rate = playbackRate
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
        cancelCrossfade()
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
        positionUpdatedAt = Date()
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

    func removeFromQueue(_ song: Song) {
        guard let found = queue.firstIndex(where: { $0.id == song.id }) else { return }
        let wasCurrent = queue[found].id == current?.id
        if wasCurrent {
            queue.remove(at: found)
            if queue.isEmpty {
                stop()
            } else {
                select(index: min(found, queue.count - 1))
            }
        } else {
            queue.remove(at: found)
            if queue.isEmpty {
                stop()
            } else {
                if found < index { index -= 1 }
                if index >= queue.count { index = queue.count - 1 }
                current = queue[index]
                persistQueue()
            }
        }
    }

    func moveInQueue(_ song: Song, by offset: Int) {
        guard let found = queue.firstIndex(where: { $0.id == song.id }) else { return }
        let target = max(0, min(queue.count - 1, found + offset))
        guard target != found else { return }
        let currentID = current?.id
        queue.swapAt(found, target)
        if queue[target].id == currentID { index = target }
        else if queue[found].id == currentID { index = found }
        persistQueue()
    }

    func stop() {
        ListeningStatsStore.shared.endCurrent()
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
                var streamInfo: PlayableStream?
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
                    streamInfo = resolved.stream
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
                self.playbackFormat = self.formatLabel(stream: streamInfo, url: url, song: song)
                let asset = AVURLAsset(url: url)
                let item = AVPlayerItem(asset: asset)
                // 倍速播放保持音高，避免 0.5× 变成低音、2× 变成花栗鼠。
                item.audioTimePitchAlgorithm = .spectral
                // 预缓冲 8 秒，弱网也能连续放；超过 8 秒还没攒够就由 AVPlayer 自己等。
                item.preferredForwardBufferDuration = 8
                if EqualizerController.shared.settings.enabled,
                   let mix = await EqualizerController.shared.makeAudioMix(for: asset) {
                    item.audioMix = mix
                }
                self.updateNormalization(for: song)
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
                    self.player.rate = self.playbackRate
                    self.isPlaying = true
                    self.startFadeIn()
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
        guard song.localPath == nil, resolvedURLs[song.id] == nil,
              !prefetchAttempted.contains(song.id), let resolver else { return }
        prefetchAttempted.insert(song.id)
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
        // 整队列 JSON 编码放到后台：队列几百首时在主线程编码会卡住
        // 0.25s 的进度回调和歌词滚动，表现就是时间轴隔几秒跳一下。
        let key = queueKey
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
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
                    self.positionUpdatedAt = Date()
                }
                if let item = self.player.currentItem {
                    let value = CMTimeGetSeconds(item.duration)
                    if value.isFinite, value > 0 { self.duration = value }
                }
                if let song = self.current {
                    ListeningStatsStore.shared.tick(song, isPlaying: self.isPlaying,
                                                    position: self.position, duration: self.duration)
                }
                self.refreshActiveLyric()
                if self.isPlaying, self.crossfadeEnabled, !self.transitionStarted,
                   self.duration > 8, self.repeatMode != .repeatOne,
                   self.current != nil, self.queue.count > 1,
                   self.duration - self.position <= self.automixLeadSeconds,
                   self.duration - self.position > 0 {
                    self.startCrossfadeOut()
                }
                if self.duration > 20, self.position > self.duration * 0.45 {
                    self.prefetchNextURL()
                }
                if self.isPlaying, Date().timeIntervalSince(self.lastPersist) > 8 {
                    self.persistQueue()
                }
            }
        }
    }

    private func formatLabel(stream: PlayableStream?, url: URL, song: Song) -> String {
        let ext = (stream?.codec.isEmpty == false ? stream?.codec : nil)
            ?? (stream?.ext.isEmpty == false ? stream?.ext : nil)
            ?? (url.pathExtension.isEmpty ? song.ext : url.pathExtension)
        var parts: [String] = []
        if !ext.isEmpty { parts.append(ext.uppercased()) }
        if let bitrate = stream?.bitrate, bitrate > 0 { parts.append("\(bitrate) kbps") }
        if let sampleRate = stream?.sampleRate, sampleRate > 0 { parts.append("\(sampleRate / 1000) kHz") }
        if let bitDepth = stream?.bitDepth, bitDepth > 0 { parts.append("\(bitDepth) bit") }
        if let quality = stream?.quality, quality != .auto { parts.append(quality.label) }
        return parts.joined(separator: " · ")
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

        equalizerObserver = NotificationCenter.default.addObserver(
            forName: .equalizerEnabledChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reloadForEqualizer() }
        }
    }

    private func reloadForEqualizer() {
        guard current != nil, player.currentItem != nil else { return }
        let wasPlaying = isPlaying
        restoredPosition = position
        Task { await loadCurrent(autoPlay: wasPlaying) }
    }

    private func handleTrackEnd() {
        ListeningStatsStore.shared.completeCurrent()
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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playbackRate),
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

// MARK: - 听歌统计

struct ListeningSession: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var songID: String
    var title: String
    var artist: String
    var source: String
    var cover: String
    var startedAt: Date
    var seconds: Double = 0
    var completed = false
}

struct ListeningRank: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var cover: String
    var seconds: Double
    var count: Int
}

/// 本地听歌统计：按会话累计实际播放时长，暂停不累计，换歌自动切会话。
/// 只存本机，不上传；清空统计不会影响喜欢、歌单或播放记录。
final class ListeningStatsStore: ObservableObject {
    static let shared = ListeningStatsStore()

    @Published private(set) var sessions: [ListeningSession] = []

    private let key = "myMusic.listeningStats.v1"
    private let maxSessions = 1000
    private var lastTick = Date()
    private var lastSave = Date.distantPast

    init() { load() }

    func begin(_ song: Song) {
        if let first = sessions.first, first.songID == song.id, !first.completed {
            lastTick = Date()
            return
        }
        sessions.insert(ListeningSession(
            songID: song.id, title: song.name, artist: song.artist,
            source: song.source, cover: song.cover, startedAt: Date()
        ), at: 0)
        if sessions.count > maxSessions {
            sessions = Array(sessions.prefix(maxSessions))
        }
        lastTick = Date()
        save()
    }

    func tick(_ song: Song, isPlaying: Bool, position: Double, duration: Double) {
        if isPlaying, (sessions.first?.songID != song.id || sessions.first?.completed == true) {
            begin(song)
        }
        let now = Date()
        let delta = min(max(now.timeIntervalSince(lastTick), 0), 1.0)
        lastTick = now
        guard isPlaying, !sessions.isEmpty else { return }
        sessions[0].seconds += delta
        if duration > 0, position >= max(0, duration - 1.5) {
            sessions[0].completed = true
        }
        if now.timeIntervalSince(lastSave) > 10 { save() }
    }

    func completeCurrent() {
        guard !sessions.isEmpty else { return }
        sessions[0].completed = true
        save()
    }

    func endCurrent() {
        save()
    }

    func clear() {
        sessions = []
        save()
    }

    var totalSeconds: Double { sessions.reduce(0) { $0 + $1.seconds } }

    var todaySeconds: Double {
        let calendar = Calendar.current
        return sessions.filter { calendar.isDateInToday($0.startedAt) }
            .reduce(0) { $0 + $1.seconds }
    }

    var last7DaysSeconds: Double {
        let start = Calendar.current.startOfDay(for: Date().addingTimeInterval(-6 * 86_400))
        return sessions.filter { $0.startedAt >= start }.reduce(0) { $0 + $1.seconds }
    }

    var topSongs: [ListeningRank] {
        let grouped = Dictionary(grouping: sessions.filter { $0.seconds >= 1 }, by: \.songID)
        return grouped.map { key, values in
            let first = values[0]
            return ListeningRank(id: key, title: first.title, artist: first.artist,
                                 cover: first.cover, seconds: values.reduce(0) { $0 + $1.seconds },
                                 count: values.count)
        }
        .sorted { $0.seconds > $1.seconds }
        .prefix(10)
        .map { $0 }
    }

    var recentSessions: [ListeningSession] { Array(sessions.prefix(20)) }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([ListeningSession].self, from: data) else { return }
        sessions = value
    }

    private func save() {
        lastSave = Date()
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
