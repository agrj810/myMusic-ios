import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// K 歌「提取伴奏」面板：选一个本地音频，走中置人声估计得到伴奏轨。
/// 结果存进 `Documents/karaoke/instrumental/`，可以试听、分享、删除。
struct InstrumentalSheet: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var building = false
    @StateObject private var progressModel = InstrumentalProgress()
    @State private var result: KaraokeInstrumentalBuilder.Result?
    @State private var message: String?
    @State private var previewing = false
    @State private var player: AVAudioPlayer?

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsCard(title: "提取伴奏") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("用左右声道的中置相位估计去掉人声，输出纯伴奏。适合人声居中的录音或立体声歌曲；这是 DSP 近似，残留混响或电子乐里居中的合成器无法完全去掉。")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                            Button {
                                showImporter = true
                            } label: {
                                Label(building ? "提取中…" : "选择本地音频", systemImage: "waveform.badge.minus")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(building)
                            if building {
                                ProgressView(value: progressModel.value)
                                    .tint(theme.palette.primary)
                                Text("已完成 \(Int(progressModel.value * 100))%")
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                            }
                        }
                    }

                    if let result {
                        SettingsCard(title: "结果") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text((result.accompaniment.lastPathComponent))
                                    .font(.system(size: 13, weight: .semibold))
                                Text(String(format: "时长 %.0f 秒 · 已保存在 App 文档目录", result.duration))
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                                HStack(spacing: 12) {
                                    Button(previewing ? "暂停" : "试听伴奏") { togglePreview() }
                                        .buttonStyle(.bordered)
                                    ShareLink(item: result.accompaniment) { Text("分享伴奏") }
                                        .font(.system(size: 13))
                                    if let vocals = result.vocals {
                                        ShareLink(item: vocals) { Text("分享人声") }
                                            .font(.system(size: 13))
                                    }
                                }
                                .font(.system(size: 13))
                            }
                        }
                    }

                    if let message {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                    }
                    Spacer(minLength: 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .navigationTitle("提取伴奏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { stopPreview(); dismiss() }
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio],
                      allowsMultipleSelection: false) { value in
            switch value {
            case .success(let urls):
                guard let url = urls.first else { return }
                start(url)
            case .failure(let error):
                message = error.localizedDescription
            }
        }
    }

    private func start(_ url: URL) {
        building = true
        message = nil
        progressModel.value = 0
        result = nil
        stopPreview()
        Task { @MainActor in
            defer { building = false }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let output = try await KaraokeInstrumentalBuilder.shared.build(from: url) { value in
                    Task { @MainActor in progressModel.value = value }
                }
                result = output
            } catch {
                message = "提取失败：\(error.localizedDescription)"
            }
        }
    }

    private func togglePreview() {
        guard let result else { return }
        if previewing {
            stopPreview()
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let audio = try AVAudioPlayer(contentsOf: result.accompaniment)
            audio.play()
            player = audio
            previewing = true
            // 播完自动复位按钮状态。
            Task { @MainActor in
                let seconds = max(0.5, audio.duration)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if !audio.isPlaying { previewing = false }
            }
        } catch {
            message = "试听失败：\(error.localizedDescription)"
        }
    }

    private func stopPreview() {
        player?.stop()
        player = nil
        previewing = false
    }
}


final class InstrumentalProgress: ObservableObject, @unchecked Sendable {
    @Published var value: Double = 0
}
