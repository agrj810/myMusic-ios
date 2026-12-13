import Foundation
import SwiftUI

struct ProviderContractResult: Identifiable, Sendable {
    var id = UUID()
    var suite: String
    var name: String
    var passed: Bool
    var detail: String
}

/// 运行在 App 内的 Provider 契约检查。不是联网抓取，而是检查注册表、
/// 能力标记之间的依赖关系，以及所有平台分享链接的固定解析用例。
/// 网络接口的真机可用性仍由各 Provider 自己的错误提示暴露。
@MainActor
enum ProviderContractSuite {
    static func run() -> [ProviderContractResult] {
        let registry = SourceRegistry.shared
        var results: [ProviderContractResult] = []

        results.append(check("注册表", "音源目录数量",
                             SourceCatalog.all.count >= 19,
                             "\(SourceCatalog.all.count) 个目录项"))
        let ids = registry.allIDs
        results.append(check("注册表", "音源 ID 不重复",
                             Set(ids).count == ids.count,
                             "\(ids.count) 个注册项"))

        for id in ids {
            guard let provider = registry.provider(id) else {
                results.append(check("注册表", "\(id) 有 Provider", false, "缺失"))
                continue
            }
            let info = provider.info
            if provider is UnavailableProvider { continue }
            results.append(check(id, "info.id 与注册 ID 一致",
                                 SourceCatalog.canonical(info.id) == id,
                                 "info=\(info.id)"))
            results.append(check(id, "名称非空", !info.name.isEmpty, info.name))
            let checks: [(Bool, String, Bool, String)] = [
                (info.topLists, "topListSongs", info.topListSongs, "榜单列表需要榜单歌曲"),
                (info.topListSongs, "topLists", info.topLists, "榜单歌曲需要榜单列表"),
                (info.searchPlaylist, "playlistSongs", info.playlistSongs, "搜索歌单需要歌单歌曲"),
                (info.playlistWrite, "userPlaylists", info.userPlaylists, "写入歌单需要个人歌单"),
                (info.playlistReorder, "playlistWrite", info.playlistWrite, "排序需要写入能力"),
                (info.qrLogin || info.passwordLogin, "loginRequired", info.loginRequired, "登录入口应标记需要登录")
            ]
            for (condition, dependency, actual, message) in checks where condition {
                results.append(check(id, "能力依赖：\(dependency)", actual,
                                     actual ? "满足" : "声明了能力但缺少 \(dependency)（\(message)）"))
            }
        }

        let fixtures: [(String, String, MusicLink.Kind, String)] = [
            ("网易云歌曲", "https://music.163.com/song?id=347230", .song, "netease"),
            ("网易云歌单", "https://music.163.com/playlist?id=60198", .playlist, "netease"),
            ("QQ 歌曲", "https://y.qq.com/n/ryqq/songDetail/0039MnYb0qxYhV", .song, "qq"),
            ("QQ 歌单", "https://y.qq.com/n/ryqq/playlist/7667133771", .playlist, "qq"),
            ("酷狗歌曲", "https://www.kugou.com/song/#hash=ABC123", .song, "kugou"),
            ("酷我歌曲", "https://www.kuwo.cn/play_detail/123456", .song, "kuwo"),
            ("Bilibili 视频", "https://www.bilibili.com/video/BV1xx411c7mD", .song, "bilibili"),
            ("YouTube 歌曲", "https://music.youtube.com/watch?v=dQw4w9WgXcQ", .song, "youtubemusic"),
            ("Spotify 歌曲", "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT", .song, "spotify"),
            ("Apple Music 歌曲", "https://music.apple.com/cn/album/name/1234567890?i=1234567891", .song, "apple")
        ]
        for (name, text, kind, source) in fixtures {
            let parsed = LinkParser.parse(text)
            let passed = parsed?.kind == kind && parsed?.source == source
            results.append(check("链接解析", name, passed,
                                 parsed.map { "\($0.source)/\($0.kind.rawValue)" } ?? "未解析"))
        }

        results.append(check("路由", "设置路由可枚举",
                             Set(SettingsSection.allCases.map(\.rawValue)).count == SettingsSection.allCases.count,
                             "\(SettingsSection.allCases.count) 个设置页"))
        return results
    }

    private static func check(_ suite: String, _ name: String, _ passed: Bool, _ detail: String) -> ProviderContractResult {
        ProviderContractResult(suite: suite, name: name, passed: passed, detail: detail)
    }
}

struct ContractTestsView: View {
    @Environment(\.appTheme) private var theme
    @State private var results: [ProviderContractResult] = []
    @State private var running = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Provider 契约检查").font(.system(size: 18, weight: .semibold))
                        Text("注册表、能力依赖与固定链接用例；不访问网络。")
                            .font(.system(size: 11)).foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                    Spacer()
                    if running { ProgressView().controlSize(.small) }
                    Button("运行") { run() }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                        .buttonStyle(.plain)
                }
                if !results.isEmpty {
                    HStack(spacing: 14) {
                        Text("通过 \(results.filter(\.passed).count)").foregroundStyle(theme.palette.primary)
                        Text("失败 \(results.filter { !$0.passed }.count)")
                            .foregroundStyle(results.contains { !$0.passed } ? .red : theme.palette.onSurfaceVariant)
                    }
                    .font(.system(size: 13, weight: .semibold))
                }
                ForEach(results) { result in
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: result.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(result.passed ? theme.palette.primary : .red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("[\(result.suite)] \(result.name)")
                                .font(.system(size: 12, weight: .semibold))
                            Text(result.detail).font(.system(size: 11))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(theme.palette.surfaceContainerLow,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(20)
        }
        .background(theme.palette.surface)
        .navigationTitle("契约检查")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if results.isEmpty { run() } }
    }

    private func run() {
        guard !running else { return }
        running = true
        Task { @MainActor in
            results = ProviderContractSuite.run()
            running = false
        }
    }
}
