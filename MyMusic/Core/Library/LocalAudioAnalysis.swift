import Foundation
import AVFoundation

/// 本地音频的轻量分析：采样峰值、RMS 响度、能量onset 估算节拍。
/// 结果按“路径 + 文件大小 + 修改时间”缓存到 Documents/local-audio-analysis.json；
/// 每处理 100 个缓冲写一次检查点，进程被杀后下次可从 analyzedFrames 继续。
struct LocalAudioMetrics: Codable, Equatable, Sendable {
    var peakDB: Double = -120
    var rmsDB: Double = -120
    var estimatedBPM: Double = 0
    var beatCount: Int = 0
    var analyzedFrames: Int64 = 0
    var totalFrames: Int64 = 0
    var completed = false
    var updatedAt: Date = Date()

    var summary: String {
        guard completed else {
            return String(format: "分析中 %.0f%%", totalFrames > 0 ? Double(analyzedFrames) / Double(totalFrames) * 100 : 0)
        }
        var parts = [String(format: "RMS %.1f dB", rmsDB), String(format: "峰值 %.1f dB", peakDB)]
        if estimatedBPM > 0 { parts.append(String(format: "约 %.0f BPM", estimatedBPM)) }
        return parts.joined(separator: " · ")
    }
}

enum LocalAudioAnalyzer {
    private struct CacheFile: Codable {
        var metrics: [String: LocalAudioMetrics] = [:]
    }

    private static let lock = NSLock()
    private static var cache: [String: LocalAudioMetrics] = [:]
    private static var loaded = false

    private static var cacheURL: URL {
        LocalLibrary.documents.appendingPathComponent("local-audio-analysis.json")
    }

    static func cachedMetrics(for song: Song) -> LocalAudioMetrics? {
        guard let path = song.localPath else { return nil }
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return cache[key(for: path)]
    }

    /// 分析或继续分析一首本地歌。同步阻塞，调用方应放到后台 Task。
    static func analyze(song: Song, force: Bool = false) throws -> LocalAudioMetrics {
        guard let path = song.localPath else { throw AnalysisError.noLocalFile }
        let url = URL(fileURLWithPath: path)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let key = cacheKey(path: path, size: values?.fileSize ?? 0,
                           modified: values?.contentModificationDate ?? .distantPast)

        lock.lock()
        loadIfNeeded()
        var metrics = cache[key] ?? LocalAudioMetrics()
        let finished = metrics.completed
        lock.unlock()
        if finished && !force { return metrics }

        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let total = file.length
        metrics.totalFrames = total
        if force {
            metrics = LocalAudioMetrics(totalFrames: total)
        }
        if metrics.analyzedFrames > 0 && metrics.analyzedFrames < total {
            file.framePosition = metrics.analyzedFrames
        } else {
            metrics.analyzedFrames = 0
            metrics.peakDB = -120
            metrics.rmsDB = -120
            metrics.beatCount = 0
            metrics.estimatedBPM = 0
        }

        let chunk: AVAudioFrameCount = 4096
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw AnalysisError.unreadable
        }
        var sumSquares = 0.0
        var sampleCount = 0
        var peak = 0.0
        var chunkIndex = 0
        var lastOnsetFrame = Int64(-44100)
        var onsetFrames: [Int64] = []
        let sampleRate = max(1, format.sampleRate)

        while file.framePosition < total {
            try file.read(into: buffer)
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { break }
            var chunkEnergy = 0.0
            if let channels = buffer.floatChannelData {
                let channelCount = max(1, Int(buffer.format.channelCount))
                for i in 0..<frames {
                    var sample = 0.0
                    for ch in 0..<channelCount { sample += Double(channels[ch][i]) }
                    sample /= Double(channelCount)
                    let absolute = abs(sample)
                    if absolute > peak { peak = absolute }
                    chunkEnergy += sample * sample
                    sumSquares += sample * sample
                    sampleCount += 1
                }
            }
            let chunkRMS = sqrt(chunkEnergy / Double(max(1, frames)))
            let absoluteFrame = metrics.analyzedFrames + Int64(frames)
            // 20ms 能量窗的简化版：以 4096 帧为窗，超过滚动阈值视为 onset。
            if chunkRMS > 0.08, absoluteFrame - lastOnsetFrame > Int64(sampleRate * 0.28) {
                onsetFrames.append(absoluteFrame)
                lastOnsetFrame = absoluteFrame
            }
            metrics.analyzedFrames = absoluteFrame
            chunkIndex += 1
            if chunkIndex % 100 == 0 {
                metrics.peakDB = decibels(peak)
                metrics.rmsDB = decibels(sqrt(sumSquares / Double(max(1, sampleCount))))
                metrics.beatCount = onsetFrames.count
                save(metrics, key: key)
            }
        }

        metrics.completed = true
        metrics.updatedAt = Date()
        metrics.peakDB = decibels(peak)
        metrics.rmsDB = decibels(sqrt(sumSquares / Double(max(1, sampleCount))))
        metrics.beatCount = onsetFrames.count
        if onsetFrames.count > 2 {
            var intervals: [Double] = []
            for index in 1..<onsetFrames.count {
                let delta = Double(onsetFrames[index] - onsetFrames[index - 1]) / sampleRate
                if delta > 0.2 && delta < 2.5 { intervals.append(delta) }
            }
            if !intervals.isEmpty {
                intervals.sort()
                let median = intervals[intervals.count / 2]
                metrics.estimatedBPM = min(220, max(40, 60 / median))
            }
        }
        save(metrics, key: key)
        return metrics
    }

    /// 扫描时只读缓存，不主动解码；用于给列表打标签。
    static func cachedOrPlaceholder(for song: Song) -> LocalAudioMetrics? {
        cachedMetrics(for: song)
    }

    private static func decibels(_ value: Double) -> Double {
        value <= 0.000_000_1 ? -120 : 20 * log10(value)
    }

    private static func key(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return cacheKey(path: path, size: values?.fileSize ?? 0,
                        modified: values?.contentModificationDate ?? .distantPast)
    }

    private static func cacheKey(path: String, size: Int, modified: Date) -> String {
        "\(path)|\(size)|\(Int(modified.timeIntervalSince1970))"
    }

    private static func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: cacheURL),
              let file = try? JSONDecoder().decode(CacheFile.self, from: data) else { return }
        cache = file.metrics
    }

    private static func save(_ metrics: LocalAudioMetrics, key: String) {
        lock.lock()
        loadIfNeeded()
        cache[key] = metrics
        let snapshot = cache
        lock.unlock()
        let payload = CacheFile(metrics: snapshot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(payload) {
            try? data.write(to: cacheURL, options: [.atomic])
        }
    }

    enum AnalysisError: LocalizedError {
        case noLocalFile
        case unreadable

        var errorDescription: String? {
            switch self {
            case .noLocalFile: return "这不是本地文件"
            case .unreadable: return "音频格式无法读取"
            }
        }
    }
}
