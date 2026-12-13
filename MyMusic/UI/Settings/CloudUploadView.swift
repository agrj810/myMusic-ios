import SwiftUI

/// 本地下载歌曲的云端副本。WebDAV 已接；网易云盘/QQ 云盘显示为未接入，避免给“全量”假象。
struct CloudUploadView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @StateObject private var cloud = CloudUploadStore.shared
    @State private var qqCloud: [QQProvider.CloudItem] = []
    @State private var loadingQQCloud = false
    @State private var qqCloudError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "WebDAV") {
                InfoRow(title: "服务器", value: cloud.configured ? cloud.serverDescription : "未配置")
                Text("只会上传你已经下载到本机的音频文件；云端路径为 `myMusic/`。封面、歌词与数据库不上传。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                if !cloud.configured {
                    Button("去配置 WebDAV") { model.push(.settingsSection(.sync)) }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                } else {
                    Button {
                        Task { await cloud.uploadAll(model.library.downloaded) }
                    } label: {
                        Label("上传全部下载（\(model.library.downloaded.count)）", systemImage: "icloud.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(theme.palette.primaryContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(theme.palette.onPrimaryContainer)
                    }
                    .buttonStyle(.plain)
                }
                if let message = cloud.lastMessage {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12)).foregroundStyle(theme.palette.primary)
                }
                if let error = cloud.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12)).foregroundStyle(.orange)
                }
            }

            SettingsCard(title: "本地下载") {
                if model.library.downloaded.isEmpty {
                    Text("还没有下载。先在歌曲菜单里点“下载到本机”。")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                } else {
                    ForEach(model.library.downloaded) { song in
                        HStack(spacing: 10) {
                            Image(systemName: "music.note")
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(song.artist).font(.system(size: 11)).foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                            }
                            Spacer()
                            if cloud.isUploading(song) {
                                ProgressView().controlSize(.small)
                            } else if cloud.isUploaded(song) {
                                Image(systemName: "checkmark.icloud.fill").foregroundStyle(theme.palette.primary)
                            } else {
                                Button("上传") {
                                    Task { await cloud.upload(song) }
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .disabled(!cloud.configured)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            SettingsCard(title: "网易云盘") {
                InfoRow(title: "账号", value: cloud.neteaseConfigured
                        ? (model.accounts["netease"]?.nickname ?? "已登录")
                        : "未登录")
                Text("把本机下载的音频上传到网易云盘。会先做 MD5 预检查，已存在的文件不会重复上传。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                if !cloud.neteaseConfigured {
                    Button("去登录网易云") { model.startLogin("netease") }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                } else {
                    ForEach(model.library.downloaded) { song in
                        HStack(spacing: 10) {
                            Image(systemName: "music.note")
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(song.artist).font(.system(size: 11))
                                    .foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                            }
                            Spacer()
                            if cloud.isUploading(song) {
                                ProgressView().controlSize(.small)
                            } else if cloud.isUploadedToNetease(song) {
                                Image(systemName: "checkmark.icloud.fill").foregroundStyle(theme.palette.primary)
                            } else {
                                Button("上传") {
                                    Task { await cloud.uploadToNetease(song) }
                                }
                                .font(.system(size: 12, weight: .semibold))
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            SettingsCard(title: "QQ 云盘（只读）") {
                InfoRow(title: "账号", value: model.isLoggedIn("qq")
                        ? (model.accounts["qq"]?.nickname ?? "已登录") : "未登录")
                Text("QQ 云盘可读取已匹配歌曲；上传在 QQ 私有协议里没有稳定的公开实现，上游也明确标记为只读，因此本 App 不伪装上传成功。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.isLoggedIn("qq") {
                    Button("去登录 QQ") { model.startLogin("qq") }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                } else {
                    Button {
                        loadQQCloud()
                    } label: {
                        HStack(spacing: 6) {
                            if loadingQQCloud { ProgressView().controlSize(.mini) }
                            Text("读取 QQ 云盘（\(qqCloud.count)）")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(theme.palette.primaryContainer,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .foregroundStyle(theme.palette.onPrimaryContainer)
                    }
                    .buttonStyle(.plain)
                    .disabled(loadingQQCloud)
                    if let qqCloudError {
                        Text(qqCloudError).font(.system(size: 11)).foregroundStyle(.orange)
                    }
                    ForEach(qqCloud) { item in
                        HStack(spacing: 9) {
                            Image(systemName: item.song == nil ? "doc" : "music.note")
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(item.song == nil ? "未匹配到可播放歌曲" : "可播放")
                                    .font(.system(size: 10)).foregroundStyle(theme.palette.onSurfaceVariant)
                            }
                            Spacer()
                            if let song = item.song {
                                Button("播放") { model.play([song]) }
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                    }
                }
            }
        }
    }

    private func loadQQCloud() {
        guard !loadingQQCloud else { return }
        loadingQQCloud = true
        qqCloudError = nil
        let cookie = model.cookie(for: "qq")
        Task { @MainActor in
            defer { loadingQQCloud = false }
            guard let provider = SourceRegistry.shared.provider("qq") as? QQProvider else { return }
            do {
                qqCloud = try await provider.cloudItems(cookie: cookie)
            } catch {
                qqCloudError = error.localizedDescription
            }
        }
    }
}
