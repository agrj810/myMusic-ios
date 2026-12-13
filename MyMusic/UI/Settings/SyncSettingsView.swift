import SwiftUI

/// 收藏与自建歌单同步。后端可以是 WebDAV、GitHub Gist 或 Gitee，
/// 三处都读写同一份 `mymusic.library` v3 JSON，换设备不需要转换格式。
struct SyncSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @StateObject private var sync = LibrarySyncStore.shared
    @State private var showPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "同步后端") {
                ForEach(SyncBackend.allCases) { item in
                    OptionRow(title: item.rawValue,
                              subtitle: subtitle(for: item),
                              selected: sync.backend == item) {
                        sync.backend = item
                    }
                }
            }

            SettingsCard(title: "账号") {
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

                    switch sync.backend {
                    case .webdav:
                        field(title: "WebDAV 目录", prompt: "https://dav.example.com/music", text: $sync.server)
                        field(title: "用户名", prompt: "可选", text: $sync.username)
                        secretField(title: "密码", prompt: "可选", text: $sync.password)
                    case .gist:
                        secretField(title: "GitHub Token", prompt: "ghp_… 需要 gist 权限", text: $sync.gistToken)
                        field(title: "Gist ID", prompt: "留空则首次上传自动创建", text: $sync.gistID)
                    case .gitee:
                        secretField(title: "Gitee Token", prompt: "私人令牌，需要 projects 权限", text: $sync.giteeToken)
                        field(title: "仓库所有者", prompt: "用户名或组织名", text: $sync.giteeOwner)
                        field(title: "仓库名", prompt: "myMusic", text: $sync.giteeRepo)
                        field(title: "文件路径", prompt: "mymusic-library.json", text: $sync.giteePath)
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

            if let notice = sync.sizeNotice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }

            Text("同步文件为 `mymusic-library.json`，`schema` / `playlists` / `favorites` / `favoriteTombstones` / `playlistTombstones` 与上游 v3 对齐。删除喜欢或歌单会写墓碑，合并时按时间戳避免旧设备把删除项合回来；超过 1 MB 会提示。Gist 与 Gitee 的 Token 只保存在本机偏好设置；WebDAV 密码同样不上传到第三方。Gitee 仓库需要先建好，路径不存在时首次上传会创建。")
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func subtitle(for backend: SyncBackend) -> String {
        switch backend {
        case .webdav: return "自建网盘或 NAS，兼容性最好"
        case .gist: return "GitHub 私有 Gist，一件文件即可"
        case .gitee: return "Gitee 仓库文件，国内访问更稳定"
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

    private func secretField(title: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.palette.onSurfaceVariant)
            HStack(spacing: 8) {
                Group {
                    if showPassword {
                        TextField(prompt, text: text)
                    } else {
                        SecureField(prompt, text: text)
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
