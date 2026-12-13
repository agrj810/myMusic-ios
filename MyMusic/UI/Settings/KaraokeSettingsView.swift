import SwiftUI
import AVKit
import UIKit
import UniformTypeIdentifiers

/// K 歌设置：声部、麦克风增益、录制后混响、系统输出路由与中心声道分离。
/// 分离是离线工具，不会假装实时把人声从任意在线音源里拿掉。
struct KaraokeSettingsView: View {
    var embedded = false
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var duet: KaraokeDuetPart = KaraokePreferences.duet
    @State private var micGain: Double = KaraokePreferences.micGainDB
    @State private var reverb: Double = KaraokePreferences.reverbWet
    @State private var separating = false
    @State private var separatedURL: URL?
    @State private var message: String?
    @State private var showImporter = false

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                NavigationStack {
                    content
                        .navigationTitle("K 歌设置")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { dismiss() }
                            }
                        }
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                separate(url)
            case .failure(let error):
                message = error.localizedDescription
            }
        }
    }

    private var content: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsCard(title: "对唱声部") {
                    Text("歌词行首带 [男]/[女]/[合] 标记时，舞台会只提示当前声部；没有标记就显示全曲。")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker("声部", selection: $duet) {
                        ForEach(KaraokeDuetPart.allCases) { part in
                            Text(part.rawValue).tag(part)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: duet) { value in KaraokePreferences.duet = value }
                }

                SettingsCard(title: "麦克风增益") {
                    Text(String(format: "录制结束后统一应用 %+.0f dB；不会改变原始 take 的时长。", micGain))
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                    Slider(value: $micGain, in: -12...12, step: 1)
                        .onChange(of: micGain) { value in KaraokePreferences.micGainDB = value }
                }

                SettingsCard(title: "录制后混响") {
                    Text("在 take 菜单点“加混响”时使用 \(Int(reverb))% 湿度。")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                    Slider(value: $reverb, in: 0...100, step: 5)
                        .onChange(of: reverb) { value in KaraokePreferences.reverbWet = value }
                }

                SettingsCard(title: "设备路由") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("系统音频输出").font(.system(size: 13, weight: .semibold))
                            Text(currentRoute).font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                        }
                        Spacer()
                        AudioRoutePicker()
                            .frame(width: 44, height: 44)
                    }
                    Text("输入设备由系统在录音会话里选择；需要在控制中心切换时，先开始录音再切。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }

                SettingsCard(title: "中心声道分离（离线）") {
                    Toggle("处理后默认视为伴奏", isOn: Binding(
                        get: { KaraokePreferences.centerChannelEnabled },
                        set: { KaraokePreferences.centerChannelEnabled = $0 }
                    ))
                    Text("立体声音轨用 L−R 抵消居中人声，保留左右乐器。单声道会明确失败，不做假分离。")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        actionButton("处理当前本地歌曲", icon: "waveform.path.ecg") {
                            guard let song = model.player.current,
                                  let path = song.localPath else {
                                message = "当前歌曲不是本地文件，请先选择音频"
                                showImporter = true
                                return
                            }
                            separate(URL(fileURLWithPath: path))
                        }
                        actionButton("选择文件", icon: "folder") { showImporter = true }
                    }
                    if separating {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.mini)
                            Text("正在做声道分离…").font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                    }
                    if let separatedURL {
                        ShareLink(item: separatedURL) {
                            Label("分享伴奏：\(separatedURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.palette.primary)
                        }
                    }
                    if let message {
                        Text(message).font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(20)
        }
        .background(theme.palette.surface)
        .onAppear {
            duet = KaraokePreferences.duet
            micGain = KaraokePreferences.micGainDB
            reverb = KaraokePreferences.reverbWet
        }
    }

    private var currentRoute: String {
        let route = AVAudioSession.sharedInstance().currentRoute
        let outputs = route.outputs.map(\.portName).filter { !$0.isEmpty }
        return outputs.isEmpty ? "跟随系统" : outputs.joined(separator: " / ")
    }

    private func separate(_ url: URL) {
        guard !separating else { return }
        separating = true
        message = nil
        separatedURL = nil
        let accessed = url.startAccessingSecurityScopedResource()
        Task { @MainActor in
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
                separating = false
            }
            let source: URL
            if accessed {
                guard let imported = LocalLibrary.importFile(at: url) else {
                    message = "无法读取这个音频文件"
                    return
                }
                source = imported
            } else {
                source = url
            }
            do {
                let output = try await Task.detached(priority: .userInitiated) {
                    try KaraokeEffects.centerChannelRemoved(input: source)
                }.value
                separatedURL = output
                message = "已生成伴奏：\(output.lastPathComponent)"
                UIPasteboard.general.string = output.path
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(theme.palette.primaryContainer,
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(theme.palette.onPrimaryContainer)
        }
        .buttonStyle(.plain)
    }
}

/// 系统输出路由按钮，点击后由 AVKit 弹系统选择器。
struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = UIColor.systemGreen
        view.activeTintColor = UIColor.systemGreen
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
