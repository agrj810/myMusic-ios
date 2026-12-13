import SwiftUI
import ShazamKit
import AVFoundation

/// 听歌识曲：用 ShazamKit 对现场音频做指纹识别，再把识别到的歌名/歌手带回聚合搜索。
@MainActor
final class SongRecognitionController: NSObject, ObservableObject, SHSessionDelegate {
    @Published var match: SHMatchedMediaItem?
    @Published var isListening = false
    @Published var status = "点下方按钮开始识别"
    @Published var error: String?

    private let session = SHSession()
    private var generator = SHSignatureGenerator()
    private var engine: AVAudioEngine?

    override init() {
        super.init()
        session.delegate = self
    }

    func start() {
        guard !isListening else { return }
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.error = "麦克风权限被拒绝，请到系统设置里开启"
                    return
                }
                self.beginCapture()
            }
        }
    }

    private func beginCapture() {
        stopCapture()
        generator = SHSignatureGenerator()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.defaultToSpeaker, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
                try? self?.generator.append(buffer, at: nil)
            }
            engine.prepare()
            try engine.start()
            self.engine = engine
            match = nil
            error = nil
            status = "正在识别…"
            isListening = true
        } catch {
            self.error = error.localizedDescription
            isListening = false
        }
    }

    func finish() {
        guard isListening else { return }
        stopCapture()
        let signature = generator.signature()
        session.match(signature)
        status = "正在匹配曲库…"
        isListening = false
    }

    func reset() {
        stopCapture()
        generator = SHSignatureGenerator()
        match = nil
        error = nil
        status = "点下方按钮开始识别"
    }

    private func stopCapture() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func session(_ session: SHSession, didFind match: SHMatch) {
        guard let item = match.mediaItems.first else { return }
        Task { @MainActor in
            self.match = item
            self.status = "识别到了"
            self.stopCapture()
        }
    }

    nonisolated func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        Task { @MainActor in
            self.status = "没有匹配到，换个环境再试"
            self.error = error?.localizedDescription
        }
    }
}

struct SongRecognitionView: View {
    let onUse: (String) -> Void
    @StateObject private var controller = SongRecognitionController()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        NavigationView {
            VStack(spacing: 22) {
                Spacer(minLength: 18)
                ZStack {
                    Circle().fill(theme.palette.primaryContainer)
                        .frame(width: 132, height: 132)
                    Image(systemName: controller.isListening ? "waveform" : "music.note")
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                }
                Text(controller.status)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.palette.onSurface)
                Text("识别来自 ShazamKit。安静环境下把手机靠近声源，听 5–10 秒。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)

                if let item = controller.match {
                    HStack(spacing: 12) {
                        AsyncImage(url: item.artworkURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "music.note")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(theme.palette.surfaceContainerHigh)
                        }
                        .frame(width: 62, height: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title ?? "未知歌曲")
                                .font(.system(size: 16, weight: .semibold))
                                .lineLimit(1)
                            Text(item.artist ?? "未知歌手")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 24)
                }

                if let error = controller.error {
                    Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                        .multilineTextAlignment(.center).padding(.horizontal, 26)
                }

                Spacer()
                VStack(spacing: 12) {
                    Button {
                        if controller.isListening {
                            controller.finish()
                        } else {
                            controller.reset()
                            controller.start()
                        }
                    } label: {
                        Text(controller.isListening ? "听够了，开始识别" : "开始识别")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(theme.palette.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(theme.palette.onPrimary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        guard let item = controller.match else { return }
                        let keyword = [item.title, item.artist].compactMap { $0 }.joined(separator: " ")
                        controller.reset()
                        onUse(keyword)
                        dismiss()
                    } label: {
                        Text("用识别结果搜索")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(theme.palette.onSurface)
                    }
                    .buttonStyle(.plain)
                    .disabled(controller.match == nil)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .background(theme.palette.surface.ignoresSafeArea())
            .navigationTitle("听歌识曲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        controller.reset()
                        dismiss()
                    }
                }
            }
            .onDisappear { controller.reset() }
        }
    }
}
