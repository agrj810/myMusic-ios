import SwiftUI
import UniformTypeIdentifiers
import CodaCore

/// 平台账号统一管理：登录状态、资料、会员、退出、资料导入导出。
/// 导出只包含昵称/头像/会员等公开资料，不导出 Cookie 或密码。
struct AccountsView: View {
    var embedded = false
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    @State private var message: String?
    @State private var showImporter = false
    @State private var document: PlaylistTransferDocument?
    @State private var showExporter = false
    @State private var welfareBusy = false
    @State private var welfareText = ""
    @State private var sodaWelfareBusy = false
    @State private var sodaWelfareText = ""

    private struct AccountExport: Codable {
        var schema = "mymusic.accounts"
        var version = 1
        var exportedAt = Date()
        var accounts: [String: ProviderAccount]
    }

    var body: some View {
        Group {
            if embedded { content } else { NavigationStack { content } }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importAccounts(url)
            case .failure(let error):
                message = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $showExporter, document: document,
                      contentType: .json, defaultFilename: "myMusic-accounts.json") { result in
            switch result {
            case .success(let url): message = "已导出资料：\(url.lastPathComponent)"
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    private var content: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    actionButton("刷新全部", icon: "arrow.clockwise") {
                        for descriptor in SourceCatalog.all where model.isLoggedIn(descriptor.id) {
                            model.refreshAccount(descriptor.id)
                        }
                        message = "已请求刷新已登录账号"
                    }
                    actionButton("导出资料", icon: "square.and.arrow.up") { exportAccounts() }
                    actionButton("导入资料", icon: "square.and.arrow.down") { showImporter = true }
                }

                if let message {
                    Text(message).font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(SourceCatalog.all) { descriptor in
                    accountRow(descriptor)
                    if SourceCatalog.canonical(descriptor.id) == "kugou",
                       model.isLoggedIn("kugou") {
                        kugouWelfareCard
                    }
                    if SourceCatalog.canonical(descriptor.id) == "soda" {
                        sodaWelfareCard
                    }
                }

                Text("导出不含 Cookie、Token 或密码；换设备后仍需重新登录。Subsonic 的服务器配置在“音乐源 → Subsonic”里单独管理。")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .background(theme.palette.surface)
        .navigationTitle("平台账号")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func accountRow(_ descriptor: SourceDescriptor) -> some View {
        let id = SourceCatalog.canonical(descriptor.id)
        let logged = model.isLoggedIn(id)
        let account = model.accounts[id]
        let provider = SourceRegistry.shared.provider(id)
        return SettingsCard(title: descriptor.name) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(theme.palette.primaryContainer)
                    Image(systemName: logged ? "person.crop.circle.fill" : "person.crop.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(theme.palette.onPrimaryContainer)
                }
                .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(account?.nickname.isEmpty == false ? account!.nickname
                         : (logged ? "已登录" : "未登录"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(subtitle(provider: provider, account: account, logged: logged))
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(2)
                }
                Spacer()
                if provider is UnavailableProvider {
                    Text("未移植").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                } else if logged {
                    Button("退出") { model.logout(id) }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.red)
                        .buttonStyle(.plain)
                } else {
                    Button("登录") { model.startLogin(id) }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var sodaWelfareCard: some View {
        SettingsCard(title: "汽水 VIP 天天送") {
            Text("汽水官方“天天送会员”任务：读取活动状态并领取当天 1 天免费 VIP。活动时间、领取次数都以服务端为准。")
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
            if model.isLoggedIn("soda") {
                HStack(spacing: 8) {
                    Button("查询状态") { Task { await loadSodaWelfare() } }
                        .buttonStyle(.bordered)
                    Button("领取今天") { Task { await claimSodaWelfare() } }
                        .buttonStyle(.borderedProminent)
                    if sodaWelfareBusy { ProgressView().controlSize(.mini) }
                }
            } else {
                HStack(spacing: 8) {
                    Button("登录汽水音乐") { model.startLogin("soda") }
                        .buttonStyle(.borderedProminent)
                    Text("登录后可查询活动状态并领取当天 VIP")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
            }
            if !sodaWelfareText.isEmpty {
                Text(sodaWelfareText).font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func prepareSodaAccount() {
        let cookie = model.cookie(for: "soda")
        guard !cookie.isEmpty else { return }
        try? MyMusicQishuiBridge.importAccount(cookie)
    }

    private func loadSodaWelfare() async {
        guard !sodaWelfareBusy else { return }
        sodaWelfareBusy = true
        defer { sodaWelfareBusy = false }
        prepareSodaAccount()
        do {
            let info = try await MyMusicQishuiBridge.welfareStatus()
            let status = number(info["statusCode"])
            guard status == 0 else {
                sodaWelfareText = info["statusMsg"] as? String ?? "接口返回异常（\(status)）"
                return
            }
            let active = info["activityActive"] as? Bool ?? false
            let claimed = info["todayClaimed"] as? Bool ?? false
            let vip = info["vipActive"] as? Bool ?? false
            let vipType = info["vipType"] as? String ?? ""
            let start = info["activityStart"] as? String ?? ""
            let end = info["activityEnd"] as? String ?? ""
            let applied = number(info["appliedCount"])
            let pending = number(info["pendingDays"])
            var parts = [active ? "活动进行中" : "活动未开始/已结束"]
            if !start.isEmpty || !end.isEmpty { parts.append("\(start) ~ \(end)") }
            parts.append(claimed ? "今天已领" : "今天可领")
            parts.append("累计领取 \(applied) 天")
            if pending > 0 { parts.append("日历待领 \(pending) 天") }
            let vipLabel = vip ? ("会员生效" + (vipType.isEmpty ? "" : " · \(vipType)")) : "当前非会员"
            parts.append(vipLabel)
            sodaWelfareText = parts.joined(separator: "；")
        } catch {
            sodaWelfareText = "查询失败：\(error.localizedDescription)"
        }
    }

    private func claimSodaWelfare() async {
        guard !sodaWelfareBusy else { return }
        sodaWelfareBusy = true
        defer { sodaWelfareBusy = false }
        prepareSodaAccount()
        do {
            let result = try await MyMusicQishuiBridge.claimFreeVip()
            let success = result["success"] as? Bool ?? false
            let apply = number(result["applyStatus"])
            switch apply {
            case 3: sodaWelfareText = "今天已经领过了"
            case 13: sodaWelfareText = "活动已结束"
            case 1, 2: sodaWelfareText = "领取被风控拦截，请到汽水音乐 App 内领取"
            default:
                sodaWelfareText = success ? "已领取今天 1 天免费 VIP" :
                    (result["message"] as? String ?? "领取失败")
            }
        } catch {
            sodaWelfareText = "领取失败：\(error.localizedDescription)"
        }
    }

    private var kugouWelfareCard: some View {
        SettingsCard(title: "酷狗会员福利") {
            Text("概念版“听歌领会员”：领取 1 天畅听 VIP；领取成功后再尝试升级概念版 VIP。接口按北京时间计算，不能补领过去日期。")
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("查询状态") { Task { await loadKugouWelfare() } }
                    .buttonStyle(.bordered)
                Button("领取 1 天") { Task { await claimKugouWelfare() } }
                    .buttonStyle(.borderedProminent)
                if welfareBusy { ProgressView().controlSize(.mini) }
            }
            if !welfareText.isEmpty {
                Text(welfareText).font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func loadKugouWelfare() async {
        guard !welfareBusy else { return }
        welfareBusy = true
        defer { welfareBusy = false }
        do {
            let result = try await MyMusicKugouBridge.welfareStatus()
            let vip = (result["vip"] as? [String: Any]) ?? [:]
            let data = (vip["data"] as? [String: Any]) ?? vip
            let status = (vip["status"] as? Int) ?? (vip["status"] as? NSNumber)?.intValue ?? 0
            let message = (vip["error_msg"] as? String) ?? (data["error_msg"] as? String) ?? ""
            let svip = (data["svip"] as? [String: Any]) ?? [:]
            let tvip = (data["tvip"] as? [String: Any]) ?? [:]
            let concept = ((svip["is_vip"] as? Bool) == true) ? "概念 VIP 生效" : "概念 VIP 未生效"
            let listen = ((tvip["is_vip"] as? Bool) == true) ? "畅听 VIP 生效" : "畅听 VIP 未生效"
            welfareText = message.isEmpty ? "status=\(status)；\(concept)；\(listen)" : "status=\(status)；\(message)"
        } catch {
            welfareText = "查询失败：\(error.localizedDescription)"
        }
    }

    private func claimKugouWelfare() async {
        guard !welfareBusy else { return }
        welfareBusy = true
        defer { welfareBusy = false }
        do {
            let result = try await MyMusicKugouBridge.claimWelfareVip()
            let status = (result["status"] as? Int) ?? (result["status"] as? NSNumber)?.intValue ?? 0
            let errorCode = (result["error_code"] as? Int) ?? (result["error_code"] as? NSNumber)?.intValue ?? 0
            let message = (result["error_msg"] as? String) ?? ""
            switch errorCode {
            case 131001:
                welfareText = "今天已经领过了"
                return
            case 20028:
                welfareText = "账号被风控，请到酷狗概念版客户端领取"
                return
            case 20018:
                welfareText = "酷狗登录已过期，请重新扫码"
                return
            default: break
            }
            guard status == 1 else {
                welfareText = message.isEmpty ? "领取失败（错误码 \(errorCode)）" : message
                return
            }
            welfareText = "已领取 1 天畅听 VIP"
            if let upgraded = try? await MyMusicKugouBridge.upgradeWelfareVip() {
                let upgradeStatus = (upgraded["status"] as? Int) ?? 0
                if upgradeStatus == 1 { welfareText += "；概念版 VIP 已升级" }
            }
        } catch {
            welfareText = "领取失败：\(error.localizedDescription)"
        }
    }

    private func number(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) ?? 0 }
        return 0
    }

    private func subtitle(provider: MusicSourceProvider?, account: ProviderAccount?, logged: Bool) -> String {
        guard let provider else { return "未注册" }
        if provider is UnavailableProvider { return provider.info.note }
        var parts: [String] = []
        if logged {
            if let account {
                if !account.detail.isEmpty { parts.append(account.detail) }
                if account.isVIP { parts.append("会员") }
                if !account.uid.isEmpty { parts.append("UID \(account.uid)") }
            }
            if parts.isEmpty { parts.append("Cookie 已保存") }
        } else {
            if provider.info.qrLogin { parts.append("支持扫码") }
            if provider.info.passwordLogin { parts.append("支持密码") }
            if parts.isEmpty { parts.append("暂不支持应用内登录") }
        }
        return parts.joined(separator: " · ")
    }

    private func exportAccounts() {
        let payload = AccountExport(accounts: model.accounts)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else {
            message = "账号资料编码失败"
            return
        }
        document = PlaylistTransferDocument(data: data)
        showExporter = true
    }

    private func importAccounts(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(AccountExport.self, from: data)
            for (id, account) in payload.accounts {
                model.accounts[SourceCatalog.canonical(id)] = account
            }
            message = "已导入 \(payload.accounts.count) 个账号资料（不含登录凭据）"
        } catch {
            message = "导入失败：\(error.localizedDescription)"
        }
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(theme.palette.primaryContainer,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(theme.palette.onPrimaryContainer)
        }
        .buttonStyle(.plain)
    }
}
