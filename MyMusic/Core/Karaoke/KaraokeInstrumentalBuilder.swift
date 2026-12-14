import Foundation
import AVFoundation

/// 离线伴奏提取：把本地（或缓存）的立体声歌曲过一遍中置人声估计，
/// 人声轨单独写出，伴奏 = 左右声道各减一份人声。
///
/// 这是 DSP 近似（与上游 `CenterExtractor` 同一套算法），质量不如 ONNX Spleeter，
/// 但对居中录制的人声效果明显；标注里不把它说成 AI 分离。
final class KaraokeInstrumentalBuilder: @unchecked Sendable {
    struct Result: Sendable {
        let accompaniment: URL
        let vocals: URL?
        let duration: TimeInterval
    }

    enum BuildError: LocalizedError {
        case unsupported(String)
        case empty
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .unsupported(let text): return text
            case .empty: return "这首歌没有可用的音频数据"
            case .failed(let text): return text
            }
        }
    }

    static let shared = KaraokeInstrumentalBuilder()
    private init() {}

    private let lock = NSLock()
    private var _running = false
    private var running: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _running }
        set { lock.lock(); _running = newValue; lock.unlock() }
    }

    /// 生成目录：`Documents/karaoke/instrumental/`，随下载缓存一起清理。
    static func directory() -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("karaoke/instrumental", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func build(from url: URL, keepVocals: Bool = true,
               progress: (@Sendable (Double) -> Void)? = nil) async throws -> Result {
        guard !running else { throw BuildError.failed("已经有一个伴奏在提取，请稍等") }
        running = true
        defer { running = false }
        // FFT 与读写都很重，放到后台线程；调用方 await 时主线程继续跑 UI。
        return try await Task.detached(priority: .userInitiated) {
            try self.buildSync(from: url, keepVocals: keepVocals, progress: progress)
        }.value
    }

    private func buildSync(from url: URL, keepVocals: Bool,
                           progress: (@Sendable (Double) -> Void)?) throws -> Result {

        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let rate = Int(format.sampleRate.rounded())
        let channels = Int(format.channelCount)
        guard channels >= 1, rate >= 8_000, file.length > 0 else {
            throw BuildError.unsupported("采样率或声道数不支持：\(rate)Hz / \(channels) 声道")
        }
        let totalFrames = Int(file.length)
        // 整首读进内存：四分钟 44.1k 立体声约 85MB，分离过程只保留一份。
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(file.length)) else {
            throw BuildError.empty
        }
        try file.read(into: buffer)
        let frames = Int(buffer.frameLength)
        guard frames > 0, let data = buffer.floatChannelData else { throw BuildError.empty }

        let leftChannel = data[0]
        let rightChannel = data[min(1, channels - 1)]
        // 先把原音拷出来：AVAudioPCMBuffer 的内存随 buffer 释放，后面要拿它减人声。
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            left[i] = leftChannel[i]
            right[i] = rightChannel[i]
        }

        let extractor = CenterExtractor(n: CenterExtractor.frameSize(rate: rate), rate: rate)
        var vocals = [Float](repeating: 0, count: frames)
        var written = 0
        let chunk = extractor.hop
        _ = extractor.extract(frames: frames, read: { start, count, inL, inR in
            for i in 0..<count {
                let index = start + i
                if index >= 0 && index < frames {
                    inL[i] = left[index]
                    inR[i] = right[index]
                } else {
                    inL[i] = 0
                    inR[i] = 0
                }
            }
        }, write: { samples, count in
            let end = min(frames, written + count)
            var i = 0
            while written < end && i < count {
                vocals[written] = samples[i]
                written += 1
                i += 1
            }
            if let progress, frames > 0 {
                progress(min(1, Double(written) / Double(frames)))
            }
        })

        let name = url.deletingPathExtension().lastPathComponent
        let dir = Self.directory()
        let accompanimentURL = dir.appendingPathComponent("\(name)-accompaniment.caf")
        let vocalsURL = dir.appendingPathComponent("\(name)-vocals.caf")
        try? FileManager.default.removeItem(at: accompanimentURL)
        try? FileManager.default.removeItem(at: vocalsURL)

        try write(left: left, right: right, vocals: vocals, frames: frames,
                  rate: format.sampleRate, to: accompanimentURL, subtractVocals: true)
        if keepVocals {
            try write(left: vocals, right: vocals, vocals: nil, frames: frames,
                      rate: format.sampleRate, to: vocalsURL, subtractVocals: false)
        }

        let duration = Double(frames) / format.sampleRate
        AppLog.shared.info("K歌", "伴奏提取完成：\(name) \(Int(duration))s")
        return Result(accompaniment: accompanimentURL,
                      vocals: keepVocals ? vocalsURL : nil,
                      duration: duration)
    }

    private func write(left: [Float], right: [Float], vocals: [Float]?, frames: Int,
                       rate: Double, to url: URL, subtractVocals: Bool) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                         channels: 2, interleaved: false) else {
            throw BuildError.failed("音频格式初始化失败")
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let block = 4096
        var offset = 0
        while offset < frames {
            let count = min(block, frames - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                                frameCapacity: AVAudioFrameCount(count)),
                  let data = buffer.floatChannelData else {
                throw BuildError.failed("写伴奏时分配缓冲失败")
            }
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count {
                var l = left[offset + i]
                var r = right[offset + i]
                if subtractVocals, let vocals {
                    // 伴奏 = 原立体声各减一份中置人声（上游播放时的做法）。
                    l -= vocals[offset + i]
                    r -= vocals[offset + i]
                }
                data[0][i] = l
                data[1][i] = r
            }
            try file.write(from: buffer)
            offset += count
        }
    }
}
