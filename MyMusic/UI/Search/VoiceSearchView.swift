import SwiftUI
import Speech
import AVFoundation

/// 语音搜索：把现场说的话转写成关键词，回到搜索页直接搜。
@MainActor
final class VoiceSearchController: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    @Published var transcript = ""
    @Published var isRecording = false
    @Published var error: String?
    @Published var authorized = false

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func requestAuthorization() async {
        let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        authorized = status == .authorized
        if !authorized { error = "语音识别权限被拒绝，请到系统设置里开启" }
    }

    func start() {
        guard authorized else {
            Task { await requestAuthorization() }
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            error = "当前设备暂时无法使用语音识别"
            return
        }
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = false
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.request = request
            transcript = ""
            error = nil
            isRecording = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        if result.isFinal { self.isRecording = false }
                    }
                    if let error, self.transcript.isEmpty {
                        self.error = error.localizedDescription
                        self.isRecording = false
                    }
                }
            }
        } catch {
            self.error = error.localizedDescription
            isRecording = false
        }
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        request?.endAudio()
        request = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func cancel() {
        task?.cancel()
        task = nil
        stop()
    }

    func reset() {
        cancel()
        transcript = ""
        error = nil
    }
}

struct VoiceSearchView: View {
    let onUse: (String) -> Void
    @StateObject private var controller = VoiceSearchController()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        NavigationView {
            VStack(spacing: 26) {
                Spacer(minLength: 20)
                ZStack {
                    Circle()
                        .fill(theme.palette.primaryContainer)
                        .frame(width: 126, height: 126)
                    Image(systemName: controller.isRecording ? "waveform" : "mic.fill")
                        .font(.system(size: 46, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                }
                Text(controller.transcript.isEmpty
                     ? (controller.isRecording ? "正在听你说…" : "点下方按钮开始说话")
                     : controller.transcript)
                    .font(.system(size: 18, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 26)
                    .foregroundStyle(theme.palette.onSurface)

                if let error = controller.error {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 26)
                }

                Spacer()
                VStack(spacing: 12) {
                    Button {
                        if controller.isRecording {
                            controller.stop()
                        } else {
                            Task {
                                if !controller.authorized { await controller.requestAuthorization() }
                                controller.start()
                            }
                        }
                    } label: {
                        Text(controller.isRecording ? "停止并转写" : "开始说话")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(theme.palette.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(theme.palette.onPrimary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        let text = controller.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        controller.stop()
                        onUse(text)
                        dismiss()
                    } label: {
                        Text("用这句话搜索")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(theme.palette.onSurface)
                    }
                    .buttonStyle(.plain)
                    .disabled(controller.transcript.isEmpty)
                    .opacity(controller.transcript.isEmpty ? 0.45 : 1)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .background(theme.palette.surface.ignoresSafeArea())
            .navigationTitle("语音搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        controller.cancel()
                        dismiss()
                    }
                }
            }
            .task {
                await controller.requestAuthorization()
            }
            .onDisappear { controller.cancel() }
        }
    }
}
