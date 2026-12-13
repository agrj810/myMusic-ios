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
    @ObservedObject private var playReporter = PlayReportCenter.shared

    private var availableCount: Int {
        SourceCatalog.all.filter { $0.available }.count
    }

    private var syncConfigured: Bool { !LibrarySyncStore.shared.server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var rows: [SettingsEntry] {
        [
            SettingsEntry(section: .appearance, icon: "paintpalette", title: "外观", subtitle: "\(model.settings.colorSource.rawValue) · 柔和 · \(model.settings.appearance.rawValue)"),
            SettingsEntry(section: .player, icon: "play.circle", title: "播放页", subtitle: "封面 \(model.settings.coverPetals) 瓣 · 背景动态"),
            SettingsEntry(section: .lyrics, icon: "quote.bubble", title: "歌词", subtitle: "\(LyricSettingsStore.shared.value.style.rawValue) · 逐字 · 繁简与副歌词"),
            SettingsEntry(section: .playback, icon: "arrow.left.arrow.right", title: "播放与换源", subtitle: "多音源 · 自动换源与试听标记"),
            SettingsEntry(section: .equalizer, icon: "waveform", title: "均衡器", subtitle: "五段频带 · 预设与自定义"),
            SettingsEntry(section: .sources, icon: "music.note.list", title: "音乐源", subtitle: "\(availableCount) 个可用 · \(SourceCatalog.all.count) 个已登记"),
            SettingsEntry(section: .accounts, icon: "person.2.circle", title: "平台账号", subtitle: "登录状态、资料与退出"),
            SettingsEntry(section: .karaoke, icon: "music.mic", title: "K 歌与麦克风", subtitle: "声部 · 增益 · 混响 · 输出路由"),
            SettingsEntry(section: .screens, icon: "rectangle.on.rectangle", title: "大屏与互控", subtitle: "房间码、播放互控与文件传输"),
            SettingsEntry(section: .accessibility, icon: "accessibility", title: "无障碍", subtitle: "动态字体、对比度、VoiceOver 与动效"),
            SettingsEntry(section: .stats, icon: "chart.bar.xaxis", title: "听歌统计", subtitle: "累计时长、近 7 天与最常听"),
            SettingsEntry(section: .storage, icon: "internaldrive", title: "存储", subtitle: "封面缓存与本地文件"),
            SettingsEntry(section: .sync, icon: "icloud.and.arrow.up", title: "音乐库同步", subtitle: syncConfigured ? "WebDAV / Gist / Gitee · 已配置" : "WebDAV / Gist / Gitee · 未配置"),
            SettingsEntry(section: .cloud, icon: "externaldrive.badge.icloud", title: "云端副本", subtitle: "本机下载 · WebDAV 上传"),
            SettingsEntry(section: .transfer, icon: "arrow.up.arrow.down", title: "歌单迁移", subtitle: "导入 / 导出 JSON、M3U"),
            SettingsEntry(section: .contract, icon: "checkmark.seal", title: "工程验收", subtitle: "Provider 契约检查与走查记录"),
            SettingsEntry(section: .privacy, icon: "lock.shield", title: "隐私与许可", subtitle: "权限、数据位置与第三方组件"),
            SettingsEntry(section: .logs, icon: "doc.text.magnifyingglass", title: "运行日志", subtitle: "运行事件、接口失败与崩溃线索"),
            SettingsEntry(section: .about, icon: "info.circle", title: "关于与更新", subtitle: "myMusic iOS · 1.7.0"),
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
    @ObservedObject private var playReporter = PlayReportCenter.shared
    @State private var playbackCacheSize = "计算中…"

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
        .task {
            let bytes = await PlaybackCache.shared.sizeBytes()
            playbackCacheSize = bytes > 0 ? String(format: "%.1f MB", Double(bytes) / 1_048_576) : "0 MB"
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var subtitle: String {
        switch section {
        case .appearance: return "配色、深浅色与动效"
        case .player: return "播放页的外观与行为"
        case .lyrics: return "逐字、翻译、罗马音与 11 套歌词动画"
        case .playback: return "音源选择、换源与播放顺序"
        case .equalizer: return "五段频带、预设与自定义曲线"
        case .sources: return "查看每个平台的移植状态"
        case .accounts: return "平台登录、资料、会员与退出"
        case .karaoke: return "对唱声部、麦克风增益、混响与输出路由"
        case .screens: return "Stage Manager、同网互控与二维码房间"
        case .accessibility: return "动态字体、增强对比度与 VoiceOver"
        case .stats: return "本机累计播放时长、近 7 天与最常听"
        case .storage: return "缓存、搜索记录与本地文件"
        case .sync: return "换设备不丢歌单与喜欢"
        case .cloud: return "把本机下载上传到 WebDAV"
        case .transfer: return "导入导出歌单与喜欢"
        case .contract: return "注册表、能力依赖与固定链接用例"
        case .privacy: return "权限、数据位置与第三方许可"
        case .logs: return "记录接口失败、播放异常与启动信息，可复制或导出"
        case .about: return "版本信息与上游项目"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .appearance: appearance
        case .player: playerSettings
        case .lyrics: LyricSettingsView(embedded: true)
        case .playback: playbackSettings
        case .equalizer: EqualizerSettingsView()
        case .sources: sourcesSettings
        case .accounts: AccountsView(embedded: true)
        case .karaoke: KaraokeSettingsView(embedded: true)
        case .screens: CompanionView(embedded: true)
        case .accessibility: AccessibilitySettingsView(embedded: true)
        case .stats: ListeningStatsView()
        case .storage: storageSettings
        case .sync: SyncSettingsView()
        case .cloud: CloudUploadView()
        case .transfer: TransferSettingsView()
        case .contract: ContractTestsView()
        case .privacy: PrivacySettingsView()
        case .logs: AppLogView()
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
            Text("逐字歌词、11 套歌词动画、分享卡片与歌词设置已接入；SuperLyric / 词幕互通属于 Android 生态，iOS 版按平台差异不做。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 播放与换源

    private func speedLabel(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        if text.hasSuffix("0") { text.removeLast() }
        return text + "×"
    }

    private var playbackSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "当前音源") {
                InfoRow(title: "默认音源", value: SourceCatalog.name(model.sourceID))
                InfoRow(title: "兜底音源", value: "music.op.wiki（多平台）")
                InfoRow(title: "音质", value: model.playbackQuality.label)
                InfoRow(title: "自动换源", value: model.autoSwitchSource ? "已开启" : "已关闭")
            }
            SettingsCard(title: "音质") {
                ForEach([AudioQuality.auto, .standard, .high, .lossless], id: \.id) { quality in
                    OptionRow(title: quality.label,
                              subtitle: quality == .lossless ? "按平台实际能力探测，不回退成低档" : "",
                              selected: model.playbackQuality == quality) {
                        model.playbackQuality = quality
                    }
                }
            }
            SettingsCard(title: "换源") {
                ToggleRow(title: "自动换源", subtitle: "原平台失败或只给试听时，按已启用音源顺序找同一录音",
                          isOn: Binding(get: { model.autoSwitchSource },
                                        set: { model.autoSwitchSource = $0 }))
            }
            SettingsCard(title: "播放上报") {
                ToggleRow(title: "上报播放记录",
                          subtitle: "酷我埋点、QQ 信标、酷狗 CSCC 与 Subsonic scrobble；网易云需 eapi 与登录，暂未上报",
                          isOn: Binding(get: { playReporter.enabled }, set: { playReporter.enabled = $0 }))
                if let message = playReporter.lastMessage {
                    Text(message).font(.system(size: 11)).foregroundStyle(theme.palette.primary)
                }
            }
            SettingsCard(title: "播放速度") {
                HStack {
                    Text("倍速").font(.system(size: 14))
                    Spacer()
                    Picker("播放速度", selection: Binding(
                        get: { Double(model.player.playbackRate) },
                        set: { model.player.setPlaybackRate(Float($0)) }
                    )) {
                        ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { value in
                            Text(speedLabel(value)).tag(value)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Text("变速保持音高；锁屏与耳机控制沿用当前倍速。")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
            SettingsCard(title: "响度") {
                ToggleRow(title: "平台响度均衡",
                          subtitle: "按网易云/酷狗/QQ/千千返回的增益元数据自动调整音量，不重新采样",
                          isOn: Binding(get: { model.player.volumeNormalizationEnabled },
                                        set: { model.player.volumeNormalizationEnabled = $0 }))
                InfoRow(title: "当前增益",
                        value: String(format: "%+.1f dB", model.player.normalizationGainDB))
                ToggleRow(title: "智能过渡",
                          subtitle: "歌曲结束前淡出，下一首淡入",
                          isOn: Binding(get: { model.player.crossfadeEnabled },
                                        set: { model.player.crossfadeEnabled = $0 }))
                if model.player.crossfadeEnabled {
                    HStack {
                        Text("过渡时长").font(.system(size: 14))
                        Spacer()
                        Picker("过渡时长", selection: Binding(
                            get: { Int(model.player.crossfadeDuration) },
                            set: { model.player.crossfadeDuration = Double($0) }
                        )) {
                            ForEach([2, 3, 4, 6, 8, 10, 12], id: \.self) { value in
                                Text("\(value) 秒").tag(value)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    ToggleRow(title: "按节拍对齐过渡",
                              subtitle: "本地歌分析过 BPM 时，淡出会落在整拍上（不是双轨混音）",
                              isOn: Binding(get: { model.player.automixBeatAlign },
                                            set: { model.player.automixBeatAlign = $0 }))
                    if let plan = model.player.lastAutomixPlan {
                        InfoRow(title: "最近过渡",
                                value: plan.beatAligned
                                    ? String(format: "%.1f 秒 · %.0f BPM · %d 拍", plan.fadeSeconds, plan.bpm ?? 0, plan.beats)
                                    : String(format: "%.1f 秒 · 未取到 BPM", plan.fadeSeconds))
                    }
                }
            }
            SettingsCard(title: "播放顺序") {
                ForEach(AudioPlayer.RepeatMode.allCases) { mode in
                    OptionRow(title: mode.label, subtitle: "", selected: model.player.repeatMode == mode) {
                        model.player.repeatMode = mode
                    }
                }
            }
            Text("自动换源、节拍对齐淡出淡入、曲过半自动预取下一首、后台断点续传已接入；真正的双轨 Automix（两首同时出声交叉混音）iOS 侧仍是单播放器，未伪装成已实现。K 歌支持伴奏录制、覆盖分、离线音高跟踪与混响处理，伴奏分离与升降调未做；均衡器使用 MTAudioProcessingTap 做五段 EQ，真机兼容性待验证。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 音乐源

    private var sourcesSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "音源管理") {
                NavigationLink {
                    SourceManagementView()
                        .environmentObject(model)
                        .environment(\.appTheme, theme)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 15, weight: .semibold))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启停、排序与登录").font(.system(size: 15, weight: .medium))
                            Text("当前启用 \(SourceRegistry.shared.enabledIDs.count) / \(SourceRegistry.shared.allIDs.count) 个音源")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    .foregroundStyle(theme.palette.onSurface)
                }
                .buttonStyle(.plain)
            }
            SettingsCard(title: "洛雪自定义音源") {
                NavigationLink {
                    LxSourceView()
                        .environmentObject(model)
                        .environment(\.appTheme, theme)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 15, weight: .semibold))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("添加 / 排序解析源").font(.system(size: 15, weight: .medium))
                            Text(LxScriptStore.shared.hasEnabledScripts
                                 ? "已启用 \(LxScriptStore.shared.enabledScripts.count) 个解析源，顺序即换源顺序"
                                 : "还没有可用的解析源，点进去添加自建地址")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    .foregroundStyle(theme.palette.onSurface)
                }
                .buttonStyle(.plain)
            }
            SettingsCard(title: "协议状态") {
                ForEach(SourceCatalog.all) { source in
                    Button {
                        guard source.available else {
                            model.showToast("\(source.name) · iOS 版尚未接入")
                            return
                        }
                        if source.id == "lx" {
                            model.push(.lxSources)
                        } else {
                            model.startLogin(source.id)
                        }
                    } label: {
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
                                Text(source.available ? capabilityLine(for: source.id) : "尚未移植")
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if source.available {
                                if source.id == "lx" {
                                    Text(LxScriptStore.shared.hasEnabledScripts ? "已启用" : "未配置")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.palette.primary)
                                } else if model.isLoggedIn(source.id) {
                                    Text("已登录")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.palette.primary)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.palette.onSurfaceVariant)
                                }
                            } else {
                                Text("未移植")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("18 个音源入口：网易云、MHub 及 QQ / Apple Music / Bilibili / YouTube Music 包装、酷我、酷狗、咪咕、Subsonic、5sing、云听、Jamendo、千千、JOOX、Spotify、汽水、洛雪解析源。洛雪与 Coda 相同，用解析端点换源，不内置 QuickJS；QQ / Apple / Bilibili / YouTube Music 仍是 MHub 包装，不是各自原生协议。")
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .lineSpacing(3)
                .padding(.horizontal, 4)
        }
    }

    private func capabilityLine(for id: String) -> String {
        guard let info = SourceRegistry.shared.provider(id)?.info else { return "已接入" }
        var parts: [String] = []
        if info.search { parts.append("搜索") }
        if info.download { parts.append("播放") }
        if info.lyrics { parts.append("歌词") }
        if info.searchPlaylist { parts.append("歌单") }
        if info.searchAlbum { parts.append("专辑") }
        if info.searchArtist { parts.append("歌手") }
        if info.qrLogin { parts.append("扫码登录") }
        return parts.isEmpty ? "已接入" : "已接入：" + parts.joined(separator: " / ")
    }

    // MARK: 存储

    private var storageSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "缓存") {
                ActionRow(title: "清除封面缓存", subtitle: "内存与磁盘图片缓存") {
                    ImageStore.shared.clear()
                    model.showToast("封面缓存已清除")
                }
                ActionRow(title: "清除播放缓存", subtitle: playbackCacheSize + " · 上限 512 MB") {
                    Task {
                        await PlaybackCache.shared.clear()
                        playbackCacheSize = "0 MB"
                        model.showToast("播放缓存已清除")
                    }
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
            DownloadManagerView(library: model.library)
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
                InfoRow(title: "对应上游", value: "mytv-android/myMusic 1.1")
                InfoRow(title: "参考项目", value: "Wow-CaiCai/Coda（iOS 16+ SwiftUI 客户端）")
            }

            UpdateCard()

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
        .task { UpdateChecker.shared.checkIfNeeded() }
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

/// 设置 › 运行日志。展示最近的运行事件，支持刷新、复制和系统分享导出。
struct AppLogView: View {
    @Environment(\.appTheme) private var theme
    @State private var entries: [AppLog.Entry] = []
    @State private var filter: AppLog.Level?
    @State private var copied = false
    @State private var showClearConfirm = false

    private var filtered: [AppLog.Entry] {
        guard let filter else { return entries }
        return entries.filter { $0.level == filter }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "日志状态") {
                HStack(spacing: 10) {
                    Label("\(AppLog.shared.count()) 条", systemImage: "doc.text")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        refresh()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .buttonStyle(.bordered)
                }
                Text("记录最近 2500 条运行事件，单文件超过 1 MB 自动轮转。日志不包含 Cookie、Token、密码，也不会上传。")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "操作") {
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = AppLog.shared.exportText()
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                    } label: {
                        Label(copied ? "已复制" : "复制全部", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    if let url = AppLog.shared.exportURL() {
                        ShareLink(item: url) {
                            Label("导出文件", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                }
            }

            HStack(spacing: 8) {
                levelButton(nil, title: "全部")
                ForEach(AppLog.Level.allCases, id: \.self) { level in
                    levelButton(level, title: level.rawValue)
                }
                Spacer()
            }

            if filtered.isEmpty {
                EmptyStateView(icon: "doc.text", title: "暂时没有日志",
                               message: "使用应用一段时间后再回来刷新；接口失败、播放异常会记录在这里")
            } else {
                VStack(spacing: 6) {
                    ForEach(filtered.reversed()) { entry in
                        logRow(entry)
                    }
                }
            }
        }
        .onAppear { refresh() }
        .confirmationDialog("清空运行日志？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                AppLog.shared.clear()
                refresh()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后无法恢复；已导出的文件不受影响。")
        }
    }

    private func refresh() {
        entries = AppLog.shared.recent(limit: 800)
    }

    private func levelButton(_ level: AppLog.Level?, title: String) -> some View {
        Button {
            filter = level
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(filter == level ? theme.palette.onPrimary : theme.palette.onSurfaceVariant)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    Capsule().fill(filter == level ? theme.palette.primary : theme.palette.surfaceContainerLow)
                )
        }
        .buttonStyle(.plain)
    }

    private func logRow(_ entry: AppLog.Entry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(color(for: entry.level))
                .frame(width: 7, height: 7)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(timeText(entry.date))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                    Text(entry.category)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                }
                Text(entry.message)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurface)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func color(for level: AppLog.Level) -> Color {
        switch level {
        case .info: return theme.palette.primary
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

// MARK: - 听歌统计

struct ListeningStatsView: View {
    @Environment(\.appTheme) private var theme
    @ObservedObject private var stats = ListeningStatsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "总览") {
                InfoRow(title: "累计播放", value: durationText(stats.totalSeconds))
                InfoRow(title: "今天", value: durationText(stats.todaySeconds))
                InfoRow(title: "近 7 天", value: durationText(stats.last7DaysSeconds))
                InfoRow(title: "会话数", value: "\(stats.sessions.count) 次")
            }

            SettingsCard(title: "最常听") {
                if stats.topSongs.isEmpty {
                    InfoRow(title: "状态", value: "播放几首歌后开始统计")
                } else {
                    ForEach(stats.topSongs) { item in
                        HStack(spacing: 10) {
                            RemoteImage(url: item.cover)
                                .frame(width: 38, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(item.artist).font(.system(size: 10))
                                    .foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(durationText(item.seconds)).font(.system(size: 11, weight: .semibold))
                                Text("\(item.count) 次").font(.system(size: 9))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            SettingsCard(title: "最近播放") {
                if stats.recentSessions.isEmpty {
                    InfoRow(title: "状态", value: "还没有播放记录")
                } else {
                    ForEach(stats.recentSessions) { session in
                        HStack(spacing: 10) {
                            RemoteImage(url: session.cover)
                                .frame(width: 34, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(session.artist).font(.system(size: 9))
                                    .foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(durationText(session.seconds)).font(.system(size: 10))
                                Text(session.completed ? "播完" : "未播完").font(.system(size: 9))
                                    .foregroundStyle(session.completed ? theme.palette.primary : theme.palette.onSurfaceVariant)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Button(role: .destructive) {
                stats.clear()
            } label: {
                Text("清空听歌统计")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)

            Text("统计只保存在本机，按实际播放时长累计；暂停、拖动进度不会补记，清空不影响喜欢、歌单和最近播放。")
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .padding(.horizontal, 4)
        }
    }

    private func durationText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total >= 3600 {
            return "\(total / 3600) 小时 \((total % 3600) / 60) 分"
        }
        if total >= 60 {
            return "\(total / 60) 分 \(total % 60) 秒"
        }
        return "\(total) 秒"
    }
}
