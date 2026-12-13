import SwiftUI

/// 下载队列：显示排队/解析/下载/失败状态，支持取消、重试、仅 Wi-Fi。
/// 只负责本机下载，不改变资料库里的下载记录。
struct DownloadManagerView: View {
    @ObservedObject var library: LibraryStore
    @Environment(\.appTheme) private var theme

    private var visibleStates: [DownloadState] {
        library.downloadItems.filter { $0.status != .completed }
    }

    var body: some View {
        SettingsCard(title: "下载队列") {
            ToggleRow(title: "仅 Wi-Fi 下载",
                      subtitle: "蜂窝网络下新任务会暂停，连上 Wi-Fi 后自动继续",
                      isOn: $library.downloadWiFiOnly)
            if visibleStates.isEmpty {
                InfoRow(title: "状态", value: "没有正在下载或失败的任务")
            } else {
                ForEach(visibleStates) { state in
                    downloadRow(state)
                    if state.id != visibleStates.last?.id {
                        Divider().opacity(0.35)
                    }
                }
                if visibleStates.contains(where: { !$0.isActive }) {
                    ActionRow(title: "清除失败/取消记录", subtitle: "不会删除已下载的文件") {
                        library.clearDownloadHistory()
                    }
                }
            }
        }

        SettingsCard(title: "已下载（\(library.downloaded.count)）") {
            if library.downloaded.isEmpty {
                InfoRow(title: "状态", value: "还没有下载完成的歌曲")
            } else {
                ForEach(library.downloaded) { song in
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.palette.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(song.artist).font(.system(size: 10))
                                .foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                        }
                        Spacer()
                        if let path = song.localPath {
                            ShareLink(item: URL(fileURLWithPath: path)) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func downloadRow(_ state: DownloadState) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: icon(for: state.status))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(state.status == .failed ? .orange : theme.palette.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.song.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("\(state.song.artist) · \(state.status.label)")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if state.isActive {
                    Button("取消") { library.cancelDownload(state.song) }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                } else if state.canRetry {
                    Button("重试") { library.retryDownload(state.song) }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.palette.primary)
                }
            }
            if state.status == .downloading {
                ProgressView(value: state.progress)
                    .tint(theme.palette.primary)
                HStack {
                    Text(byteText(state.receivedBytes))
                    Spacer()
                    Text(state.totalBytes > 0 ? byteText(state.totalBytes) : "未知大小")
                }
                .font(.system(size: 9))
                .foregroundStyle(theme.palette.onSurfaceVariant)
            } else if !state.message.isEmpty {
                Text(state.message)
                    .font(.system(size: 10))
                    .foregroundStyle(state.status == .failed ? .orange : theme.palette.onSurfaceVariant)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func icon(for status: DownloadStatus) -> String {
        switch status {
        case .queued: return "clock"
        case .resolving: return "magnifyingglass"
        case .downloading: return "arrow.down.circle.fill"
        case .paused: return "wifi"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        case .completed: return "checkmark.circle.fill"
        }
    }

    private func byteText(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 MB" }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}
