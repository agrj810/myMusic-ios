import SwiftUI
import UIKit
import Combine

// MARK: - 全屏歌词

struct LyricsFullView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settingsStore = LyricSettingsStore.shared

    @State private var showSettings = false
    @State private var showShare = false
    /// 歌词转换（偏移/繁体）不能放在 body 的计算属性里：播放时 position
    /// 每 0.25s 变一次，body 就会把整篇歌词重新 copy + ICU 转换一遍，
    /// 歌词越多越卡，最后表现为歌词滚不动、时间轴跳。
    @State private var doc = LyricDoc()

    private var player: AudioPlayer { model.player }
    private var settings: LyricSettings { settingsStore.value }

    var body: some View {
        ZStack {
            CoverGlowBackground(cover: player.current?.cover, darken: 0.6)
            if settings.showSpectrum {
                LyricSpectrumBackdrop(player: player, accent: theme.palette.accent)
                    .ignoresSafeArea()
                    .opacity(0.35)
            }
            VStack(spacing: 0) {
                header
                if doc.isEmpty {
                    Spacer()
                    EmptyStateView(icon: "quote.bubble", title: "没有歌词",
                                   message: player.isLoading ? "正在加载歌词…" : "这首歌暂时没有拿到时间轴歌词")
                        .foregroundStyle(.white)
                    Spacer()
                } else {
                    LyricsLinesView(doc: doc, player: player, settings: settings,
                                    accent: theme.palette.accent)
                    if settings.dualLine, let next = doc.line(at: player.activeLyricIndex + 1) {
                        Text(next.text)
                            .font(.system(size: CGFloat(13 * settings.fontScale)))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 6)
                    }
                }
                LyricsBottomBar(player: player)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .statusBarHidden(true)
        .sheet(isPresented: $showSettings) {
            LyricSettingsView()
                .environment(\.appTheme, theme)
        }
        .sheet(isPresented: $showShare) {
            LyricsShareSheet(song: player.current, doc: doc, currentIndex: player.activeLyricIndex)
                .environment(\.appTheme, theme)
        }
        .onAppear { rebuildDoc() }
        .onReceive(player.$lyrics) { _ in rebuildDoc() }
        .onReceive(settingsStore.$value) { _ in rebuildDoc() }
    }

    private func rebuildDoc() {
        doc = player.lyrics.transformed(settingsStore.value)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)

            RemoteImage(url: player.current?.cover)
                .frame(width: 36, height: 36)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.name ?? "正在播放")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.current?.artist ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.accent)
                    .lineLimit(1)
            }

            Spacer(minLength: 2)

            Menu {
                ForEach(LyricAnimationStyle.allCases) { style in
                    Button {
                        settingsStore.update { $0.style = style }
                    } label: {
                        Label(style.rawValue, systemImage: settings.style == style ? "checkmark" : "sparkles")
                    }
                }
                Divider()
                Button {
                    settingsStore.update { $0.animated.toggle() }
                } label: {
                    Label(settings.animated ? "关闭歌词动效" : "开启动效", systemImage: "bolt.slash")
                }
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.palette.accent)
                    .frame(width: 38, height: 38)
                    .overlay(Circle().stroke(theme.palette.accent.opacity(0.65), lineWidth: 1.2))
            }

            Button { showSettings = true } label: {
                Image(systemName: "textformat.size")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 38)
            }
            .buttonStyle(.plain)

            Button { showShare = true } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 38)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
    }

}

/// 歌词列表。只订阅 activeLyricIndex（每换一行一次），不订阅 position，
/// 否则 0.25s 的进度回调会把整篇 100 多行歌词全部重算一遍。
private struct LyricsLinesView: View {
    let doc: LyricDoc
    let player: AudioPlayer
    let settings: LyricSettings
    let accent: Color

    @State private var activeIndex = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach(doc.lines) { line in
                        row(line)
                            .id(line.id)
                    }
                    Color.clear.frame(height: 60)
                }
                .padding(.horizontal, 24)
                .padding(.top, 30)
            }
            .onAppear {
                activeIndex = player.activeLyricIndex
                Task { @MainActor in
                    await Task.yield()
                    scroll(to: activeIndex, proxy: proxy)
                }
            }
            .onChange(of: doc.lines.count) { _ in
                Task { @MainActor in
                    await Task.yield()
                    scroll(to: player.activeLyricIndex, proxy: proxy)
                }
            }
            .onReceive(player.$activeLyricIndex.removeDuplicates()) { index in
                activeIndex = index
                // 不带动画：当前行里的 TimelineView 每 50ms 重排一次，
                // 滚动动画会被持续打断，表现就是歌词停在原地不跟。
                scroll(to: index, proxy: proxy)
            }
        }
    }

    /// 歌词行 id 是解析时的顺序号，和 activeLyricIndex 一致；
    /// 但必须显式取 doc.lines[index].id，不能直接 scrollTo(Int) 赌 id 恰好相同。
    private func scroll(to index: Int, proxy: ScrollViewProxy) {
        guard doc.lines.indices.contains(index) else { return }
        proxy.scrollTo(doc.lines[index].id, anchor: .center)
    }

    @ViewBuilder
    private func row(_ line: LyricLine) -> some View {
        let active = line.id == activeIndex
        if active, settings.animated {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !player.isPlaying)) { context in
                LyricLineRow(line: line, active: true, position: smoothPosition(at: context.date),
                             settings: settings, accent: accent) {
                    player.seek(to: line.time - Double(settings.offsetMS) / 1000)
                }
            }
        } else if active {
            ActiveLyricLineRow(line: line, player: player, settings: settings, accent: accent) {
                player.seek(to: line.time - Double(settings.offsetMS) / 1000)
            }
        } else {
            LyricLineRow(line: line, active: false, position: line.time,
                         settings: settings, accent: accent) {
                player.seek(to: line.time - Double(settings.offsetMS) / 1000)
            }
        }
    }

    private func smoothPosition(at date: Date) -> Double {
        guard player.isPlaying else { return player.position }
        let delta = min(0.32, max(0, date.timeIntervalSince(player.positionUpdatedAt)))
        return min(player.duration > 0 ? player.duration : .greatestFiniteMagnitude, player.position + delta)
    }
}

/// 非逐字动效时，只有“当前行”需要跟着 0.25s 的进度刷新。
private struct ActiveLyricLineRow: View {
    let line: LyricLine
    @ObservedObject var player: AudioPlayer
    let settings: LyricSettings
    let accent: Color
    let onTap: () -> Void

    var body: some View {
        LyricLineRow(line: line, active: true, position: player.position,
                     settings: settings, accent: accent, onTap: onTap)
    }
}

/// 播放进度只在这个子视图里读取。放在 LyricsFullView.body 里的话，
/// 0.25s 一次的 position 变化会把整页歌词（几十上百行）跟着重算。
private struct LyricsBottomBar: View {
    @ObservedObject var player: AudioPlayer
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(timeText(player.position))
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                Slider(value: Binding(
                    get: { min(player.position, max(player.duration, 1)) },
                    set: { player.seek(to: $0) }
                ), in: 0...max(player.duration, 1))
                .tint(theme.palette.accent)
                Text(timeText(player.duration))
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
            }
            HStack(spacing: 44) {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 21, weight: .medium))
                        .frame(width: 44, height: 44)
                }
                Button { player.togglePlay() } label: {
                    ZStack {
                        Circle().fill(.white)
                        if player.isLoading {
                            ProgressView().tint(Color(hex: 0x0B1512))
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x0B1512))
                        }
                    }
                    .frame(width: 58, height: 58)
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 21, weight: .medium))
                        .frame(width: 44, height: 44)
                }
            }
            .foregroundStyle(.white)
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    private func timeText(_ value: Double) -> String {
        let total = max(0, Int(value))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// MARK: - 单行

private struct LyricLineRow: View {
    let line: LyricLine
    let active: Bool
    let position: Double
    let settings: LyricSettings
    let accent: Color
    let onTap: () -> Void

    private var lineProgress: Double {
        guard active else { return 0 }
        let end = line.end > line.time ? line.end : line.time + 1
        return min(1, max(0, (position - line.time) / max(0.001, end - line.time)))
    }

    private var fontSize: CGFloat {
        (active ? 25 : 18) * CGFloat(settings.fontScale)
    }

    private var baseColor: Color {
        active ? .white : .white.opacity(0.42)
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                KaraokeText(line: line, position: position, active: active,
                            fontSize: fontSize, accent: accent,
                            style: settings.style, animated: settings.animated,
                            fontDesign: settings.fontDesign.design)
                subline
            }
            .padding(.vertical, active && settings.style == .amll ? 8 : 2)
            .padding(.horizontal, active && settings.style == .amll ? 12 : 0)
            .frame(maxWidth: .infinity, alignment: settings.alignment.frame)
            .multilineTextAlignment(settings.alignment == .center ? .center : (settings.alignment == .trailing ? .trailing : .leading))
            .shadow(color: .black.opacity(active ? 0.45 : 0.2), radius: CGFloat(settings.shadowRadius))
            .background(lineBackground)
            .overlay(alignment: .leading) { sideEffect }
            .overlay { glitchOverlay }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.2), value: active)
    }

    @ViewBuilder
    private var subline: some View {
        if settings.subline != .none {
            VStack(alignment: .leading, spacing: 2) {
                if settings.subline == .translation || settings.subline == .both,
                   let value = line.translation, !value.isEmpty {
                    Text(value)
                        .font(.system(size: CGFloat(13 * settings.fontScale)))
                        .foregroundStyle(.white.opacity(active ? 0.72 : 0.3))
                }
                if settings.subline == .romanization || settings.subline == .both,
                   let value = line.romaji, !value.isEmpty {
                    Text(value)
                        .font(.system(size: CGFloat(12 * settings.fontScale), design: .rounded))
                        .foregroundStyle(.white.opacity(active ? 0.58 : 0.24))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var lineBackground: some View {
        if active, settings.animated {
            switch settings.style {
            case .amll:
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.white.opacity(0.09))
            case .aurora:
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AngularGradient(colors: [accent.opacity(0.35), .purple.opacity(0.25), .cyan.opacity(0.3), accent.opacity(0.35)],
                                          center: .center))
                    .blur(radius: 16)
                    .opacity(0.55)
            case .cinerama:
                LinearGradient(colors: [.clear, accent.opacity(0.16), .clear],
                               startPoint: .leading, endPoint: .trailing)
            default:
                Color.clear
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var sideEffect: some View {
        if active, settings.animated {
            switch settings.style {
            case .hz52:
                ZStack {
                    Circle().stroke(accent.opacity(0.35), lineWidth: 1)
                        .frame(width: 120 + CGFloat(lineProgress) * 120, height: 120 + CGFloat(lineProgress) * 120)
                    Circle().stroke(accent.opacity(0.18), lineWidth: 1)
                        .frame(width: 180 + CGFloat(lineProgress) * 140, height: 180 + CGFloat(lineProgress) * 140)
                }
                .offset(x: 34)
                .allowsHitTesting(false)
            case .vinyl:
                Circle()
                    .stroke(
                        AngularGradient(colors: [.white.opacity(0.25), accent.opacity(0.7), .white.opacity(0.2)],
                                        center: .center),
                        lineWidth: 2
                    )
                    .frame(width: 64, height: 64)
                    .rotationEffect(.degrees(position * 22))
                    .offset(x: 18)
                    .allowsHitTesting(false)
            case .stardrift:
                StarField(progress: lineProgress, accent: accent)
                    .frame(height: 64)
                    .allowsHitTesting(false)
            default:
                Color.clear
            }
        }
    }

    @ViewBuilder
    private var glitchOverlay: some View {
        if active, settings.animated, settings.style == .miside {
            ZStack {
                Text(line.text)
                    .font(.system(size: fontSize, weight: .semibold, design: settings.fontDesign.design))
                    .foregroundStyle(.red.opacity(0.42))
                    .offset(x: -2.5, y: 0.5)
                Text(line.text)
                    .font(.system(size: fontSize, weight: .semibold, design: settings.fontDesign.design))
                    .foregroundStyle(.cyan.opacity(0.42))
                    .offset(x: 2.5, y: -0.5)
            }
            .allowsHitTesting(false)
            .blendMode(.screen)
        }
    }
}

// MARK: - 逐字文本

private struct KaraokeText: View {
    let line: LyricLine
    let position: Double
    let active: Bool
    let fontSize: CGFloat
    let accent: Color
    let style: LyricAnimationStyle
    let animated: Bool
    let fontDesign: Font.Design

    private var progress: (line: Double, word: Int, wordProgress: Double) {
        if position >= line.time {
            let end = line.end > line.time ? line.end : line.time + 1
            let lineProgress = min(1, max(0, (position - line.time) / max(0.001, end - line.time)))
            guard !line.words.isEmpty else { return (lineProgress, 0, lineProgress) }
            var activeWord = 0
            var wordProgress: Double = 0
            for (i, word) in line.words.enumerated() {
                if position >= word.end {
                    activeWord = i + 1
                } else if position >= word.time {
                    activeWord = i
                    wordProgress = min(1, max(0, (position - word.time) / word.duration))
                    break
                } else {
                    activeWord = max(0, i - 1)
                    break
                }
            }
            if activeWord >= line.words.count {
                activeWord = line.words.count - 1
                wordProgress = 1
            }
            return (lineProgress, activeWord, wordProgress)
        }
        return (0, 0, 0)
    }

    var body: some View {
        if active, animated, line.hasWords {
            wordsView
        } else {
            plainView
        }
    }

    private var wordsView: some View {
        let state = progress
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(line.words.enumerated()), id: \.element.id) { index, word in
                WordText(
                    word: word,
                    completed: index < state.word,
                    fill: index == state.word ? state.wordProgress : 0,
                    fontSize: fontSize,
                    accent: accent,
                    fontDesign: fontDesign
                )
                .offset(y: style == .jump && index == state.word
                        ? CGFloat(sin((position * 5) + Double(index)) * 4) : 0)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var plainView: some View {
        Text(line.text)
            .font(.system(size: fontSize, weight: active ? .semibold : .regular, design: fontDesign))
            .foregroundStyle(active ? AnyShapeStyle(activeGradient) : AnyShapeStyle(.white.opacity(0.42)))
            .tracking(style == .cinerama && active ? 2.4 : 0)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .shadow(color: shadowColor, radius: shadowRadius, y: 1)
    }

    private var activeGradient: LinearGradient {
        switch style {
        case .classic, .rush, .amll, .cinerama, .jump:
            return LinearGradient(colors: [.white, accent, .white], startPoint: .leading, endPoint: .trailing)
        case .aurora:
            return LinearGradient(colors: [.cyan, .white, .pink, .yellow], startPoint: .leading, endPoint: .trailing)
        case .hz52:
            return LinearGradient(colors: [.white, Color(hex: 0x8FD6FF)], startPoint: .top, endPoint: .bottom)
        case .shimmer, .vinyl:
            return LinearGradient(colors: [Color(hex: 0xFFE7B8), .white, Color(hex: 0xFFC36B)],
                                  startPoint: .leading, endPoint: .trailing)
        case .miside:
            return LinearGradient(colors: [.white, Color(hex: 0xC9FFFB), .white], startPoint: .leading, endPoint: .trailing)
        case .stardrift:
            return LinearGradient(colors: [.white, Color(hex: 0xB6C8FF), .white], startPoint: .leading, endPoint: .trailing)
        }
    }

    private var shadowColor: Color {
        guard active, animated else { return .clear }
        switch style {
        case .classic: return accent.opacity(0.45)
        case .rush: return accent.opacity(0.35)
        case .aurora: return .pink.opacity(0.4)
        case .hz52: return Color(hex: 0x8FD6FF).opacity(0.4)
        case .vinyl: return Color(hex: 0xFFC36B).opacity(0.35)
        case .stardrift: return Color(hex: 0xB6C8FF).opacity(0.45)
        default: return .clear
        }
    }

    private var shadowRadius: CGFloat {
        active && animated ? (style == .classic ? 14 : 9) : 0
    }
}

private struct WordText: View {
    let word: LyricWord
    let completed: Bool
    let fill: Double
    let fontSize: CGFloat
    let accent: Color
    let fontDesign: Font.Design
    @State private var width: CGFloat = 0

    var body: some View {
        Text(word.text)
            .font(.system(size: fontSize, weight: .semibold, design: fontDesign))
            .foregroundStyle(.white.opacity(completed ? 1 : 0.28))
            .overlay(alignment: .leading) {
                Text(word.text)
                    .font(.system(size: fontSize, weight: .semibold, design: fontDesign))
                    .foregroundStyle(LinearGradient(colors: [.white, accent, .white],
                                                    startPoint: .leading, endPoint: .trailing))
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: max(0, width * CGFloat(completed ? 1 : fill)))
                    }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { width = proxy.size.width }
                        .onChange(of: proxy.size.width) { width = $0 }
                }
            }
    }
}

// MARK: - 星潮 / 波形装饰

private struct StarField: View {
    let progress: Double
    let accent: Color

    var body: some View {
        Canvas { context, size in
            for i in 0..<22 {
                let seed = Double(i) * 12.9898
                let x = (sin(seed) * 43758.5453).truncatingRemainder(dividingBy: 1)
                let y = (cos(seed * 1.7) * 24634.6345).truncatingRemainder(dividingBy: 1)
                let px = abs(x) * size.width
                let py = abs(y) * size.height * 0.7 + 4
                let radius = 1.2 + abs(sin(seed + progress * 8)) * 2.8
                let rect = CGRect(x: px, y: py, width: radius, height: radius)
                context.fill(Path(ellipseIn: rect),
                             with: .color(.white.opacity(0.18 + abs(cos(seed)) * 0.35)))
                if i % 5 == 0 {
                    context.fill(Path(ellipseIn: rect.insetBy(dx: -2, dy: -2)),
                                 with: .color(accent.opacity(0.25)))
                }
            }
        }
    }
}

// MARK: - 歌词设置

struct LyricSettingsView: View {
    private let embedded: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @ObservedObject private var store = LyricSettingsStore.shared

    init(embedded: Bool = false) { self.embedded = embedded }

    private var value: LyricSettings { store.value }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                NavigationStack {
                    content
                        .navigationTitle("歌词")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { dismiss() }
                            }
                        }
                }
            }
        }
    }

    private var content: some View {
        ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsCard(title: "动画样式") {
                        ForEach(LyricAnimationStyle.allCases) { style in
                            OptionRow(title: style.rawValue, subtitle: style.subtitle,
                                      selected: value.style == style) {
                                store.update { $0.style = style }
                            }
                        }
                    }
                    SettingsCard(title: "歌词文本") {
                        ToggleRow(title: "歌词动效", subtitle: "关闭后只保留逐行高亮",
                                  isOn: Binding(get: { value.animated },
                                                set: { v in store.update { $0.animated = v } }))
                        ToggleRow(title: "简体转繁体", subtitle: "使用系统 ICU 逐字转换，个别字可能不准",
                                  isOn: Binding(get: { value.traditional },
                                                set: { v in store.update { $0.traditional = v } }))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("副歌词")
                                .font(.system(size: 15, weight: .medium))
                            Picker("副歌词", selection: Binding(get: { value.subline },
                                                              set: { v in store.update { $0.subline = v } })) {
                                ForEach(LyricSubline.allCases) { item in
                                    Text(item.rawValue).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(.vertical, 8)
                    }
                    SettingsCard(title: "字号与偏移") {
                        HStack {
                            Text("字号").font(.system(size: 14))
                            Slider(value: Binding(get: { value.fontScale },
                                                  set: { v in store.update { $0.fontScale = v } }),
                                   in: 0.8...1.5, step: 0.05)
                            Text("\(Int(value.fontScale * 100))%")
                                .font(.system(size: 12)).monospacedDigit()
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        HStack {
                            Text("时间偏移").font(.system(size: 14))
                            Spacer()
                            Button("-0.5s") { store.update { $0.offsetMS -= 500 } }
                            Text("\(value.offsetMS) ms")
                                .font(.system(size: 12)).monospacedDigit()
                                .frame(width: 70)
                            Button("+0.5s") { store.update { $0.offsetMS += 500 } }
                        }
                        Button("恢复默认") {
                            store.update {
                                $0.fontScale = 1
                                $0.offsetMS = 0
                                $0.traditional = false
                                $0.subline = .translation
                            }
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.palette.primary)
                    }
                    SettingsCard(title: "舞台与排版") {
                        ToggleRow(title: "背景频谱", subtitle: "歌词舞台底部随播放节拍跳动的频谱",
                                  isOn: Binding(get: { value.showSpectrum },
                                                set: { v in store.update { $0.showSpectrum = v } }))
                        ToggleRow(title: "歌词节拍脉冲", subtitle: "按播放进度给当前行叠加呼吸光",
                                  isOn: Binding(get: { value.showBeatPulse },
                                                set: { v in store.update { $0.showBeatPulse = v } }))
                        ToggleRow(title: "双行歌词", subtitle: "在当前行下方显示下一句",
                                  isOn: Binding(get: { value.dualLine },
                                                set: { v in store.update { $0.dualLine = v } }))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("对齐").font(.system(size: 15, weight: .medium))
                            Picker("对齐", selection: Binding(get: { value.alignment },
                                                              set: { v in store.update { $0.alignment = v } })) {
                                ForEach(LyricAlignment.allCases) { item in
                                    Text(item.rawValue).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(.vertical, 6)
                        HStack {
                            Text("阴影").font(.system(size: 14))
                            Slider(value: Binding(get: { value.shadowRadius },
                                                  set: { v in store.update { $0.shadowRadius = v } }),
                                   in: 0...24, step: 1)
                            Text("\(Int(value.shadowRadius))")
                                .font(.system(size: 12)).monospacedDigit()
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                    }
                    SettingsCard(title: "预览") {
                        Text(value.style.subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                }
                .padding(20)
            }
            .background(theme.palette.surface)
        }
    }

// MARK: - 频谱背景

private struct LyricSpectrumBackdrop: View {
    @ObservedObject var player: AudioPlayer
    let accent: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !player.isPlaying)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<48, id: \.self) { index in
                        let phase = time * (index % 5 == 0 ? 1.6 : 0.7) + Double(index) * 0.42
                        let beat = 0.5 + 0.5 * sin(phase)
                        let value = 0.18 + beat * (index % 7 == 0 ? 0.72 : 0.38)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(LinearGradient(colors: [accent.opacity(0.55), accent.opacity(0.12)],
                                                 startPoint: .bottom, endPoint: .top))
                            .frame(height: proxy.size.height * CGFloat(value))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}
