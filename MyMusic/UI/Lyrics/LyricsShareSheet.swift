import SwiftUI
import UIKit

enum LyricsCardTemplate: String, CaseIterable, Identifiable {
    case cover = "封面"
    case gradient = "渐变"
    case minimal = "留白"
    case poster = "海报"

    var id: String { rawValue }
}

enum LyricsCardRatio: String, CaseIterable, Identifiable {
    case portrait = "9:16"
    case square = "1:1"

    var id: String { rawValue }
    var size: CGSize { self == .portrait ? CGSize(width: 360, height: 640) : CGSize(width: 360, height: 360) }
}

struct LyricsShareSheet: View {
    let song: Song?
    let doc: LyricDoc
    let currentIndex: Int

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var selected: Set<Int> = []
    @State private var template: LyricsCardTemplate = .cover
    @State private var ratio: LyricsCardRatio = .portrait
    @State private var coverImage: UIImage?
    @State private var shareImage: UIImage?
    @State private var showActivity = false
    @State private var toast: String?

    private var selectedLines: [LyricLine] {
        doc.lines.filter { selected.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        cardPreview(template: .cover)
                        cardPreview(template: .gradient)
                        cardPreview(template: .minimal)
                        cardPreview(template: .poster)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                }
                .background(theme.palette.surfaceContainerLow)

                HStack(spacing: 12) {
                    ForEach(LyricsCardTemplate.allCases) { item in
                        Button {
                            template = item
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(template == item ? theme.palette.onPrimary : theme.palette.onSurfaceVariant)
                                .padding(.horizontal, 14).frame(height: 32)
                                .background(Capsule().fill(template == item ? theme.palette.primary : theme.palette.surfaceContainerHigh))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Picker("比例", selection: $ratio) {
                        ForEach(LyricsCardRatio.allCases) { item in Text(item.rawValue).tag(item) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 108)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)

                HStack {
                    Text("选择歌词").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Text("\(selected.count)/8")
                        .font(.system(size: 12)).foregroundStyle(theme.palette.onSurfaceVariant)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(doc.lines) { line in
                            Button { toggle(line.id) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selected.contains(line.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected.contains(line.id) ? theme.palette.primary : theme.palette.outline)
                                    Text(line.text)
                                        .font(.system(size: 14))
                                        .foregroundStyle(theme.palette.onSurface)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    Text(timeText(line.time))
                                        .font(.system(size: 11)).monospacedDigit()
                                        .foregroundStyle(theme.palette.onSurfaceVariant)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
            .background(theme.palette.surface)
            .navigationTitle("歌词卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { copyText() } label: { Label("复制", systemImage: "doc.on.doc") }
                    Button { saveImage() } label: { Label("存相册", systemImage: "square.and.arrow.down") }
                    Button { prepareShare() } label: { Label("分享", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderedProminent)
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 50)
                        .transition(.opacity)
                }
            }
            .task {
                if selected.isEmpty {
                    let start = max(0, currentIndex - 2)
                    let end = min(doc.lines.count - 1, start + 5)
                    if doc.lines.indices.contains(start), end >= start {
                        selected = Set(doc.lines[start...end].map(\.id))
                    }
                }
                if let cover = song?.cover {
                    if let cached = ImageStore.shared.cached(cover) {
                        coverImage = cached
                    } else {
                        coverImage = await ImageStore.shared.image(for: cover)
                    }
                }
            }
            .sheet(isPresented: $showActivity) {
                if let shareImage {
                    ActivityView(items: [shareImage])
                }
            }
        }
    }

    private func cardPreview(template: LyricsCardTemplate) -> some View {
        Button { self.template = template } label: {
            LyricsCardCanvas(song: song, lines: Array(selectedLines.prefix(8)),
                             template: template, ratio: .portrait, cover: coverImage,
                             accent: theme.palette.accent)
                .frame(width: 144, height: 256)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(self.template == template ? theme.palette.primary : .clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ id: Int) {
        if selected.contains(id) {
            selected.remove(id)
        } else if selected.count < 8 {
            selected.insert(id)
        } else {
            toast = "最多选 8 行"
            hideToastLater()
        }
    }

    private func cardView() -> some View {
        LyricsCardCanvas(song: song, lines: Array(selectedLines.prefix(8)),
                         template: template, ratio: ratio, cover: coverImage,
                         accent: theme.palette.accent)
            .frame(width: ratio.size.width, height: ratio.size.height)
    }

    @MainActor
    private func render() -> UIImage? {
        let renderer = ImageRenderer(content: cardView())
        renderer.scale = 3
        return renderer.uiImage
    }

    private func copyText() {
        let title = [song?.name, song?.artist].compactMap { $0 }.joined(separator: " — ")
        let body = selectedLines.map(\.text).joined(separator: "\n")
        UIPasteboard.general.string = "\(title)\n\n\(body)\n\n—— myMusic"
        toast = "已复制歌词"
        hideToastLater()
    }

    private func saveImage() {
        guard let image = render() else { return }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        toast = "已保存到相册"
        hideToastLater()
    }

    private func prepareShare() {
        shareImage = render()
        showActivity = shareImage != nil
    }

    private func hideToastLater() {
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            await MainActor.run { withAnimation { toast = nil } }
        }
    }

    private func timeText(_ value: Double) -> String {
        let total = max(0, Int(value))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct LyricsCardCanvas: View {
    let song: Song?
    let lines: [LyricLine]
    let template: LyricsCardTemplate
    let ratio: LyricsCardRatio
    let cover: UIImage?
    let accent: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                background(size: proxy.size)
                VStack(alignment: .leading, spacing: 0) {
                    header(size: proxy.size)
                    Spacer(minLength: 20)
                    lyricBlock
                    Spacer(minLength: 18)
                    footer(size: proxy.size)
                }
                .padding(ratio == .portrait ? 26 : 20)
            }
        }
        .clipped()
    }

    @ViewBuilder
    private func background(size: CGSize) -> some View {
        switch template {
        case .cover:
            ZStack {
                Color.black
                if let cover {
                    Image(uiImage: cover)
                        .resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .blur(radius: 36)
                        .opacity(0.6)
                }
                LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
        case .gradient:
            LinearGradient(colors: [accent.opacity(0.95), Color(hex: 0x15121C), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .minimal:
            Color(hex: 0xF4F0E8)
        case .poster:
            ZStack {
                Color(hex: 0x111111)
                LinearGradient(colors: [accent.opacity(0.28), .clear], startPoint: .top, endPoint: .center)
            }
        }
    }

    @ViewBuilder
    private func header(size: CGSize) -> some View {
        if template == .poster, ratio == .portrait {
            HStack(spacing: 14) {
                coverThumb(size: 66)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song?.name ?? "未命名")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(song?.artist ?? "")
                        .font(.system(size: 11))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
            }
        } else {
            HStack(spacing: 10) {
                coverThumb(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song?.name ?? "未命名")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(textColor)
                        .lineLimit(1)
                    Text(song?.artist ?? "")
                        .font(.system(size: 10))
                        .foregroundStyle(textColor.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "music.note")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(textColor.opacity(0.55))
            }
        }
    }

    private var lyricBlock: some View {
        VStack(alignment: .leading, spacing: ratio == .portrait ? 12 : 8) {
            if lines.isEmpty {
                Text("选择几句歌词")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(textColor.opacity(0.6))
            } else {
                ForEach(lines) { line in
                    Text(line.text)
                        .font(.system(size: lines.count > 5 ? 16 : 19, weight: .semibold))
                        .foregroundStyle(textColor)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func footer(size: CGSize) -> some View {
        HStack {
            Text("myMusic")
                .font(.system(size: 10, weight: .bold))
                .tracking(2)
                .foregroundStyle(textColor.opacity(0.5))
            Spacer()
            Text(song?.album ?? "")
                .font(.system(size: 9))
                .foregroundStyle(textColor.opacity(0.45))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func coverThumb(size: CGFloat) -> some View {
        if let cover {
            Image(uiImage: cover)
                .resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
                .fill(accent.opacity(0.5))
                .frame(width: size, height: size)
                .overlay(Image(systemName: "music.note").foregroundStyle(.white))
        }
    }

    private var textColor: Color {
        template == .minimal ? Color(hex: 0x181512) : .white
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
