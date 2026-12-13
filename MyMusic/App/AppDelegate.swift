import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppLog.shared.info("生命周期", "application didFinishLaunching")
        return true
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        AppLog.shared.info("下载", "系统回调后台下载事件：\(identifier)")
        BackgroundDownloadCenter.shared.backgroundEventsCompletion = completionHandler
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        AppLog.shared.warning("生命周期", "收到系统内存警告")
        Task { @MainActor in ImageStore.shared.handleMemoryWarning() }
    }
}
