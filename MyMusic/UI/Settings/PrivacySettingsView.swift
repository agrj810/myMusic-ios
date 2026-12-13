import SwiftUI

/// 隐私、权限与第三方许可说明。
struct PrivacySettingsView: View {
    @Environment(\.appTheme) private var theme

    private let permissions: [(String, String, String)] = [
        ("麦克风", "K 歌录制", "只在你按下录制时使用，take 保存在本机 Documents。"),
        ("本地网络", "同一 Wi-Fi 互控", "只在创建/加入房间时广播服务，不连接公网。"),
        ("媒体库写入", "保存歌词卡片", "只在你点“保存到相册”时写入。"),
        ("语音识别", "语音搜索", "只在你主动使用语音输入时调用系统识别。"),
        ("相册读取", "封面取色 / 分享", "不上传图片，只在本机取色或合成。")
    ]

    private let licenses: [(String, String)] = [
        ("myMusic", "GPL-3.0，上游 mytv-android/myMusic"),
        ("CodaCore", "本地 Swift Package，按上游仓库许可使用"),
        ("Kingfisher", "MIT License"),
        ("Alamofire", "MIT License"),
        ("SwiftyJSON", "MIT License")
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsCard(title: "数据放在哪里") {
                    Text("账号 Cookie 存在 Keychain；歌单、喜欢、播放记录、下载和录音在本机 Documents。Subsonic 服务器配置在 UserDefaults。应用不上传这些数据，除非你主动使用 WebDAV、Gist、Gitee 或局域网传输。")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard(title: "权限") {
                    ForEach(Array(permissions.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.0).font(.system(size: 12, weight: .semibold))
                                Text("· \(item.1)").font(.system(size: 11))
                                    .foregroundStyle(theme.palette.onSurfaceVariant)
                                Spacer()
                            }
                            Text(item.2).font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                }

                SettingsCard(title: "第三方组件") {
                    ForEach(Array(licenses.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top) {
                            Text(item.0).font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text(item.1).font(.system(size: 10))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }

                SettingsCard(title: "诊断") {
                    Text("设置 › 工程验收 › Provider 契约检查会列出注册表与链接解析结果；它不会上传日志。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                    Link("上游项目 mytv-android/myMusic",
                         destination: URL(string: "https://github.com/mytv-android/myMusic")!)
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .padding(20)
        }
        .background(theme.palette.surface)
        .navigationTitle("隐私与许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}
