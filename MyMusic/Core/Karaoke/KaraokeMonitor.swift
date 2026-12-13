import Foundation
import AVFoundation
import Combine

/// K 歌实时耳返：麦克风直接进混响再走扬声器/耳机，边唱边听自己的声音。
/// 上游用 AudioRecord + 自建混音器；iOS 用 AVAudioEngine 的 inputNode，效果等价。
/// 外放会啸叫，所以只在检测到耳机时允许开启。
@MainActor
final class KaraokeMonitor: ObservableObject {
    static let shared = KaraokeMonitor()

    @Published private(set) var running = false
    @Published private(set) var lastError: String?
    @Published var gain: Double = 0.55 {
        didSet { if running { engine.mainMixerNode.outputVolume = Float(min(1, max(0, gain))) } }
    }
    @Published var reverbMix: Double = 25 {
        didSet { reverb.wetDryMix = Float(min(100, max(0, reverbMix))) }
    }

    private let engine = AVAudioEngine()
    private let reverb = AVAudioUnitReverb()
    private var configured = false

    private init() {}

    var headphonesConnected: Bool {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs
        return ports.contains {
            ["Headphones", "HeadsetMic", "BluetoothA2DP", "BluetoothHFP", "BluetoothLE",
             "USB Audio", "AirPods"].contains($0.portType.rawValue)
        }
    }

    func start() {
        guard !running else { return }
        guard headphonesConnected else {
            lastError = "实时耳返需要戴耳机，外放会啸叫"
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
            try session.setActive(true)
            if !configured {
                let input = engine.inputNode
                let format = input.inputFormat(forBus: 0)
                guard format.sampleRate > 0 else {
                    lastError = "麦克风当前不可用"
                    restoreSession()
                    return
                }
                engine.attach(reverb)
                engine.connect(input, to: reverb, format: format)
                engine.connect(reverb, to: engine.mainMixerNode, format: format)
                configured = true
            }
            reverb.loadFactoryPreset(.mediumHall)
            reverb.wetDryMix = Float(min(100, max(0, reverbMix)))
            engine.mainMixerNode.outputVolume = Float(min(1, max(0, gain)))
            try engine.start()
            running = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            running = false
            restoreSession()
        }
    }

    func stop() {
        guard running else { return }
        engine.stop()
        if configured {
            engine.disconnectNodeInput(reverb)
            engine.disconnectNodeOutput(reverb)
            configured = false
        }
        running = false
        restoreSession()
    }

    func toggle() {
        if running { stop() } else { start() }
    }

    /// 回到纯播放类别，伴奏（AVPlayer）继续出声。
    private func restoreSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }
}
