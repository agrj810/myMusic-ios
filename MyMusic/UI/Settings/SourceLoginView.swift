import SwiftUI
import UIKit
import CoreImage
import AuthenticationServices
import CryptoKit

/// 音源登录 / 账号设置。网易云走扫码；其余支持 Cookie 的平台允许粘贴；
/// Subsonic 在这里配置服务器、用户名与密码。
struct SourceLoginView: View {
    let sourceID: String
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var session: QRLoginSession?
    @State private var state: QRLoginState = .waiting
    @State private var message = ""
    @State private var manualCookie = ""
    @State private var pollTask: Task<Void, Never>?
    @State private var pollGeneration = UUID()
    @State private var consecutiveErrors = 0
    @State private var showCookieFallback = false
    @State private var qqChannel = "qqmusic"

    @State private var subsonicServer = ""
    @State private var subsonicUser = ""
    @State private var subsonicPassword = ""
    @State private var subsonicName = ""
    @State private var editingSubsonicID: UUID?
    @ObservedObject private var subsonicServers = SubsonicServerStore.shared
    @State private var mhubUsername = ""
    @State private var mhubPassword = ""
    @State private var passwordLoggingIn = false
    @State private var spotifyClientID = ""
    @State private var spotifyBusy = false
    @StateObject private var spotifyOAuth = SpotifyOAuth()

    private var provider: MusicSourceProvider? { SourceRegistry.shared.provider(sourceID) }
    private var info: ProviderInfo? { provider?.info }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if sourceID == "subsonic" {
                        subsonicForm
                    } else if sourceID == "spotify" {
                        spotifySection
                    } else {
                        if info?.qrLogin == true {
                            qrSection
                            cookieFallback
                        } else if info?.passwordLogin == true {
                            passwordSection
                        } else {
                            manualSection
                        }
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
        .onChange(of: scenePhase) { phase in
            guard phase == .active,
                  let session, let provider,
                  state == .waiting || state == .scanned else { return }
            // 用户切到网易云/QQ 扫码再切回来时，旧轮询常已被系统挂起。
            // 复用同一个 key 重启轮询，不能重新生成二维码，否则手机扫到的那张就失效了。
            pollTask?.cancel()
            consecutiveErrors = 0
            let generation = UUID()
            pollGeneration = generation
            pollTask = Task { @MainActor in
                await poll(session, provider: provider, generation: generation)
            }
        }
        .onDisappear {
            pollGeneration = UUID()
            pollTask?.cancel()
            pollTask = nil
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
            if sourceID == "qq" {
                Picker("扫码方式", selection: $qqChannel) {
                    Text("QQ 音乐 App").tag("qqmusic")
                    Text("QQ").tag("qq")
                }
                .pickerStyle(.segmented)
                .onChange(of: qqChannel) { _ in start() }
            }
            if let session {
                Group {
                    if let image = qrImage(from: session.qrImage) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else if !session.qrURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        QRCodeView(text: session.qrURL)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 30, weight: .light))
                            Text("二维码内容为空")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(.black.opacity(0.55))
                    }
                }
                .frame(width: 228, height: 228)
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                Text(qrHint)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                if state == .expired || state == .failed {
                    Button("刷新二维码") {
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
                    .multilineTextAlignment(.center)
                if state == .failed {
                    Button("重新生成二维码") {
                        start()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.palette.primary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    /// 扫码接口被平台风控、或用户已经登录了网页版时，允许直接粘贴 Cookie。
    /// QQ/酷狗扫码失败时不再只能退出重进。
    private var cookieFallback: some View {
        DisclosureGroup(isExpanded: $showCookieFallback) {
            manualSection
                .padding(.top, 10)
        } label: {
            Text("扫码登录失败？改用 Cookie 登录")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.palette.onPrimaryContainer)
        }
        .padding(14)
        .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

    private var passwordSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("music.op.wiki 账号登录")
                .font(.system(size: 14, weight: .semibold))
            field("账号", text: $mhubUsername, placeholder: "用户名 / 邮箱")
            SecureField("密码", text: $mhubPassword)
                .textFieldStyle(.roundedBorder)
            Button {
                guard !mhubUsername.isEmpty, !mhubPassword.isEmpty, let provider else { return }
                passwordLoggingIn = true
                Task { @MainActor in
                    do {
                        let cookie = try await provider.passwordLogin(username: mhubUsername.trimmingCharacters(in: .whitespacesAndNewlines),
                                                                     password: mhubPassword)
                        model.saveCookie(cookie, for: sourceID)
                        model.showToast("登录成功")
                        dismiss()
                    } catch {
                        model.showToast("登录失败：\(error.localizedDescription)")
                    }
                    passwordLoggingIn = false
                }
            } label: {
                HStack {
                    if passwordLoggingIn { ProgressView().tint(.white) }
                    Text(passwordLoggingIn ? "正在登录…" : "登录")
                        .font(.system(size: 15, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .foregroundStyle(theme.palette.onPrimary)
                .background(theme.palette.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(passwordLoggingIn)
            manualSection
        }
    }

    // MARK: - Spotify OAuth

    private var spotifySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spotify 登录")
                .font(.system(size: 14, weight: .semibold))
            Text("在 Spotify Developer Dashboard 创建应用，Redirect URI 填 `mymusic://spotify-callback`，再把 Client ID 填到这里。登录使用 PKCE，不需要 Client Secret。")
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
            field("Client ID", text: $spotifyClientID, placeholder: "Spotify App Client ID")
            Button {
                guard !spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    model.showToast("先填 Client ID"); return
                }
                spotifyBusy = true
                UserDefaults.standard.set(spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "myMusic.spotify.clientID")
                Task { @MainActor in
                    do {
                        let token = try await spotifyOAuth.login(clientID: spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines))
                        model.saveCookie(token, for: "spotify")
                        model.showToast("Spotify 登录成功")
                        dismiss()
                    } catch {
                        model.showToast("Spotify 登录失败：\(error.localizedDescription)")
                    }
                    spotifyBusy = false
                }
            } label: {
                HStack(spacing: 8) {
                    if spotifyBusy { ProgressView().tint(.white) }
                    Text(spotifyBusy ? "正在登录…" : "使用 Spotify 登录")
                        .font(.system(size: 15, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .foregroundStyle(theme.palette.onPrimary)
                .background(theme.palette.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(spotifyBusy)
            manualSection
        }
    }

    // MARK: - Subsonic

    private var subsonicForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !subsonicServers.profiles.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("已保存的服务器").font(.system(size: 13, weight: .semibold))
                    ForEach(subsonicServers.profiles) { profile in
                        HStack(spacing: 8) {
                            Image(systemName: subsonicServers.active?.id == profile.id
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(subsonicServers.active?.id == profile.id
                                                 ? theme.palette.primary : theme.palette.onSurfaceVariant)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.displayName).font(.system(size: 13, weight: .medium))
                                Text(profile.server).font(.system(size: 10))
                                    .foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                            }
                            Spacer()
                            Button("编辑") {
                                editingSubsonicID = profile.id
                                subsonicName = profile.name
                                subsonicServer = profile.server
                                subsonicUser = profile.username
                                subsonicPassword = profile.password
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(theme.palette.primary)
                            Button {
                                subsonicServers.activate(profile.id)
                                model.showToast("已切换到 \(profile.displayName)")
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                            Button(role: .destructive) {
                                subsonicServers.delete(profile.id)
                                if editingSubsonicID == profile.id { clearSubsonicForm() }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .font(.system(size: 12))
                            .buttonStyle(.plain)
                            .foregroundStyle(.red)
                        }
                        .padding(10)
                        .background(theme.palette.surfaceContainerLow,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            field("显示名称（可选）", text: $subsonicName, placeholder: "家里的 Navidrome")
            field("服务器地址", text: $subsonicServer, placeholder: "https://music.example.com")
            field("用户名", text: $subsonicUser, placeholder: "username")
            SecureField("密码", text: $subsonicPassword)
                .textFieldStyle(.roundedBorder)
            Button {
                let server = subsonicServer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !server.isEmpty, !subsonicUser.isEmpty else {
                    model.showToast("服务器与用户名不能为空"); return
                }
                let name = subsonicName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (URL(string: server)?.host ?? "Subsonic") : subsonicName
                let saved = subsonicServers.save(id: editingSubsonicID, name: name, server: server,
                                                 username: subsonicUser, password: subsonicPassword)
                editingSubsonicID = saved.id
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

    private var qrHint: String {
        if state == .waiting {
            if sourceID == "qq" { return "请用 QQ App 扫码并在手机上确认（不是 QQ 音乐）" }
            if sourceID == "kugou" { return "请用酷狗音乐 App 扫码并在手机上确认" }
            if sourceID == "netease" { return "请用网易云音乐 App 扫码并在手机上确认" }
        }
        if state == .waiting {
            if let session,
               session.qrImage.isEmpty,
               session.qrURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "二维码内容为空，请刷新重试"
            }
            return "打开对应 App，扫一扫登录"
        }
        if state == .scanned { return "已扫码，请在手机上确认" }
        return message
    }

    /// 汽水/QQ 的二维码图片字段可能是纯 base64，也可能带 `data:image/png;base64,` 前缀。
    private func qrImage(from raw: String) -> UIImage? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let range = value.range(of: "base64,") {
            value = String(value[range.upperBound...])
        }
        guard let data = Data(base64Encoded: value, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return UIImage(data: data)
    }

    // MARK: - 动作

    private func loadConfig() {
        spotifyClientID = UserDefaults.standard.string(forKey: "myMusic.spotify.clientID") ?? ""
        guard sourceID == "subsonic" else { return }
        subsonicServers.reload()
        if let active = subsonicServers.active {
            editingSubsonicID = active.id
            subsonicName = active.name
            subsonicServer = active.server
            subsonicUser = active.username
            subsonicPassword = active.password
        }
        manualCookie = model.cookie(for: sourceID)
    }

    private func clearSubsonicForm() {
        editingSubsonicID = nil
        subsonicName = ""
        subsonicServer = ""
        subsonicUser = ""
        subsonicPassword = ""
    }

    private func start() {
        guard sourceID != "subsonic", info?.qrLogin == true, let provider else {
            manualCookie = model.cookie(for: sourceID)
            message = info?.qrLogin == true ? "" : "该音源暂不支持扫码，请粘贴 Cookie。"
            return
        }
        pollTask?.cancel()
        if let session { provider.cancelLogin(sessionID: session.sessionID) }
        let generation = UUID()
        pollGeneration = generation
        session = nil
        state = .waiting
        message = ""
        consecutiveErrors = 0
        pollTask = Task { @MainActor in
            do {
                let loginType = sourceID == "qq" ? "qr:\(qqChannel)" : "qr"
                let value = try await provider.createLogin(type: loginType)
                guard !Task.isCancelled, pollGeneration == generation else { return }
                session = value
                await poll(value, provider: provider, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                guard pollGeneration == generation else { return }
                message = "二维码生成失败：\(error.localizedDescription)"
                state = .failed
            }
        }
    }

    /// 扫码后手机会跳到对应 App，回来时网络请求经常刚好被打断。
    /// 单次失败不再直接判死，连续 12 次失败才停止，和 Coda 上游的行为保持一致。
    private func poll(_ value: QRLoginSession, provider: MusicSourceProvider, generation: UUID) async {
        while !Task.isCancelled, pollGeneration == generation {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, pollGeneration == generation else { return }
            do {
                let result = try await provider.checkLogin(sessionID: value.sessionID)
                guard !Task.isCancelled, pollGeneration == generation else { return }
                consecutiveErrors = 0
                state = result.state
                message = result.message
                switch result.state {
                case .confirmed:
                    let cookie = result.cookie.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cookie.isEmpty else {
                        state = .failed
                        message = "登录成功但未拿到 Cookie，请刷新二维码重试"
                        return
                    }
                    model.saveCookie(cookie, for: sourceID)
                    model.showToast("\(SourceCatalog.name(sourceID)) 登录成功")
                    dismiss()
                    return
                case .expired, .failed:
                    return
                case .waiting, .scanned:
                    continue
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, pollGeneration == generation else { return }
                consecutiveErrors += 1
                if consecutiveErrors >= 12 {
                    state = .failed
                    message = "扫码轮询多次失败：\(error.localizedDescription)"
                    return
                }
                message = state == .scanned
                    ? "已扫码，正在等待手机确认（网络重试 \(consecutiveErrors)/12）"
                    : "网络波动，正在重试（\(consecutiveErrors)/12）"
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


@MainActor
final class SpotifyOAuth: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<String, Error>?

    func login(clientID: String) async throws -> String {
        let verifier = Self.verifier()
        let challenge = Self.challenge(for: verifier)
        let state = UUID().uuidString
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge)
        ]
        guard let url = components.url else { throw SpotifyOAuthError.badURL }

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "mymusic") { [weak self] callback, error in
                guard let self else { return }
                if let error {
                    self.finish(.failure(error)); return
                }
                guard let callback,
                      let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
                      let code = query.first(where: { $0.name == "code" })?.value,
                      query.first(where: { $0.name == "state" })?.value == state else {
                    self.finish(.failure(SpotifyOAuthError.badCallback)); return
                }
                Task {
                    do { self.finish(.success(try await Self.exchange(code: code, verifier: verifier, clientID: clientID))) }
                    catch { self.finish(.failure(error)) }
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                self.finish(.failure(SpotifyOAuthError.cannotStart))
            }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        session?.cancel()
        session = nil
        continuation?.resume(with: result)
        continuation = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? UIWindow(frame: UIScreen.main.bounds)
    }

    private static func exchange(code: String, verifier: String, clientID: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = root["access_token"] as? String else {
            let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw SpotifyOAuthError.tokenExchange((message?["error_description"] as? String) ?? "token 交换失败")
        }
        let expires = (root["expires_in"] as? Int) ?? 3600
        let token: [String: Any] = [
            "access_token": access,
            "refresh_token": root["refresh_token"] as? String ?? "",
            "expires_at": Int(Date().timeIntervalSince1970) + expires
        ]
        let encoded = try JSONSerialization.data(withJSONObject: token, options: [.sortedKeys])
        return String(data: encoded, encoding: .utf8) ?? access
    }

    private static func verifier() -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<64).compactMap { _ in chars.randomElement() })
    }

    private static func challenge(for verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static let redirectURI = "mymusic://spotify-callback"
    private static let scopes = "user-read-private user-read-email user-library-read user-library-modify playlist-read-private playlist-read-collaborative playlist-modify-private playlist-modify-public"
}

enum SpotifyOAuthError: LocalizedError {
    case badURL, badCallback, cannotStart, tokenExchange(String)
    var errorDescription: String? {
        switch self {
        case .badURL: return "无法生成 Spotify 登录地址"
        case .badCallback: return "Spotify 回调缺少 code/state"
        case .cannotStart: return "无法打开 Spotify 登录页"
        case .tokenExchange(let message): return message
        }
    }
}
