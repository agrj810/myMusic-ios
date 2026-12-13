import Foundation
import AVFoundation

/// 本地音频指纹：读取前 120 秒 PCM，计算 64 段能量包络并归一化。
/// 用于发现同一录音的重复文件；不是 Shazam 级别的鲁棒指纹，但完全离线、无需版权库。
enum LocalAudioFingerprint {
    struct Value: Codable, Hashable, Sendable {
        var envelope: [Float]
        var durationMS: Int
        var sampleRate: Double
    }

    static func compute(url: URL) throws -> Value {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frameCount = min(file.length, Int64(format.sampleRate * 120))
        guard frameCount > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                                          frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw NSError(domain: "myMusic.fingerprint", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取音频"])
        }
        try file.read(into: buffer, frameCount: AVAudioFrameCount(frameCount))
        let channels = Int(format.channelCount)
        let total = Int(buffer.frameLength)
        guard total > 0, let data = buffer.floatChannelData else {
            throw NSError(domain: "myMusic.fingerprint", code: 2, userInfo: [NSLocalizedDescriptionKey: "音频为空"])
        }

        let buckets = 64
        let bucketFrames = max(1, total / buckets)
        var envelope = [Float](repeating: 0, count: buckets)
        for bucket in 0..<buckets {
            let start = bucket * bucketFrames
            let end = min(total, start + bucketFrames)
            guard start < end else { continue }
            var sum: Double = 0
            var peak: Float = 0
            for frame in stride(from: start, to: end, by: max(1, bucketFrames / 80)) {
                var sample: Float = 0
                for channel in 0..<channels { sample += data[channel][frame] }
                sample /= Float(channels)
                sum += Double(sample * sample)
                peak = max(peak, abs(sample))
            }
            let rms = Float(sqrt(sum / Double(max(1, (end - start) / max(1, bucketFrames / 80)))))
            envelope[bucket] = rms * 0.8 + peak * 0.2
        }
        let maxValue = envelope.max() ?? 0
        if maxValue > 0 { envelope = envelope.map { $0 / maxValue } }
        return Value(envelope: envelope,
                     durationMS: Int(Double(total) / format.sampleRate * 1000),
                     sampleRate: format.sampleRate)
    }

    static func similarity(_ lhs: Value, _ rhs: Value) -> Double {
        guard lhs.envelope.count == rhs.envelope.count, !lhs.envelope.isEmpty else { return 0 }
        var dot: Double = 0, lNorm: Double = 0, rNorm: Double = 0
        for index in lhs.envelope.indices {
            let l = Double(lhs.envelope[index]), r = Double(rhs.envelope[index])
            dot += l * r; lNorm += l * l; rNorm += r * r
        }
        guard lNorm > 0, rNorm > 0 else { return 0 }
        return dot / (sqrt(lNorm) * sqrt(rNorm))
    }

    struct DuplicateGroup: Identifiable {
        var id: String { songs.first?.id ?? UUID().uuidString }
        var songs: [Song]
        var similarity: Double
    }

    static func duplicateGroups(_ songs: [Song]) -> [DuplicateGroup] {
        var values: [String: Value] = [:]
        for song in songs {
            guard let path = song.localPath else { continue }
            if let value = try? compute(url: URL(fileURLWithPath: path)) { values[song.id] = value }
        }
        var groups: [DuplicateGroup] = []
        var used = Set<String>()
        for index in songs.indices {
            let song = songs[index]
            guard !used.contains(song.id), let value = values[song.id] else { continue }
            var matched = [song]
            for other in songs[(index + 1)...] where !used.contains(other.id) {
                guard let otherValue = values[other.id] else { continue }
                let durationDelta = abs(value.durationMS - otherValue.durationMS)
                guard durationDelta <= 4000 else { continue }
                let score = similarity(value, otherValue)
                if score >= 0.94 { matched.append(other); used.insert(other.id) }
            }
            if matched.count > 1 { groups.append(DuplicateGroup(songs: matched, similarity: 1)) }
        }
        return groups
    }
}
