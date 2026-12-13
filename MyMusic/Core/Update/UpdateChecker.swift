import Foundation
import SwiftUI

struct AppRelease: Identifiable, Equatable {
    var version: String
    var tag: String
    var title: String
    var notes: String
    var pageURL: URL?
    var ipaURL: URL?

    var id: String { tag }
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    @Published private(set) var latest: AppRelease?
    @Published private(set) var checking = false
    @Published private(set) var error: String?
    @Published private(set) var checkedAt: Date?

    var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.7.0"
    }

    var currentBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "5"
    }

    var hasUpdate: Bool {
        guard let latest else { return false }
        return Self.compare(latest.version, currentVersion) > 0
    }

    private var didAutoCheck = false

    private init() {}

    func checkIfNeeded() {
        guard !didAutoCheck else { return }
        didAutoCheck = true
        Task { await check() }
    }

    func check() async {
        guard !checking else { return }
        checking = true
        error = nil
        defer { checking = false; checkedAt = Date() }
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/agr810/myMusic-ios/releases/latest")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("myMusic-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw NSError(domain: "UpdateChecker", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "更新服务返回 \((response as? HTTPURLResponse)?.statusCode ?? 0)"])
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = root["tag_name"] as? String else {
                throw NSError(domain: "UpdateChecker", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "发布信息格式不正确"])
            }
            let version = tag
                .replacingOccurrences(of: "ios-v", with: "")
                .replacingOccurrences(of: "v", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let assets = root["assets"] as? [[String: Any]] ?? []
            let ipa = assets.first { ($0["name"] as? String)?.hasSuffix(".ipa") == true }
            latest = AppRelease(
                version: version,
                tag: tag,
                title: (root["name"] as? String) ?? "myMusic \(version)",
                notes: (root["body"] as? String) ?? "",
                pageURL: (root["html_url"] as? String).flatMap(URL.init(string:)),
                ipaURL: (ipa?["browser_download_url"] as? String).flatMap(URL.init(string:))
            )
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 逐段比较：1.4.0 < 1.5.0 < 1.6.0；忽略 v 前缀与非数字尾缀。
    static func compare(_ lhs: String, _ rhs: String) -> Int {
        let left = segments(lhs), right = segments(rhs)
        for i in 0..<max(left.count, right.count) {
            let a = i < left.count ? left[i] : 0
            let b = i < right.count ? right[i] : 0
            if a != b { return a > b ? 1 : -1 }
        }
        return 0
    }

    private static func segments(_ value: String) -> [Int] {
        value.lowercased()
            .replacingOccurrences(of: "ios-v", with: "")
            .replacingOccurrences(of: "v", with: "")
            .split(separator: ".")
            .map { part in
                let digits = part.prefix { $0.isNumber }
                return Int(digits) ?? 0
            }
    }
}

struct UpdateCard: View {
    @Environment(\.appTheme) private var theme
    @ObservedObject private var checker = UpdateChecker.shared

    var body: some View {
        SettingsCard(title: "版本与更新") {
            InfoRow(title: "当前版本", value: "\(checker.currentVersion) (\(checker.currentBuild))")
            InfoRow(title: "对应上游", value: "mytv-android/myMusic 1.1")

            HStack(spacing: 10) {
                Button {
                    Task { await checker.check() }
                } label: {
                    HStack(spacing: 6) {
                        if checker.checking { ProgressView().controlSize(.small) }
                        Text(checker.checking ? "检查中…" : "检查更新")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.palette.onPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(theme.palette.primary))
                }
                .buttonStyle(.plain)
                .disabled(checker.checking)

                if let latest = checker.latest {
                    if checker.hasUpdate {
                        Text("发现 \(latest.version)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.palette.primary)
                    } else {
                        Text("已是最新")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 6)

            if let latest = checker.latest, checker.hasUpdate {
                VStack(alignment: .leading, spacing: 6) {
                    Text(latest.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.palette.onSurface)
                    Text(latest.notes)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(6)
                    HStack(spacing: 12) {
                        if let page = latest.pageURL {
                            Link("打开发布页", destination: page)
                                .font(.system(size: 12, weight: .semibold))
                        }
                        if let ipa = latest.ipaURL {
                            Link("下载 IPA", destination: ipa)
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            if let error = checker.error {
                Text("检查失败：\(error)")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.error)
                    .padding(.vertical, 4)
            }
        }
    }
}
