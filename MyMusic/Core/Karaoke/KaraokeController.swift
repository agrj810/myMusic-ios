import Foundation
import AVFoundation
import Combine

/// 本地 K 歌录制：边播伴奏边录麦克风，结束后生成可回放、可分享的 take。
/// 音准评分需要伴奏分离与参考旋律，iOS 这版先给“演唱覆盖分”（有持续人声的时长占比），
/// 不伪造音准分数；take 的音频本身不做任何压缩或混音，保真留给系统分享/剪辑。
@MainActor
final class KaraokeController: ObservableObject {
    struct Take: Identifiable, Codable, Equatable {
        var id: String = UUID().uuidString
        var songID: String
        var songName: String
        var artist: String
        var fileName: String
        var createdAt: Date
        var duration: Double
        var score: Int
        var pitchScore: Int? = nil
        var pitchDetail: String? = nil

        var url: URL { KaraokeFiles.directory.appendingPathComponent(fileName) }
    }

    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var level: Double = 0
    @Published private(set) var takes: [Take] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var previewingID: String?
    @Published private(set) var permissionDenied = false
    @Published private(set) var processingIDs = Set<String>()

    private var recorder: AVAudioRecorder?
    private var preview: AVAudioPlayer?
    private var timer: Timer?
    private var currentSong: Song?
    private var currentFileName: String?
    private weak var player: AudioPlayer?
    private var frames = 0
    private var voicedFrames = 0
    private var startedAt = Date()


    init() {
        loadTakes()
    }

    // MARK: - 录制

    func toggle(song: Song, player: AudioPlayer) {
        if isRecording {
            stop()
        } else {
            requestPermissionThenStart(song: song, player: player)
        }
    }

    private func requestPermissionThenStart(song: Song, player: AudioPlayer) {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            start(song: song, player: player)
        case .denied:
            permissionDenied = true
            errorMessage = "麦克风权限被关闭，请到系统设置里允许 myMusic 使用麦克风。"
        case .undetermined:
            session.requestRecordPermission { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted {
                        self.start(song: song, player: player)
                    } else {
                        self.permissionDenied = true
                        self.errorMessage = "没有拿到麦克风权限，无法录制 K 歌。"
                    }
                }
            }
        @unknown default:
            errorMessage = "当前设备无法确认麦克风权限。"
        }
    }

    private func start(song: Song, player: AudioPlayer) {
        guard !isRecording else { return }
        errorMessage = nil
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: [])
            let name = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).m4a"
            let url = KaraokeFiles.directory.appendingPathComponent(name)
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            recorder.prepareToRecord()
            guard recorder.record() else { throw NSError(domain: "Karaoke", code: 1,
                                                         userInfo: [NSLocalizedDescriptionKey: "录音启动失败"]) }
            self.recorder = recorder
            self.player = player
            self.currentSong = song
            self.currentFileName = name
            self.startedAt = Date()
            self.frames = 0
            self.voicedFrames = 0
            self.elapsed = 0
            self.level = 0
            self.isRecording = true
            self.preview?.stop()
            self.previewingID = nil
            player.resume()
            let timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } catch {
            errorMessage = "录音启动失败：\(error.localizedDescription)"
            isRecording = false
        }
    }

    private func tick() {
        guard let recorder, isRecording else { return }
        recorder.updateMeters()
        let power = Double(recorder.averagePower(forChannel: 0))
        // -60 dB…0 dB 映射到 0…1，低于 -55 dB 视为静音。
        let normalized = max(0, min(1, (power + 55) / 55))
        level = normalized
        elapsed = recorder.currentTime
        if player?.isPlaying == true {
            frames += 1
            if normalized > 0.18 { voicedFrames += 1 }
        }
    }

    func stop() {
        guard isRecording else { return }
        let duration = recorder?.currentTime ?? elapsed
        recorder?.stop()
        recorder = nil
        timer?.invalidate()
        timer = nil
        isRecording = false
        level = 0
        player?.pause()
        restorePlaybackSession()
        guard let song = currentSong else { return }
        let score = frames > 0 ? Int((Double(voicedFrames) / Double(frames) * 100).rounded()) : 0
        guard let fileName = currentFileName else { return }
        let recorded = KaraokeFiles.directory.appendingPathComponent(fileName)
        var take = Take(songID: song.id, songName: song.name, artist: song.artist,
                        fileName: recorded.lastPathComponent, createdAt: Date(),
                        duration: duration, score: min(100, max(0, score)))
        if FileManager.default.fileExists(atPath: recorded.path) {
            let index = takes.count
            takes.insert(take, at: 0)
            saveTakes()
            Task { @MainActor [weak self] in
                var source = recorded
                let gain = KaraokePreferences.micGainDB
                if abs(gain) > 0.1 {
                    if let processed = try? await Task.detached(priority: .utility, operation: {
                        try KaraokeEffects.gain(input: source, decibels: Float(gain))
                    }).value {
                        _ = try? FileManager.default.replaceItemAt(source, withItemAt: processed)
                    }
                }
                guard let metrics = try? await Task.detached(priority: .utility, operation: {
                    try KaraokePitchAnalyzer.analyze(url: source)
                }).value else { return }
                take.pitchScore = metrics.score
                var detail = String(format: "有声 %.0f%% · 稳定 %.0f%% · 中位 %.0f Hz",
                                    metrics.voicedRatio * 100, metrics.stableRatio * 100, metrics.medianHz)
                if abs(gain) > 0.1 { detail += String(format: " · 增益 %+.0f dB", gain) }
                take.pitchDetail = detail
                if let self, self.takes.indices.contains(index) {
                    self.takes[index] = take
                    self.saveTakes()
                }
            }
        }
        currentFileName = nil
        elapsed = 0
    }

    private func restorePlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true, options: [])
    }

    // MARK: - 回放与分享

    func previewTake(_ take: Take) {
        if previewingID == take.id {
            stopPreview()
            return
        }
        do {
            preview?.stop()
            preview = try AVAudioPlayer(contentsOf: take.url)
            preview?.prepareToPlay()
            preview?.play()
            previewingID = take.id
        } catch {
            errorMessage = "试听失败：\(error.localizedDescription)"
        }
    }

    func stopPreview() {
        preview?.stop()
        preview = nil
        previewingID = nil
    }

    func delete(_ take: Take) {
        try? FileManager.default.removeItem(at: take.url)
        takes.removeAll { $0.id == take.id }
        if previewingID == take.id {
            preview?.stop()
            previewingID = nil
        }
        saveTakes()
    }

    func applyReverb(_ take: Take) {
        guard !processingIDs.contains(take.id) else { return }
        processingIDs.insert(take.id)
        let source = take.url
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.processingIDs.remove(take.id) }
            let processed = try? await Task.detached(priority: .utility) {
                try KaraokeEffects.reverb(input: source)
            }.value
            guard let processed else {
                self.errorMessage = "混响处理失败"
                return
            }
            do {
                _ = try FileManager.default.replaceItemAt(source, withItemAt: processed)
                if let index = self.takes.firstIndex(where: { $0.id == take.id }) {
                    self.takes[index].pitchDetail = "已加混响"
                    self.saveTakes()
                }
            } catch {
                self.errorMessage = "混响保存失败：\(error.localizedDescription)"
            }
        }
    }


    func shiftPitch(_ take: Take, semitones: Float) {
        guard !processingIDs.contains(take.id) else { return }
        processingIDs.insert(take.id)
        let source = take.url
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.processingIDs.remove(take.id) }
            let processed = try? await Task.detached(priority: .utility) {
                try KaraokeEffects.pitchShift(input: source, semitones: semitones)
            }.value
            guard let processed else {
                self.errorMessage = "升降调处理失败"
                return
            }
            do {
                _ = try FileManager.default.replaceItemAt(source, withItemAt: processed)
                if let index = self.takes.firstIndex(where: { $0.id == take.id }) {
                    self.takes[index].pitchDetail = String(format: "已移调 %+.0f 半音", semitones)
                    self.saveTakes()
                }
            } catch {
                self.errorMessage = "升降调保存失败：\(error.localizedDescription)"
            }
        }
    }

    func rename(_ take: Take, to name: String) {
        guard let index = takes.firstIndex(where: { $0.id == take.id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        takes[index].songName = trimmed
        saveTakes()
    }

    private func loadTakes() {
        guard let data = try? Data(contentsOf: KaraokeFiles.indexURL),
              let decoded = try? JSONDecoder().decode([Take].self, from: data) else { return }
        takes = decoded.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    private func saveTakes() {
        guard let data = try? JSONEncoder().encode(takes) else { return }
        try? data.write(to: KaraokeFiles.indexURL, options: .atomic)
    }
}

private enum KaraokeFiles {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Karaoke", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static var indexURL: URL { directory.appendingPathComponent("takes.json") }
}
