import SwiftUI

/// 歌曲评论。目前网易云实现了公开评论接口，其他平台会显示“暂不支持”。
struct CommentsView: View {
    let song: Song
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel

    @State private var comments: [SongComment] = []
    @State private var loading = true
    @State private var message = ""

    private var provider: MusicSourceProvider? {
        SourceRegistry.shared.provider(song.source)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        RemoteImage(url: song.cover)
                            .frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.name).font(.system(size: 16, weight: .semibold))
                            Text(song.artist).font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                        Spacer()
                    }
                    .padding(.bottom, 4)

                    if loading {
                        LoadingRow()
                    } else if comments.isEmpty {
                        EmptyStateView(icon: "bubble.left.and.bubble.right",
                                       title: "还没有评论",
                                       message: message.isEmpty ? "该平台暂未开放评论，或这首歌还没有人留言" : message)
                    } else {
                        ForEach(comments) { comment in
                            HStack(alignment: .top, spacing: 10) {
                                RemoteImage(url: comment.avatar)
                                    .frame(width: 34, height: 34)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(comment.user.isEmpty ? "匿名用户" : comment.user)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(theme.palette.onSurfaceVariant)
                                    Text(comment.content)
                                        .font(.system(size: 14))
                                        .foregroundStyle(theme.palette.onSurface)
                                        .lineSpacing(2)
                                    HStack(spacing: 6) {
                                        Text(comment.time.isEmpty ? "" : dateText(comment.time))
                                            .font(.system(size: 10))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                        Spacer()
                                        Image(systemName: "heart")
                                            .font(.system(size: 10))
                                        Text("\(comment.likedCount)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(theme.palette.onSurfaceVariant)
                                    }
                                }
                            }
                            .padding(12)
                            .background(theme.palette.surfaceContainerLow,
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
                .padding(20)
            }
            .background(theme.palette.surface)
            .navigationTitle("评论 · \(song.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        loading = true
        defer { loading = false }
        guard let provider else { message = "未知音源"; return }
        guard provider.info.comments else {
            message = "\(provider.info.name) 暂未移植评论"
            return
        }
        let cookie = model.cookie(for: song.source)
        if let page = try? await provider.comments(cookie: cookie, song: song, page: 1, limit: 30) {
            comments = page.comments
        } else {
            message = "评论加载失败，可能是接口限制"
        }
    }

    private func dateText(_ raw: String) -> String {
        guard let value = Double(raw) else { return raw }
        let date = Date(timeIntervalSince1970: value / 1000)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
