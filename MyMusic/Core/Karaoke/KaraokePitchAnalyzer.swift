import Foundation
import AVFoundation

/// 离线音高跟踪：把录音降到 8 kHz，用自相关逐帧估基频，
/// 再按“有声比例 + 音高稳定度”给演唱音准分。没有参考旋律时不会伪造绝对音准。
enum KaraokePitchAnalyzer {
    struct Metrics: Sendable {
        var score: Int
        var voicedRatio: Double
        var stableRatio: Double
        var medianHz: Double
    }

    static func analyze(url: URL) throws -> Metrics {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let maxFrames = Int64(format.sampleRate * 90)
        let frames = min(file.length, maxFrames)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                                        frameCapacity: AVAudioFrameCount(frames)) else {
            throw NSError(domain: "myMusic.pitch", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取录音"])
        }
        try file.read(into: buffer, frameCount: AVAudioFrameCount(frames))
        guard let channel = buffer.floatChannelData?[0] else { return Metrics(score: 0, voicedRatio: 0, stableRatio: 0, medianHz: 0) }

        let total = Int(buffer.frameLength)
        let targetRate = 4_000.0
        let step = max(1, Int(format.sampleRate / targetRate))
        var samples = [Float]()
        samples.reserveCapacity(total / step)
        var index = 0
        while index < total {
            var sum: Float = 0
            let end = min(total, index + step)
            for i in index..<end { sum += channel[i] }
            samples.append(sum / Float(end - index))
            index = end
        }

        let rate = format.sampleRate / Double(step)
        let window = 256
        let hop = 128
        let minLag = max(2, Int(rate / 1_000))
        let maxLag = min(window / 2, Int(rate / 70))
        var pitches: [Double] = []
        var energies: [Double] = []
        var offset = 0
        while offset + window < samples.count {
            var energy: Double = 0
            for i in 0..<window { energy += Double(samples[offset + i] * samples[offset + i]) }
            energies.append(energy)
            if energy > 1e-5 {
                var bestLag = 0
                var bestValue: Double = 0
                for lag in minLag...maxLag {
                    var correlation: Double = 0
                    for i in 0..<(window - lag) {
                        correlation += Double(samples[offset + i] * samples[offset + i + lag])
                    }
                    correlation /= max(1e-9, energy)
                    if correlation > bestValue { bestValue = correlation; bestLag = lag }
                }
                if bestValue > 0.35, bestLag > 0 { pitches.append(rate / Double(bestLag)) }
            }
            offset += hop
        }
        guard !pitches.isEmpty else {
            return Metrics(score: 0, voicedRatio: 0, stableRatio: 0, medianHz: 0)
        }
        let sorted = pitches.sorted()
        let median = sorted[sorted.count / 2]
        let stable = pitches.filter { abs($0 - median) / median < 0.08 }.count
        let voicedRatio = Double(pitches.count) / Double(max(1, energies.count))
        let stableRatio = Double(stable) / Double(pitches.count)
        let score = Int(min(100, max(0, voicedRatio * 55 + stableRatio * 45)))
        return Metrics(score: score, voicedRatio: voicedRatio, stableRatio: stableRatio, medianHz: median)
    }
}
