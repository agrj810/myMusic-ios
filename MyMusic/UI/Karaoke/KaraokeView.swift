import SwiftUI
import UIKit

/// 本地 K 歌舞台：伴奏来自当前播放器，麦克风录音由 `KaraokeController` 写入 Documents/Karaoke。
/// 上游的音准评分依赖伴奏分离和参考旋律，这一版明确只给“演唱覆盖分”，不冒充音准。
struct KaraokeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @StateObject private var karaoke = KaraokeController()
    @State private var accompaniment: Double = 1
    @State private var editingTake: KaraokeController.Take?
    @State private var showSettings = false
    @State private var duet: KaraokeDuetPart = KaraokePreferences.duet
    @StateObject private var monitor = KaraokeMonitor.shared
    @State private var showMonitorPanel = false
    @State private var showInstrumental = false

    private var player: AudioPlayer { model.player }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x120E1A), Color(hex: 0x24152B), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            if let song = player.current {
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 12)
                    songHeader(song)
                    Spacer(minLength: 10)
                    lyricsPanel
                    Spacer(minLength: 12)
                    meter
                    timerLine
                    if let error = karaoke.errorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                            Text(error).font(.system(size: 11)).lineLimit(2)
                            if karaoke.permissionDenied {
                                Button("去设置") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                }
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(theme.palette.accent)
                            }
                        }
                        .foregroundStyle(.orange)
                        .padding(.top, 6)
                    }
                    controls
                    if !karaoke.takes.isEmpty { recentTakes }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "mic.slash").font(.system(size: 34)).foregroundStyle(.white.opacity(0.6))
                    Text("先播放一首歌，再开 K 歌").foregroundStyle(.white)
                    Button("返回") { dismiss() }.foregroundStyle(theme.palette.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { accompaniment = Double(max(0.2, player.volume)) }
        .onChange(of: accompaniment) { value in
            player.volume = Float(min(1, max(0, value)))
        }
        .onDisappear {
            monitor.stop()
            if karaoke.isRecording { karaoke.stop() }
            karaoke.stopPreview()
            player.volume = 1
        }
        .sheet(isPresented: $showTakes) {
            takesSheet
                .environmentObject(model)
                .environment(\.appTheme, theme)
        }
        .sheet(item: $editingTake) { take in
            renameSheet(take)
                .presentationDetents([.height(230)])
        }
        .sheet(isPresented: $showMonitorPanel) {
            monitorPanel
                .presentationDetents([.height(300)])
        }
        .sheet(isPresented: $showInstrumental) {
            InstrumentalSheet()
                .environment(\.appTheme, theme)
        }
        .sheet(isPresented: $showSettings) {
            KaraokeSettingsView()
                .environmentObject(model)
                .environment(\.appTheme, theme)
        }
    }

    @State private var showTakes = false

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            Text("K 歌")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            Spacer()
            Button { showInstrumental = true } label: {
                Image(systemName: "waveform.badge.minus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            Button { showMonitorPanel = true } label: {
                Image(systemName: monitor.running ? "ear.badge.waveform" : "ear")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(monitor.running ? theme.palette.accent : .white.opacity(0.85))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(monitor.running ? 0.22 : 0.1), in: Circle())
            }
            .buttonStyle(.plain)
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            Button { showTakes = true } label: {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private func songHeader(_ song: Song) -> some View {
        VStack(spacing: 6) {
            AsyncImage(url: URL(string: song.cover)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.08)
            }
            .frame(width: 108, height: 108)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.15), lineWidth: 1))
            Text(song.name).font(.system(size: 20, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            Text(song.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
        }
    }

    private var lyricsPanel: some View {
        let lines = player.lyrics.lines
        let index = player.lyrics.index(at: player.position)
        return VStack(spacing: 8) {
            if lines.isEmpty {
                Text(player.isLoading ? "伴奏加载中…" : "这首歌没有歌词，跟着伴奏唱吧")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, minHeight: 112)
            } else {
                if index > 0, let previous = player.lyrics.line(at: index - 1) {
                    Text(KaraokeVoice.parse(previous.text).text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.35)).lineLimit(1)
                }
                let parsed = KaraokeVoice.parse(lines[index].text)
                if duet != .all, let part = parsed.part, part != .all, part != duet {
                    Text("轮到\(part.rawValue)")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(theme.palette.accent.opacity(0.9))
                } else {
                    Text(parsed.text)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
                if let next = player.lyrics.line(at: index + 1) {
                    Text(KaraokeVoice.parse(next.text).text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
                if !lines[index].translation.isNilOrEmpty {
                    Text(lines[index].translation ?? "").font(.system(size: 12)).foregroundStyle(theme.palette.accent.opacity(0.8))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var meter: some View {
        HStack(spacing: 5) {
            ForEach(0..<9, id: \.self) { i in
                let weight = 1 - abs(Double(i) - 4) / 5
                Capsule()
                    .fill(karaoke.isRecording ? theme.palette.accent : .white.opacity(0.18))
                    .frame(width: 5, height: 8 + 30 * (0.3 + karaoke.level * weight))
                    .animation(.easeOut(duration: 0.08), value: karaoke.level)
            }
        }
        .frame(height: 44)
    }

    private var timerLine: some View {
        HStack(spacing: 10) {
            Text(timeText(karaoke.isRecording ? karaoke.elapsed : player.position))
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
            if karaoke.isRecording {
                Text("· 正在录制").font(.system(size: 12)).foregroundStyle(.red.opacity(0.9))
            }
            Spacer()
            if KaraokeVoice.containsDuet(player.lyrics.lines) {
                Menu {
                    ForEach(KaraokeDuetPart.allCases) { part in
                        Button(part.rawValue) { duet = part; KaraokePreferences.duet = part }
                    }
                } label: {
                    Text(duet.rawValue).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            Text("伴奏音量").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
            Slider(value: $accompaniment, in: 0.2...1).tint(theme.palette.accent).frame(width: 92)
        }
        .padding(.top, 8)
    }

    private var monitorPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("实时耳返").font(.system(size: 17, weight: .bold))
                    Text(monitor.headphonesConnected ? "已连接耳机，可以边唱边听" : "需要戴耳机；外放会啸叫")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { monitor.running },
                    set: { $0 ? monitor.start() : monitor.stop() }
                ))
                .labelsHidden()
                .disabled(!monitor.headphonesConnected && !monitor.running)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("耳返音量").font(.system(size: 13))
                    Spacer()
                    Text(String(format: "%.0f%%", monitor.gain * 100)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Slider(value: $monitor.gain, in: 0...1)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("混响").font(.system(size: 13))
                    Spacer()
                    Text(String(format: "%.0f%%", monitor.reverbMix)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Slider(value: $monitor.reverbMix, in: 0...100, step: 5)
            }
            if let error = monitor.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
    }

    private var controls: some View {
        HStack(spacing: 18) {
            Button {
                player.seek(to: max(0, player.position - 5))
            } label: {
                Image(systemName: "gobackward.5").font(.system(size: 22)).foregroundStyle(.white.opacity(0.8))
            }
            .buttonStyle(.plain)

            Button {
                guard let song = player.current else { return }
                karaoke.toggle(song: song, player: player)
            } label: {
                ZStack {
                    Circle()
                        .fill(karaoke.isRecording ? Color.red : theme.palette.accent)
                        .frame(width: 74, height: 74)
                        .shadow(color: (karaoke.isRecording ? Color.red : theme.palette.accent).opacity(0.55), radius: 16)
                    Image(systemName: karaoke.isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 27, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)

            Button {
                player.seek(to: min(player.duration, player.position + 5))
            } label: {
                Image(systemName: "goforward.5").font(.system(size: 22)).foregroundStyle(.white.opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 10)
    }

    private var recentTakes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近录制").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                Spacer()
                Button("全部") { showTakes = true }
                    .font(.system(size: 11)).foregroundStyle(theme.palette.accent)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(karaoke.takes.prefix(4)) { take in
                        Button { karaoke.previewTake(take) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(take.songName).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white).lineLimit(1)
                                Text("\(take.score) 分 · \(timeText(take.duration))")
                                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 14)
    }

    private var takesSheet: some View {
        NavigationStack {
            List {
                if karaoke.takes.isEmpty {
                    Text("还没有录制。点红色麦克风开始，再点一次结束。")
                        .foregroundStyle(.secondary)
                }
                ForEach(karaoke.takes) { take in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(take.songName).font(.system(size: 15, weight: .semibold))
                                Text("\(take.artist) · \(timeText(take.duration)) · 覆盖分 \(take.score)")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                                if let pitch = take.pitchScore {
                                    Text("音准 \(pitch) · \(take.pitchDetail ?? "")")
                                        .font(.system(size: 10)).foregroundStyle(theme.palette.accent)
                                }
                            }
                            Spacer()
                            Text("\(take.score)").font(.system(size: 18, weight: .bold)).foregroundStyle(theme.palette.accent)
                        }
                        HStack(spacing: 14) {
                            Button(karaoke.previewingID == take.id ? "停止" : "试听") { karaoke.previewTake(take) }
                            ShareLink(item: take.url) { Text("分享") }
                            Button("重命名") { editingTake = take }
                            Button("降2") { karaoke.shiftPitch(take, semitones: -2) }
                                .disabled(karaoke.processingIDs.contains(take.id))
                            Button("升2") { karaoke.shiftPitch(take, semitones: 2) }
                                .disabled(karaoke.processingIDs.contains(take.id))
                            Button("低沉") { karaoke.shiftPitch(take, semitones: -4) }
                                .disabled(karaoke.processingIDs.contains(take.id))
                            Button("明亮") { karaoke.shiftPitch(take, semitones: 4) }
                                .disabled(karaoke.processingIDs.contains(take.id))
                            Button(karaoke.processingIDs.contains(take.id) ? "处理中…" : "混响") {
                                karaoke.applyReverb(take)
                            }
                            .disabled(karaoke.processingIDs.contains(take.id))
                            Spacer()
                            Button(role: .destructive) { karaoke.delete(take) } label: { Text("删除") }
                        }
                        .font(.system(size: 12))
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("我的 K 歌")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showTakes = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func renameSheet(_ take: KaraokeController.Take) -> some View {
        RenameTakeView(take: take) { name in
            karaoke.rename(take, to: name)
            editingTake = nil
        }
    }

    private func timeText(_ value: Double) -> String {
        let total = max(0, Int(value))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct RenameTakeView: View {
    let take: KaraokeController.Take
    let onSave: (String) -> Void
    @State private var name: String
    @Environment(\.dismiss) private var dismiss

    init(take: KaraokeController.Take, onSave: @escaping (String) -> Void) {
        self.take = take
        self.onSave = onSave
        _name = State(initialValue: take.songName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("重命名录音").font(.system(size: 17, weight: .semibold))
            TextField("歌曲名", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") { onSave(name) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
    }
}

private extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool { self?.isEmpty ?? true }
}
