import SwiftUI
import UIKit

@main
@MainActor
struct MyMusicApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onAppear {
                    LocalLibrary.ensureDirectories()
                    let info = Bundle.main.infoDictionary ?? [:]
                    let version = info["CFBundleShortVersionString"] as? String ?? "?"
                    let build = info["CFBundleVersion"] as? String ?? "?"
                    AppLog.shared.info("启动", "myMusic \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)")
                    model.loadInitial()
                }
                .onOpenURL { url in
                    handle(url)
                }
        }
    }

    private func handle(_ url: URL) {
        if url.isFileURL {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let target = LocalLibrary.importFile(at: url) {
                model.showToast("已导入 \(target.lastPathComponent)")
                model.select(.library)
                model.push(.localMusic)
            } else {
                model.showToast("无法导入这个文件")
            }
            return
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "mymusic" else { return }
        if components.host == "local" {
            model.select(.library)
            model.push(.localMusic)
        } else if components.host == "player" {
            model.showPlayer = true
        } else if components.host == "charts" {
            model.select(.charts)
        } else if components.host == "playlists" {
            model.select(.playlists)
        } else if components.host == "recent" {
            model.select(.library)
            model.push(.recent)
        } else if components.host == "random" {
            model.playRandom()
        } else if components.host == "library" {
            model.select(.library)
        } else if components.host == "room",
                  let code = components.queryItems?.first(where: { $0.name == "code" })?.value {
            LanCompanionService.shared.join(room: code)
            model.push(.settingsSection(.screens))
        }
    }
}
