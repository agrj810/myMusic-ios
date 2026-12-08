import SwiftUI

/// WebDAV 同步面板。字段即改即存，和上游的 Gist / Gitee / WebDAV 是同一份
/// `mymusic.library` v3 文件格式，先用 WebDAV 把“换设备不丢歌单”跑通。
struct SyncSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @StateObject private var sync = LibrarySyncStore.shared
    @State private var showPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "WebDAV 账号") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: $sync.enabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("启用音乐库同步").font(.system(size: 15, weight: .semibold))
                            Text("同步自建歌单与喜欢，不包含下载音频文件")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                    }
                    .tint(theme.palette.primary)

                    Divider().overlay(theme.palette.outlineVariant.opacity(0.4))

                    field(title: "WebDAV 目录", prompt: "https://dav.example.com/music", text: $sync.server)
                    field(title: "用户名", prompt: "可选", text: $sync.username)
                    HStack(spacing: 8) {
                        Group {
                            if showPassword {
                                TextField("密码", text: $sync.password)
                            } else {
                                SecureField("密码", text: $sync.password)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 14))
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(theme.palette.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button { showPassword.toggle() } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                syncButton("合并", icon: "arrow.triangle.2.circlepath") {
                    Task { await sync.merge(library: model.library) }
                }
                syncButton("上传", icon: "icloud.and.arrow.up") {
                    Task { await sync.upload(library: model.library) }
                }
                syncButton("覆盖本机", icon: "icloud.and.arrow.down") {
                    Task { await sync.download(library: model.library) }
                }
            }

            if case let .working(text) = sync.status {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(text).font(.system(size: 12)).foregroundStyle(theme.palette.onSurfaceVariant)
                }
            } else if case let .success(text) = sync.status {
                Label(text, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.primary)
            } else if case let .failure(text) = sync.status {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }

            Text("同步文件为 `mymusic-library.json`，与上游 v3 的 `schema` / `playlists` / `favorites` 字段对齐。WebDAV 目录需要已存在且可写；密码只保存在本机偏好设置，不会上传到除该服务器外的位置。")
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(title: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.palette.onSurfaceVariant)
            TextField(prompt, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(theme.palette.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func syncButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(theme.palette.primaryContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(theme.palette.onPrimaryContainer)
        }
        .buttonStyle(.plain)
        .disabled(!sync.configured)
        .opacity(sync.configured ? 1 : 0.5)
    }
}
