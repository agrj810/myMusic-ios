import SwiftUI
import UIKit
import CoreImage

/// 音源登录 / 账号设置。网易云走扫码；其余支持 Cookie 的平台允许粘贴；
/// Subsonic 在这里配置服务器、用户名与密码。
struct SourceLoginView: View {
    let sourceID: String
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var session: QRLoginSession?
    @State private var state: QRLoginState = .waiting
    @State private var message = ""
    @State private var manualCookie = ""
    @State private var pollTask: Task<Void, Never>?

    @State private var subsonicServer = ""
    @State private var subsonicUser = ""
    @State private var subsonicPassword = ""

    private var provider: MusicSourceProvider? { SourceRegistry.shared.provider(sourceID) }
    private var info: ProviderInfo? { provider?.info }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if sourceID == "subsonic" {
                        subsonicForm
                    } else if info?.qrLogin == true {
                        qrSection
                    } else {
                        manualSection
                    }
                    if !model.cookie(for: sourceID).isEmpty {
                        loggedInSection
                    }
                    Text("账号信息只保存在本机；Cookie 不参与音乐库同步。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .padding(.horizontal, 4)
                }
                .padding(20)
            }
            .background(theme.palette.surface)
            .navigationTitle("\(SourceCatalog.name(sourceID))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task { loadConfig(); start() }
        .onDisappear {
            pollTask?.cancel()
            if let session { provider?.cancelLogin(sessionID: session.sessionID) }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(theme.palette.primaryContainer)
                Image(systemName: "music.note")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(theme.palette.onPrimaryContainer)
            }
            .frame(width: 62, height: 62)
            VStack(alignment: .leading, spacing: 3) {
                Text(info?.name ?? SourceCatalog.name(sourceID))
                    .font(.system(size: 20, weight: .semibold))
                Text(model.isLoggedIn(sourceID) ? "已登录" : "未登录")
                    .font(.system(size: 12))
                    .foregroundStyle(model.isLoggedIn(sourceID) ? theme.palette.primary : theme.palette.onSurfaceVariant)
            }
        }
    }

    // MARK: - 扫码

    private var qrSection: some View {
        VStack(spacing: 14) {
            if let session {
                QRCodeView(text: session.qrURL)
                    .frame(width: 228, height: 228)
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                Text(state == .waiting ? "打开网易云音乐 App，扫一扫登录"
                     : (state == .scanned ? "已扫码，请在手机上确认" : message))
                    .font(.system(size: 13))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                if state == .expired || state == .failed {
                    Button("刷新二维码") {
                        pollTask?.cancel()
                        start()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.palette.primary)
                }
            } else {
                ProgressView().padding(.top, 30)
                Text(message.isEmpty ? "正在生成二维码…" : message)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    // MARK: - Cookie / 账号

    private var manualSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("粘贴 App / 网页 Cookie")
                .font(.system(size: 14, weight: .semibold))
            TextEditor(text: $manualCookie)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 120)
                .padding(8)
                .scrollContentBackground(.hidden)
                .background(theme.palette.surfaceContainerLow,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button {
                let value = manualCookie.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { model.showToast("Cookie 不能为空"); return }
                model.saveCookie(value, for: sourceID)
                model.showToast("已保存 \(SourceCatalog.name(sourceID)) 登录信息")
                dismiss()
            } label: {
                Text("保存登录信息")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .foregroundStyle(theme.palette.onPrimary)
                    .background(theme.palette.primary, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Subsonic

    private var subsonicForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("服务器地址", text: $subsonicServer, placeholder: "https://music.example.com")
            field("用户名", text: $subsonicUser, placeholder: "username")
            SecureField("密码", text: $subsonicPassword)
                .textFieldStyle(.roundedBorder)
            Button {
                let server = subsonicServer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !server.isEmpty, !subsonicUser.isEmpty else {
                    model.showToast("服务器与用户名不能为空"); return
                }
                UserDefaults.standard.set(server, forKey: "myMusic.subsonic.server")
                UserDefaults.standard.set(subsonicUser, forKey: "myMusic.subsonic.username")
                UserDefaults.standard.set(subsonicPassword, forKey: "myMusic.subsonic.password")
                model.showToast("Subsonic 配置已保存")
                dismiss()
            } label: {
                Text("保存并连接")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .foregroundStyle(theme.palette.onPrimary)
                    .background(theme.palette.primary, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.palette.onSurfaceVariant)
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
        }
    }

    private var loggedInSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("当前账号")
                .font(.system(size: 14, weight: .semibold))
            if let account = model.accounts[SourceCatalog.canonical(sourceID)] {
                HStack(spacing: 10) {
                    RemoteImage(url: account.avatar)
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.nickname).font(.system(size: 15, weight: .medium))
                        Text(account.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    Spacer()
                }
            }
            Button("退出登录") {
                model.logout(sourceID)
                dismiss()
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.red)
        }
        .padding(14)
        .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 动作

    private func loadConfig() {
        guard sourceID == "subsonic" else { return }
        subsonicServer = UserDefaults.standard.string(forKey: "myMusic.subsonic.server") ?? ""
        subsonicUser = UserDefaults.standard.string(forKey: "myMusic.subsonic.username") ?? ""
        subsonicPassword = UserDefaults.standard.string(forKey: "myMusic.subsonic.password") ?? ""
        manualCookie = model.cookie(for: sourceID)
    }

    private func start() {
        guard sourceID != "subsonic", info?.qrLogin == true, let provider else {
            manualCookie = model.cookie(for: sourceID)
            message = info?.qrLogin == true ? "" : "该音源暂不支持扫码，请粘贴 Cookie。"
            return
        }
        session = nil
        state = .waiting
        message = ""
        pollTask = Task { @MainActor in
            do {
                let value = try await provider.createLogin(type: "qr")
                session = value
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard !Task.isCancelled else { return }
                    let result = try await provider.checkLogin(sessionID: value.sessionID)
                    state = result.state
                    message = result.message
                    if result.state == .confirmed {
                        model.saveCookie(result.cookie, for: sourceID)
                        model.showToast("\(SourceCatalog.name(sourceID)) 登录成功")
                        dismiss()
                        return
                    }
                    if result.state == .expired || result.state == .failed { return }
                }
            } catch {
                message = error.localizedDescription
                state = .failed
            }
        }
    }
}

/// 用 CoreImage 在本地生成二维码，不把登录 key 发给第三方二维码服务。
struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = QRCode.image(for: text) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
        } else {
            Image(systemName: "qrcode")
                .resizable()
                .scaledToFit()
                .padding(40)
                .foregroundStyle(.black.opacity(0.5))
        }
    }
}

enum QRCode {
    static func image(for text: String) -> UIImage? {
        guard let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter(name: "CIQRCodeGenerator")
        filter?.setValue(data, forKey: "inputMessage")
        filter?.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter?.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
