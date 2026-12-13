import SwiftUI
import UIKit

/// 无障碍设置页：把系统级开关、App 内减少动效与当前排版状态集中说明。
struct AccessibilitySettingsView: View {
    var embedded = false
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsCard(title: "动效") {
                    Toggle("减少界面动效", isOn: Binding(
                        get: { model.settings.reduceMotion },
                        set: { value in model.updateSettings { $0.reduceMotion = value } }
                    ))
                    Text(systemReduceMotion
                         ? "系统已开启“减弱动态效果”，App 内动画同样会降级。"
                         : "开启后会关闭页面切换、封面和歌词的隐式动画。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }

                SettingsCard(title: "文字与对比度") {
                    row("当前文字大小", value: label(for: dynamicTypeSize))
                    row("系统对比度", value: contrast == .increased ? "已增强" : "标准")
                    row("无需颜色区分", value: differentiateWithoutColor ? "已开启" : "关闭")
                    Text("界面已使用系统动态字体尺寸和 44pt 命中区域；播放器、歌单、账号页的纯图标按钮都补了 VoiceOver 标签。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        openSystemAccessibility()
                    } label: {
                        Label("打开系统无障碍设置", systemImage: "accessibility")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.palette.primary)
                    }
                    .buttonStyle(.plain)
                }

                SettingsCard(title: "VoiceOver 覆盖") {
                    ForEach(["播放器控制与进度", "歌曲行与队列", "设置列表与开关", "评论、歌单与账号操作", "K 歌录制与 take 菜单"], id: \.self) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(theme.palette.primary)
                            Text(item).font(.system(size: 12))
                            Spacer()
                        }
                    }
                    Text("逐页人工走查记录见 docs/ui-walkthrough.md；真机仍需用 VoiceOver 复核朗读顺序。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
            }
            .padding(20)
        }
        .background(theme.palette.surface)
        .navigationTitle("无障碍")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            Text(value).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.palette.primary)
        }
    }

    private func label(for size: DynamicTypeSize) -> String {
        switch size {
        case .xSmall: return "特小"
        case .small: return "小"
        case .medium: return "默认"
        case .large: return "大"
        case .xLarge: return "特大"
        case .xxLarge: return "超大"
        case .xxxLarge: return "超特大"
        default: return "辅助功能字号"
        }
    }

    private func openSystemAccessibility() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
