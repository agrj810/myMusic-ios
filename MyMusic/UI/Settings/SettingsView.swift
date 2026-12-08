import SwiftUI
import UIKit

// MARK: - 设置首页

struct SettingsEntry: Identifiable {
    let section: SettingsSection
    let icon: String
    let title: String
    let subtitle: String
    var id: SettingsSection { section }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    private var rows: [SettingsEntry] {
        [
            SettingsEntry(section: .appearance, icon: "paintpalette", title: "外观", subtitle: "\(model.settings.colorSource.rawValue) · 柔和 · \(model.settings.appearance.rawValue)"),
            SettingsEntry(section: .player, icon: "play.circle", title: "播放页", subtitle: "封面 \(model.settings.coverPetals) 瓣 · 背景动态"),
            SettingsEntry(section: .playback, icon: "arrow.left.arrow.right", title: "播放与换源", subtitle: "单音源 · 未接入自动换源"),
            SettingsEntry(section: .sources, icon: "music.note.list", title: "音乐源", subtitle: "1 个平台 · 先网易云音乐"),
            SettingsEntry(section: .storage, icon: "internaldrive", title: "存储", subtitle: "封面缓存与本地文件"),
            SettingsEntry(section: .about, icon: "info.circle", title: "关于与更新", subtitle: "myMusic iOS · 1.0.0"),
        ]
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                VStack(alignment: .leading, spacing: 4) {
                    Text("设置").font(.system(size: 40, weight: .bold))
                    Text("设置即改即存，不需要保存按钮")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                VStack(spacing: 8) {
                    ForEach(rows) { row in
                        Button {
                            model.push(.settingsSection(row.section))
                        } label: {
                            SettingsRow(icon: row.icon, title: row.title, subtitle: row.subtitle)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
        }
        .background(theme.palette.surface)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct SettingsRow: View {
    let icon: String
    let title: String
    let subtitle: String
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                Circle().fill(theme.palette.primaryContainer)
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.palette.onPrimaryContainer)
            }
            .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.palette.onSurface)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.6))
        }
        .padding(14)
        .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// MARK: - 设置详情

struct SettingsDetailView: View {
    let section: SettingsSection
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CircleIconButton(icon: "arrow.left", size: 44) { model.pop() }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                Text(section.rawValue)
                    .font(.system(size: 40, weight: .bold))
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)

                content
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 30)
            }
        }
        .background(theme.palette.surface)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var subtitle: String {
        switch section {
        case .appearance: return "配色、深浅色与动效"
        case .player: return "播放页的外观与行为"
        case .playback: return "音源选择、换源与播放顺序"
        case .sources: return "查看每个平台的移植状态"
        case .storage: return "缓存、搜索记录与本地文件"
        case .about: return "版本信息与上游项目"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .appearance: appearance
        case .player: playerSettings
        case .playback: playbackSettings
        case .sources: sourcesSettings
        case .storage: storageSettings
        case .about: about
        }
    }

    // MARK: 外观

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "配色来源") {
                ForEach(ColorSource.allCases) { source in
                    OptionRow(title: source.rawValue,
                              subtitle: source == .cover ? "从当前歌曲封面取色（Android 版默认）" : "固定使用品牌松绿 #006B5F",
                              selected: model.settings.colorSource == source) {
                        model.updateSettings { $0.colorSource = source }
                        if source == .brand { model.seedColor = Brand.seed }
                    }
                }
            }
            SettingsCard(title: "深色模式") {
                ForEach(AppearanceMode.allCases) { mode in
                    OptionRow(title: mode.rawValue, subtitle: "", selected: model.settings.appearance == mode) {
                        model.updateSettings { $0.appearance = mode }
                    }
                }
            }
            SettingsCard(title: "动效") {
                ToggleRow(title: "减少动画", subtitle: "关闭背景光流动与过渡动画（部分动画仍在实现中）",
                          isOn: Binding(
                            get: { model.settings.reduceMotion },
                            set: { value in model.updateSettings { $0.reduceMotion = value } }
                          ))
            }
        }
    }

    // MARK: 播放页

    private var playerSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "封面形状") {
                ForEach([9, 12], id: \.self) { petals in
                    OptionRow(title: "\(petals) 瓣饼干形",
                              subtitle: petals == 9 ? "默认，接近 Android 版 Cookie9Sided" : "Cookie12Sided",
                              selected: model.settings.coverPetals == petals) {
                        model.updateSettings { $0.coverPetals = petals }
                    }
                }
            }
            SettingsCard(title: "行为") {
                InfoRow(title: "控件自动隐藏", value: "4 秒")
                InfoRow(title: "后台播放", value: "已开启")
                InfoRow(title: "歌词预览", value: "两行，点按进入全屏歌词")
            }
            Text("逐字歌词、歌词动画、分享卡片与 SuperLyric / 词幕互通在 iOS 版尚未移植。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 播放与换源

    private var playbackSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "当前音源") {
                InfoRow(title: "播放音源", value: "网易云音乐")
                InfoRow(title: "音质", value: "接口返回的最高档（通常 320k）")
                InfoRow(title: "自动换源", value: "未接入")
            }
            SettingsCard(title: "播放顺序") {
                ForEach(AudioPlayer.RepeatMode.allCases) { mode in
                    OptionRow(title: mode.label, subtitle: "", selected: model.player.repeatMode == mode) {
                        model.player.repeatMode = mode
                    }
                }
            }
            Text("Android 版的自动换源、智能过渡、K 歌、均衡器依赖 ExoPlayer / Media3 的能力，iOS 侧需要单独用 AVAudioEngine 实现，暂未包含在本次移植里。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 音乐源

    private var sourcesSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "协议状态") {
                ForEach(SourceCatalog.all) { source in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(source.available ? theme.palette.primaryContainer : theme.palette.surfaceContainerHigh)
                            Image(systemName: source.available ? "checkmark" : "clock")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(source.available ? theme.palette.onPrimaryContainer : theme.palette.onSurfaceVariant)
                        }
                        .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name).font(.system(size: 15, weight: .medium))
                            Text(source.available ? "已接入：榜单 / 歌单 / 搜索 / 歌词 / 播放" : "尚未接入")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        Spacer()
                        Text(source.available ? "可用" : "未接入")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(source.available ? theme.palette.primary : theme.palette.onSurfaceVariant)
                    }
                    .padding(.vertical, 4)
                }
            }
            Text("iOS 版的音源实现集中在 `Core/Net/NetEaseAPI.swift`；新增平台时需要新写一个 Provider，并在 `SourceCatalog` 中登记。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 存储

    private var storageSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "缓存") {
                ActionRow(title: "清除封面缓存", subtitle: "内存与磁盘图片缓存") {
                    ImageStore.shared.clear()
                    model.showToast("封面缓存已清除")
                }
                ActionRow(title: "清除搜索记录", subtitle: "只存在本机，不上传") {
                    model.clearSearchHistory()
                    model.showToast("搜索记录已清除")
                }
            }
            SettingsCard(title: "本地文件") {
                InfoRow(title: "音乐目录", value: "Documents/Music")
                InfoRow(title: "下载目录", value: "Documents/Downloads")
                InfoRow(title: "本地歌曲", value: "\(LocalLibrary.scan().count) 首")
            }
            Text("App 的 Documents 已通过 Info.plist 的 UIFileSharingEnabled 暴露给「文件」App，可以直接拖入音频与 .lrc。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 关于

    private var about: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 10) {
                Image("AppMark")
                    .resizable()
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("myMusic").font(.system(size: 20, weight: .bold))
                Text("iOS 16+ 移植版 · SwiftUI")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity)

            SettingsCard(title: "版本") {
                InfoRow(title: "版本号", value: "1.0.0 (1)")
                InfoRow(title: "对应上游", value: "mytv-android/myMusic")
                InfoRow(title: "参考项目", value: "Wow-CaiCai/Coda（iOS 16+ SwiftUI 客户端）")
            }

            SettingsCard(title: "链接") {
                LinkRow(title: "上游项目 myMusic", url: "https://github.com/mytv-android/myMusic")
                LinkRow(title: "参考项目 Coda", url: "https://github.com/Wow-CaiCai/Coda")
                LinkRow(title: "SodaM", url: "https://github.com/sodahub-org/sodam")
            }

            Text("本移植版按上游 AGPL-3.0 发布；界面布局与文案沿用 myMusic，播放与数据层为 iOS 原生化实现。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)
                .padding(.horizontal, 4)
        }
    }
}

// MARK: - 设置控件

struct SettingsCard<Content: View>: View {
    let title: String
    private let content: () -> Content
    @Environment(\.appTheme) private var theme

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .padding(.bottom, 8)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 2) {
                content()
            }
            .padding(10)
            .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

struct OptionRow: View {
    let title: String
    let subtitle: String
    let selected: Bool
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(theme.palette.onSurface)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(selected ? theme.palette.primary : theme.palette.outlineVariant)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .multilineTextAlignment(.leading)
            }
        }
        .tint(theme.palette.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack {
            Text(title).font(.system(size: 14)).foregroundStyle(theme.palette.onSurface)
            Spacer()
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }
}

struct ActionRow: View {
    let title: String
    let subtitle: String
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(theme.palette.onSurface)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(theme.palette.onSurfaceVariant)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.6))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct LinkRow: View {
    let title: String
    let url: String
    @Environment(\.appTheme) private var theme

    var body: some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Text(title).font(.system(size: 14)).foregroundStyle(theme.palette.onSurface)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.palette.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
    }
}
