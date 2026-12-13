import SwiftUI

/// 音乐源管理：启停、排序、进入登录 / 脚本配置。
/// 上游把这组操作放在「设置 › 音乐源」，iOS 侧保持同一层级，不用另一套入口。
struct SourceManagementView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var ids: [String] = []

    var body: some View {
        List {
            Section {
                ForEach(ids, id: \.self) { id in
                    row(id)
                }
                .onMove { offsets, destination in
                    SourceRegistry.shared.moveSources(from: offsets, to: destination)
                    ids = SourceRegistry.shared.allIDs
                    model.reloadSourceOrder()
                }
            } footer: {
                Text("关闭的音源不会参与聚合搜索和自动换源；顺序决定换源优先级。洛雪脚本请在脚本管理里导入后再启用。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("音乐源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .onAppear { ids = SourceRegistry.shared.allIDs }
        .onChange(of: model.sourceRevision) { _ in ids = SourceRegistry.shared.allIDs }
    }

    private func row(_ id: String) -> some View {
        let registry = SourceRegistry.shared
        let info = registry.provider(id)?.info
        let available = registry.isAvailable(id)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(info?.name ?? SourceCatalog.name(id))
                    .font(.system(size: 15, weight: .medium))
                Text(subtitle(id: id, info: info))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .lineLimit(2)
                if let account = model.accounts[id], !account.nickname.isEmpty || !account.detail.isEmpty {
                    Text([account.nickname, account.detail].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 10))
                        .foregroundStyle(theme.palette.primary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if available {
                Button {
                    if id == "lx" {
                        model.push(.lxSources)
                    } else {
                        model.startLogin(id)
                    }
                } label: {
                    Text(id == "lx" ? "管理" : (needsLogin(info) ? "登录" : "配置"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                }
                .buttonStyle(.borderless)
                Toggle("", isOn: Binding(
                    get: { registry.isEnabled(id) },
                    set: { value in
                        registry.setEnabled(id, value)
                        ids = registry.allIDs
                        model.reloadSourceOrder()
                    }
                ))
                .labelsHidden()
                .disabled(id == "lx" && !LxScriptStore.shared.hasEnabledScripts)
            } else {
                Text("未移植")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
        }
        .padding(.vertical, 3)
        .contextMenu {
            if model.isLoggedIn(id) {
                Button(role: .destructive) { model.logout(id) } label: { Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right") }
            }
        }
    }

    private func needsLogin(_ info: ProviderInfo?) -> Bool {
        guard let info else { return false }
        return info.loginRequired || info.qrLogin || info.passwordLogin
    }

    private func subtitle(id: String, info: ProviderInfo?) -> String {
        if id == "lx" {
            return LxScriptStore.shared.hasEnabledScripts ? "已导入 \(LxScriptStore.shared.enabledScripts.count) 个脚本" : "尚未导入脚本"
        }
        guard let info else { return "尚未注册" }
        var parts: [String] = []
        if info.search { parts.append("搜索") }
        if info.topLists || info.hotSongs { parts.append("榜单") }
        if info.recommendedPlaylists || info.playlistCategories { parts.append("歌单") }
        if info.lyrics { parts.append("歌词") }
        if info.qrLogin { parts.append("扫码") }
        return parts.isEmpty ? (info.note.isEmpty ? "已接入" : info.note) : parts.joined(separator: " · ")
    }
}
