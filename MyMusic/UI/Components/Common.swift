import SwiftUI

// MARK: - 页头 / 分节

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    private let trailing: () -> Trailing

    init(title: String, subtitle: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 12) {
                Text(title)
                    .font(.system(size: 42, weight: .bold))
                    .tracking(-0.6)
                Spacer(minLength: 8)
                trailing()
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    @Environment(\.appTheme) private var theme
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    private let trailing: () -> Trailing

    init(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
            Spacer(minLength: 8)
            trailing()
        }
    }

    @Environment(\.appTheme) private var theme
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}

// MARK: - 按钮 / 过滤器

struct FilterChip: View {
    let title: String
    let selected: Bool
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(selected ? theme.palette.onSecondaryContainer : theme.palette.onSurfaceVariant)
            .padding(.horizontal, 15)
            .frame(height: 36)
            .background(selected ? theme.palette.secondaryContainer : Color.clear)
            .overlay {
                Capsule().stroke(selected ? Color.clear : theme.palette.outlineVariant, lineWidth: 1)
            }
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct PlayAllChip: View {
    let title: String
    var icon: String = "play.fill"
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(theme.palette.onPrimaryContainer)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(theme.palette.primaryContainer)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct CircleIconButton: View {
    let icon: String
    var size: CGFloat = 40
    var tint: Color? = nil
    var accessibilityLabel: String? = nil
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(tint ?? theme.palette.onSurfaceVariant)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel ?? icon.replacingOccurrences(of: ".fill", with: ""))
    }
}

struct PrimaryPlayButton: View {
    var size: CGFloat = 56
    var isPlaying: Bool
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(theme.palette.primary)
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(theme.palette.onPrimary)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "暂停" : "播放")
    }
}

// MARK: - 歌曲行

struct SongRow: View {
    let song: Song
    var index: Int? = nil
    var showsCover: Bool = true
    var selecting: Bool = false
    var selected: Bool = false
    var badges: [String] = []
    var availability: AvailabilityStatus? = nil
    var onTap: () -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var subtitleSize: CGFloat = 13
    @State private var showComments = false

    private var isCurrent: Bool { model.player.current?.id == song.id }

    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(selected ? theme.palette.primary : theme.palette.onSurfaceVariant.opacity(0.5))
                    .frame(width: 26)
            } else if let index {
                Text("\(index)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.palette.primary)
                    .frame(width: 26, alignment: .leading)
                    .monospacedDigit()
            }
            if showsCover {
                RemoteImage(url: song.cover)
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(song.name)
                        .font(.system(size: titleSize, weight: .semibold))
                        .foregroundStyle(theme.palette.onSurface)
                        .lineLimit(1)
                    if song.access == .vip {
                        Text("VIP")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(theme.palette.primary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .overlay(Capsule().stroke(theme.palette.primary.opacity(0.5), lineWidth: 0.8))
                    }
                }
                Text(song.subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                    .lineLimit(1)
                if !badges.isEmpty || availability != nil {
                    HStack(spacing: 4) {
                        if let availability {
                            Text(availability.label)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(availability == .full ? theme.palette.primary
                                                 : theme.palette.onSurfaceVariant)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Capsule().fill(theme.palette.surfaceContainerHigh))
                        }
                        ForEach(Array(badges.prefix(3).enumerated()), id: \.offset) { _, badge in
                            Text(badge)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Capsule().fill(theme.palette.surfaceContainerHigh))
                        }
                        if badges.count > 3 {
                            Text("+\(badges.count - 3)")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            if isCurrent {
                PlayingBars(active: model.player.isPlaying, color: theme.palette.primary)
            } else if song.durationMS > 0 {
                Text(song.durationText)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
            menu
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isCurrent ? theme.palette.primaryContainer.opacity(0.55) : theme.palette.surfaceContainerLow)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .contextMenu { menuContent }
        .sheet(isPresented: $showComments) {
            CommentsView(song: song)
                .environmentObject(model)
                .environment(\.appTheme, theme)
        }
    }

    private var menu: some View {
        Menu {
            menuContent
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .frame(width: 30, height: 34)
                .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private var menuContent: some View {
        Button {
            model.player.playNext(song)
            model.showToast("已设为下一首")
        } label: { Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button {
            model.toggleLike(song)
        } label: {
            Label(model.library.isLiked(song) ? "取消喜欢" : "喜欢", systemImage: model.library.isLiked(song) ? "heart.fill" : "heart")
        }
        Button {
            model.pendingAddSong = song
        } label: { Label("加入歌单", systemImage: "text.badge.plus") }
        if !song.isLocal {
            Button {
                showComments = true
            } label: { Label("查看评论", systemImage: "bubble.left.and.bubble.right") }
        }
        if !song.isLocal {
            if let state = model.library.downloadState(for: song) {
                if state.isActive {
                    Button(role: .destructive) {
                        model.library.cancelDownload(song)
                        model.showToast("已取消下载")
                    } label: { Label("取消下载", systemImage: "xmark.circle") }
                } else if state.canRetry {
                    Button {
                        model.library.retryDownload(song)
                        model.showToast("已重新加入下载队列")
                    } label: { Label("重试下载（\(state.status.label)）", systemImage: "arrow.clockwise.circle") }
                }
            } else if !model.library.isDownloaded(song) {
                Button {
                    model.library.download(song)
                    model.showToast("已加入下载队列")
                } label: { Label("下载到本机", systemImage: "arrow.down.circle") }
            }
        }
        if let path = song.localPath, path.contains("/Downloads/") {
            Button(role: .destructive) {
                model.library.deleteDownload(song)
            } label: { Label("删除下载文件", systemImage: "trash") }
        }
    }
}

// MARK: - 歌单卡片

struct PlaylistCard: View {
    let item: PlaylistItem
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                RemoteImage(url: item.cover)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text(item.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.palette.onSurface)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !item.playCountText.isEmpty {
                    Text("\(item.playCountText) 次播放")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistRow: View {
    let item: PlaylistItem
    var action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RemoteImage(url: item.cover)
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.palette.onSurface)
                        .lineLimit(1)
                    Text("\(item.creator) · \(item.trackCount) 首")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.6))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.palette.surfaceContainerLow))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 提示 / 空状态

struct ToastView: View {
    let text: String
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(theme.palette.onSurface)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(theme.palette.outlineVariant.opacity(0.4), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.7))
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(theme.palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

// MARK: - 加载

struct LoadingRow: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().tint(theme.palette.primary)
            Text("加载中…")
                .font(.system(size: 13))
                .foregroundStyle(theme.palette.onSurfaceVariant)
        }
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
    }
}

/// 自建歌单的四格拼贴封面；没有封面时回退到音符。
struct PlaylistCollageView: View {
    let covers: [String]
    var size: CGFloat = 52
    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.palette.secondaryContainer)
            if covers.isEmpty {
                Image(systemName: "music.note.list")
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(theme.palette.onSecondaryContainer)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)],
                          spacing: 1) {
                    ForEach(Array(covers.prefix(4).enumerated()), id: \.offset) { _, cover in
                        RemoteImage(url: cover)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if covers.count < 4 {
                        ForEach(covers.count..<4, id: \.self) { _ in
                            Rectangle().fill(theme.palette.secondaryContainer)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(width: size, height: size)
        .clipped()
    }
}
