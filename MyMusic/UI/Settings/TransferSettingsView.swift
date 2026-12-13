import SwiftUI
import UniformTypeIdentifiers

/// 歌单迁移入口。上游 `PlaylistTransfer` 支持 myMusic / 洛雪 / M3U，这里先落 myMusic JSON 与 M3U，
/// 文本条目只保留歌名/歌手，导入后由聚合搜索再匹配成平台歌。
struct TransferSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    @State private var showImporter = false
    @State private var showExporter = false
    @State private var document: PlaylistTransferDocument?
    @State private var exportType: UTType = .json
    @State private var exportName = "myMusic-playlists.json"
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "导出") {
                Text("当前 \(model.library.playlists.count) 个自建歌单、\(model.library.liked.count) 首喜欢。JSON 保留完整歌曲字段，M3U 可导入其它播放器。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    actionButton("导出 JSON", icon: "doc.text") {
                        do {
                            document = PlaylistTransferDocument(data: try PlaylistTransfer.exportJSON(
                                liked: model.library.liked, playlists: model.library.playlists))
                            exportType = .json
                            exportName = "myMusic-playlists.json"
                            showExporter = true
                        } catch {
                            report(error.localizedDescription, isError: true)
                        }
                    }
                    actionButton("导出 M3U", icon: "list.bullet.rectangle") {
                        document = PlaylistTransferDocument(data: Data(PlaylistTransfer.exportM3U(
                            liked: model.library.liked, playlists: model.library.playlists).utf8))
                        exportType = .m3uPlaylist
                        exportName = "myMusic-playlists.m3u"
                        showExporter = true
                    }
                }
            }

            SettingsCard(title: "导入") {
                Text("支持 myMusic JSON、M3U/M3U8、洛雪 playListPart_v2 / playList_v2 / allData_v2 及旧版洛雪歌单。导入按歌单名合并，同名歌单追加未存在的歌曲；喜欢取并集。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                actionButton("从文件导入", icon: "square.and.arrow.down") {
                    showImporter = true
                }
            }

            if let message {
                Label(message, systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(isError ? .orange : theme.palette.primary)
                    .lineLimit(4)
            }

            SettingsCard(title: "平台歌单迁移矩阵") {
                ForEach(Array([
                    ("网易云", "读取账号歌单 / 导入到“我的”", "JSON、M3U"),
                    ("QQ 音乐", "读取账号歌单 / 播放", "JSON、M3U"),
                    ("酷狗", "读取账号歌单 / 播放", "JSON、M3U"),
                    ("酷我、咪咕、汽水、波点", "读取账号歌单 / 播放", "JSON、M3U"),
                    ("Apple Music / Spotify", "受平台 DRM 限制，仅链接与试听", "JSON"),
                    ("Subsonic", "多服务器歌单读取", "JSON、M3U"),
                    ("洛雪", "歌单文件导入 / 平台 id 映射", "JSON")
                ].enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(row.0).font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text(row.2).font(.system(size: 9))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        Text(row.1).font(.system(size: 10))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    }
                }
            }

            Text("说明：M3U 里的本地路径只在同设备有效；平台歌曲按 `source:nativeID` 恢复，不会重新下载音频。")
                .font(.system(size: 11))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.75))
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json, .m3uPlaylist, .plainText, .text],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else {
                    report("没有选择文件", isError: true)
                    return
                }
                importFile(url)
            case .failure(let error):
                report(error.localizedDescription, isError: true)
            }
        }
        .fileExporter(isPresented: $showExporter,
                      document: document,
                      contentType: exportType,
                      defaultFilename: exportName) { result in
            switch result {
            case .success(let url): report("已导出到 \(url.lastPathComponent)", isError: false)
            case .failure(let error): report(error.localizedDescription, isError: true)
            }
        }
    }

    private func importFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let parsed = try PlaylistTransfer.parse(data: data, fileName: url.lastPathComponent)
            guard !parsed.playlists.isEmpty || !parsed.liked.isEmpty else {
                report(parsed.warnings.first ?? "文件里没有歌单或歌曲", isError: true)
                return
            }
            model.library.mergeFromSync(liked: parsed.liked, playlists: parsed.playlists)
            report("已导入 \(parsed.playlists.count) 个歌单、\(parsed.liked.count) 首喜欢", isError: false)
        } catch {
            report("导入失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func report(_ text: String, isError: Bool) {
        self.message = text
        self.isError = isError
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(theme.palette.primaryContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(theme.palette.onPrimaryContainer)
        }
        .buttonStyle(.plain)
    }
}
