import Foundation
import AVFoundation

enum KaraokeEffects {
    enum EffectError: LocalizedError {
        case renderFailed
        case unsupported(String)

        var errorDescription: String? {
            switch self {
            case .renderFailed: return "混响渲染失败"
            case .unsupported(let message): return message
            }
        }
    }


    /// 对录音做离线升降调；正数升调、负数降调，单位半音。
    static func pitchShift(input: URL, semitones: Float) throws -> URL {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        pitch.pitch = min(1200, max(-1200, semitones * 100))
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat
        engine.attach(player)
        engine.attach(pitch)
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        let maxFrames: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
        let outputURL = input.deletingPathExtension().appendingPathExtension("pitch.caf")
        try? FileManager.default.removeItem(at: outputURL)
        let output = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        try engine.start()
        player.scheduleFile(file, at: nil)
        player.play()
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                            frameCapacity: maxFrames) else { throw EffectError.renderFailed }
        var renderedFrames: AVAudioFramePosition = 0
        while renderedFrames < file.length * 2 {
            let status = try engine.renderOffline(maxFrames, to: buffer)
            if status == .success {
                try output.write(from: buffer)
                renderedFrames += AVAudioFramePosition(buffer.frameLength)
            } else if status == .insufficientDataFromInputNode {
                continue
            } else {
                break
            }
        }
        engine.stop()
        return outputURL
    }

    /// 对已录制的干声做离线混响，输出到同目录临时文件，由调用方替换原文件。
    static func reverb(input: URL, wetDryMix: Float = 45) throws -> URL {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let unit = AVAudioUnitReverb()
        unit.loadFactoryPreset(.mediumHall)
        unit.wetDryMix = min(100, max(0, wetDryMix))
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat
        engine.attach(player)
        engine.attach(unit)
        engine.connect(player, to: unit, format: format)
        engine.connect(unit, to: engine.mainMixerNode, format: format)
        let maxFrames: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
        let outputURL = input.deletingPathExtension().appendingPathExtension("reverb.caf")
        try? FileManager.default.removeItem(at: outputURL)
        let output = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        try engine.start()
        player.scheduleFile(file, at: nil)
        player.play()
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                            frameCapacity: maxFrames) else { throw EffectError.renderFailed }
        while engine.manualRenderingSampleTime < file.length {
            let remaining = file.length - engine.manualRenderingSampleTime
            let frames = AVAudioFrameCount(min(Int64(maxFrames), remaining))
            let status = try engine.renderOffline(frames, to: buffer)
            switch status {
            case .success:
                try output.write(from: buffer)
            case .insufficientDataFromInputNode:
                continue
            default:
                throw EffectError.renderFailed
            }
        }
        engine.stop()
        return outputURL
    }

    /// 麦克风增益后处理：把已录干声整体乘以 dB 增益，输出 CAF。
    static func gain(input: URL, decibels: Float) throws -> URL {
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat
        let outputURL = input.deletingPathExtension().appendingPathExtension("gain.caf")
        try? FileManager.default.removeItem(at: outputURL)
        let output = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        let maxFrames: AVAudioFrameCount = 4096
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxFrames) else {
            throw EffectError.renderFailed
        }
        let multiplier = Float(pow(10.0, Double(decibels) / 20.0))
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if let channels = buffer.floatChannelData {
                for channel in 0..<Int(buffer.format.channelCount) {
                    for frame in 0..<Int(buffer.frameLength) {
                        channels[channel][frame] = max(-1, min(1, channels[channel][frame] * multiplier))
                    }
                }
            }
            try output.write(from: buffer)
        }
        return outputURL
    }

    /// 中心声道/伴奏分离：立体声下用 L-R 抵消居中的人声，保留左右乐器。
    /// 单声道文件无法在不损失内容的前提下分离，直接报错，不伪造“已分离”。
    static func centerChannelRemoved(input: URL) throws -> URL {
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat
        guard format.channelCount >= 2 else {
            throw EffectError.unsupported("需要立体声音轨才能做中心声道分离")
        }
        let outputURL = input.deletingPathExtension().appendingPathExtension("instrumental.caf")
        try? FileManager.default.removeItem(at: outputURL)
        let output = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        let maxFrames: AVAudioFrameCount = 4096
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxFrames) else {
            throw EffectError.renderFailed
        }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if let channels = buffer.floatChannelData {
                for frame in 0..<Int(buffer.frameLength) {
                    let left = channels[0][frame]
                    let right = channels[1][frame]
                    let mid = (left + right) * 0.5
                    channels[0][frame] = max(-1, min(1, (left - mid) * 1.05))
                    channels[1][frame] = max(-1, min(1, (right - mid) * 1.05))
                }
            }
            try output.write(from: buffer)
        }
        return outputURL
    }

}
