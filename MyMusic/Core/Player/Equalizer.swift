import Foundation
import AVFoundation
import Combine
import SwiftUI

// MARK: - 设置

enum EQPreset: String, CaseIterable, Codable, Identifiable {
    case flat, pop, rock, jazz, vocal, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .flat: return "平直"
        case .pop: return "流行"
        case .rock: return "摇滚"
        case .jazz: return "爵士"
        case .vocal: return "人声"
        case .custom: return "自定义"
        }
    }

    /// 与上游 `EqPresets` 相同的五个频点：60 / 230 / 910 / 3600 / 14000 Hz。
    var gains: [Double] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0]
        case .pop: return [4, 2, 0, 2, 3]
        case .rock: return [5, 2, -1, 3, 4]
        case .jazz: return [3, 1, 0, 2, 3]
        case .vocal: return [-2, -1, 3, 2, 0]
        case .custom: return [0, 0, 0, 0, 0]
        }
    }
}

struct EqualizerSettings: Codable, Equatable {
    var enabled = false
    var preset: EQPreset = .flat
    var customGains: [Double] = [0, 0, 0, 0, 0]

    var gains: [Double] {
        if preset == .custom {
            return customGains.count == 5 ? customGains : [0, 0, 0, 0, 0]
        }
        return preset.gains
    }
}

enum EQConstants {
    /// 与上游 `EqPresets` 相同的五个频点：60 / 230 / 910 / 3600 / 14000 Hz。
    static let frequencies: [Double] = [60, 230, 910, 3600, 14000]
    static let frequencyLabels = ["60", "230", "910", "3.6k", "14k"]
}

// MARK: - 控制器

@MainActor
final class EqualizerController: ObservableObject {
    static let shared = EqualizerController()
    static let frequencies: [Double] = EQConstants.frequencies
    static let frequencyLabels = EQConstants.frequencyLabels

    @Published private(set) var settings: EqualizerSettings
    @Published private(set) var attached = false
    @Published private(set) var lastError: String?

    let dsp = EqualizerDSP()
    private let key = "myMusic.equalizer.v1"
    private var lastEnabled = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(EqualizerSettings.self, from: data) {
            settings = decoded
        } else {
            settings = EqualizerSettings()
        }
        lastEnabled = settings.enabled
        dsp.configure(gains: settings.gains, enabled: settings.enabled)
    }

    func setEnabled(_ value: Bool) {
        guard settings.enabled != value else { return }
        settings.enabled = value
        dsp.configure(gains: settings.gains, enabled: value)
        persist()
        if lastEnabled != value {
            lastEnabled = value
            NotificationCenter.default.post(name: .equalizerEnabledChanged, object: nil)
        }
    }

    func select(_ preset: EQPreset) {
        settings.preset = preset
        if preset != .custom {
            settings.customGains = preset.gains
        }
        dsp.configure(gains: settings.gains, enabled: settings.enabled)
        persist()
    }

    func setGain(band: Int, value: Double) {
        guard (0..<5).contains(band) else { return }
        if settings.preset != .custom {
            settings.customGains = settings.gains
            settings.preset = .custom
        }
        var gains = settings.customGains
        gains[band] = min(12, max(-12, value))
        settings.customGains = gains
        dsp.configure(gains: gains, enabled: settings.enabled)
        persist()
    }

    func reset() {
        settings = EqualizerSettings()
        dsp.configure(gains: settings.gains, enabled: settings.enabled)
        persist()
        if lastEnabled != settings.enabled {
            lastEnabled = settings.enabled
            NotificationCenter.default.post(name: .equalizerEnabledChanged, object: nil)
        }
    }

    /// 为当前 item 构建带五段 EQ 的 AVAudioMix。失败时返回 nil，播放照常继续。
    func makeAudioMix(for asset: AVAsset) async -> AVAudioMix? {
        do {
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = tracks.first else {
                setError("这条流没有可处理的音轨")
                return nil
            }

            var callbacks = MTAudioProcessingTapCallbacks(
                version: kMTAudioProcessingTapCallbacksVersion_0,
                clientInfo: Unmanaged.passUnretained(dsp).toOpaque(),
                init: equalizerTapInit,
                finalize: equalizerTapFinalize,
                prepare: equalizerTapPrepare,
                unprepare: equalizerTapUnprepare,
                process: equalizerTapProcess
            )
            var tap: Unmanaged<MTAudioProcessingTap>?
            let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                    kMTAudioProcessingTapCreationFlag_PostEffects,
                                                    &tap)
            guard status == noErr, let tap else {
                setError("音频处理回调创建失败（\(status)）")
                return nil
            }
            let params = AVMutableAudioMixInputParameters(track: track)
            params.audioTapProcessor = tap.takeUnretainedValue()
            let mix = AVMutableAudioMix()
            mix.inputParameters = [params]
            setError(nil)
            attached = true
            return mix
        } catch {
            setError("音轨读取失败：\(error.localizedDescription)")
            return nil
        }
    }

    private func setError(_ error: String?) {
        lastError = error
        if error != nil { attached = false }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

extension Notification.Name {
    static let equalizerEnabledChanged = Notification.Name("myMusic.equalizerEnabledChanged")
}

// MARK: - C 回调

private func equalizerTapInit(_ tap: MTAudioProcessingTap,
                              _ clientInfo: UnsafeMutableRawPointer?,
                              _ tapStorageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    tapStorageOut.pointee = clientInfo
}

private func equalizerTapFinalize(_ tap: MTAudioProcessingTap) {}

private func equalizerTapPrepare(_ tap: MTAudioProcessingTap,
                                 _ maxFrames: CMItemCount,
                                 _ format: UnsafePointer<AudioStreamBasicDescription>) {
    let raw = MTAudioProcessingTapGetStorage(tap)
    let dsp = Unmanaged<EqualizerDSP>.fromOpaque(raw).takeUnretainedValue()
    dsp.prepare(format.pointee)
}

private func equalizerTapUnprepare(_ tap: MTAudioProcessingTap) {}

private func equalizerTapProcess(_ tap: MTAudioProcessingTap,
                                 _ numberFrames: CMItemCount,
                                 _ flags: MTAudioProcessingTapFlags,
                                 _ bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
                                 _ numberFramesOut: UnsafeMutablePointer<CMItemCount>,
                                 _ flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>) {
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut,
                                                    flagsOut, nil, numberFramesOut)
    guard status == noErr else { return }
    let raw = MTAudioProcessingTapGetStorage(tap)
    let dsp = Unmanaged<EqualizerDSP>.fromOpaque(raw).takeUnretainedValue()
    dsp.process(bufferListInOut, frames: Int(numberFramesOut.pointee))
}

// MARK: - DSP

/// 五个串联双二阶峰值滤波器。实时回调里只做算术，系数和增益在设置变化时更新。
final class EqualizerDSP: @unchecked Sendable {
    private struct Coefficients {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    }

    private struct State {
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    }

    private let lock = NSLock()
    private var coefficients = Array(repeating: Coefficients(), count: 5)
    private var states: [[State]] = []
    private var sampleRate: Double = 44100
    private var channels = 2
    private var isEnabled = false
    private var isFloat = true
    private var gains: [Double] = [0, 0, 0, 0, 0]

    func configure(gains: [Double], enabled: Bool) {
        lock.lock()
        isEnabled = enabled
        self.gains = gains
        for i in 0..<5 {
            let gain = gains.indices.contains(i) ? gains[i] : 0
            coefficients[i] = Self.makePeaking(frequency: EQConstants.frequencies[i],
                                               gainDB: gain, sampleRate: sampleRate)
        }
        lock.unlock()
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        lock.lock()
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44100
        channels = max(1, min(2, Int(format.mChannelsPerFrame)))
        isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        states = Array(repeating: Array(repeating: State(), count: channels), count: 5)
        for i in 0..<5 {
            let gain = gains.indices.contains(i) ? gains[i] : 0
            coefficients[i] = Self.makePeaking(frequency: EQConstants.frequencies[i],
                                               gainDB: gain, sampleRate: sampleRate)
        }
        lock.unlock()
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard isEnabled, isFloat, frames > 0, states.count == 5 else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        for buffer in buffers {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let channelsInBuffer = max(1, Int(buffer.mNumberChannels))
            if channelsInBuffer >= 2 {
                var sample = 0
                while sample + 1 < count {
                    let left = Double(data[sample])
                    let right = Double(data[sample + 1])
                    data[sample] = Float(processSample(left, channel: 0))
                    data[sample + 1] = Float(processSample(right, channel: 1))
                    sample += 2
                }
            } else {
                for sample in 0..<count {
                    data[sample] = Float(processSample(Double(data[sample]), channel: 0))
                }
            }
        }
    }

    private func processSample(_ input: Double, channel: Int) -> Double {
        var sample = input
        let ch = min(channel, max(0, channels - 1))
        for band in 0..<5 {
            let c = coefficients[band]
            var s = states[band][ch]
            let output = c.b0 * sample + c.b1 * s.x1 + c.b2 * s.x2 - c.a1 * s.y1 - c.a2 * s.y2
            s.x2 = s.x1
            s.x1 = sample
            s.y2 = s.y1
            s.y1 = output
            states[band][ch] = s
            sample = output
        }
        return sample
    }

    private static func makePeaking(frequency: Double, gainDB: Double, sampleRate: Double) -> Coefficients {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate / 2 else { return Coefficients() }
        let gain = max(-12, min(12, gainDB))
        guard abs(gain) > 0.01 else { return Coefficients() }
        let a = pow(10, gain / 40)
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) / (2 * 0.72)
        let b0 = 1 + alpha * a
        let b1 = -2 * cos(omega)
        let b2 = 1 - alpha * a
        let a0 = 1 + alpha / a
        let a1 = -2 * cos(omega)
        let a2 = 1 - alpha / a
        return Coefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }
}

// MARK: - 设置页

struct EqualizerSettingsView: View {
    @Environment(\.appTheme) private var theme
    @ObservedObject private var controller = EqualizerController.shared

    private var settings: EqualizerSettings { controller.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "均衡器") {
                ToggleRow(title: "启用均衡器",
                          subtitle: controller.lastError ?? "作用于当前播放流，换歌后自动重新接入",
                          isOn: Binding(get: { settings.enabled },
                                        set: { controller.setEnabled($0) }))
                if controller.attached {
                    InfoRow(title: "处理状态", value: "已接入音频轨")
                }
            }

            SettingsCard(title: "预设") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(EQPreset.allCases) { preset in
                        Button {
                            controller.select(preset)
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .foregroundStyle(settings.preset == preset ? theme.palette.onPrimary : theme.palette.onSurface)
                                .background(
                                    Capsule().fill(settings.preset == preset
                                                   ? theme.palette.primary
                                                   : theme.palette.surfaceContainerHigh)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 8)
            }

            SettingsCard(title: "频段增益") {
                VStack(spacing: 12) {
                    ForEach(0..<5, id: \.self) { band in
                        VStack(spacing: 2) {
                            HStack {
                                Text("\(EQConstants.frequencyLabels[band]) Hz")
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Text(String(format: "%+.1f dB", settings.gains[band]))
                                    .font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                            }
                            Slider(value: Binding(
                                get: { settings.gains[band] },
                                set: { controller.setGain(band: band, value: $0) }
                            ), in: -12...12, step: 0.5)
                            .tint(theme.palette.primary)
                        }
                    }
                }
                .padding(.vertical, 8)
            }

            Button {
                controller.reset()
            } label: {
                Text("恢复平直")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(theme.palette.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)

            Text("iOS 版用 MTAudioProcessingTap 在 AVPlayer 解码后做五段双二阶滤波，效果等同上游 Android Equalizer 的五个预设频点；系统“耳机调节/空间音频”仍会叠加在它之后。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .padding(.horizontal, 4)
        }
    }
}
