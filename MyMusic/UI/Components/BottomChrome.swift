import SwiftUI

// MARK: - 音源筛选条

struct SourceChips: View {
    enum Scope { case charts, playlists }

    var scope: Scope = .charts
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    private var sources: [SourceDescriptor] {
        let enabled = Set(SourceRegistry.shared.enabledIDs)
        return SourceCatalog.all.filter { source in
            guard enabled.contains(source.id), source.available,
                  let info = SourceRegistry.shared.provider(source.id)?.info else { return false }
            switch scope {
            case .charts:
                return info.topLists || info.hotSongs
            case .playlists:
                return info.recommendedPlaylists || info.playlistCategories
            }
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sources) { source in
                    FilterChip(title: source.name, selected: model.sourceID == source.id) {
                        model.setBrowseSource(source.id)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }
}

// MARK: - 迷你播放器

struct MiniPlayerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        if let song = model.player.current {
            HStack(spacing: 12) {
                Button {
                    model.showPlayer = true
                } label: {
                    HStack(spacing: 12) {
                        RemoteImage(url: song.cover)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(theme.palette.onSurface)
                                .lineLimit(1)
                            Text(song.artist.isEmpty ? song.album : song.artist)
                                .font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    model.player.togglePlay()
                } label: {
                    ZStack {
                        Circle().fill(theme.palette.primary)
                        Image(systemName: model.player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.palette.onPrimary)
                    }
                    .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)

                Button {
                    model.player.next()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .frame(width: 34, height: 38)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 64)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(theme.palette.surfaceContainer.opacity(0.72))
                }
            }
            .overlay(alignment: .bottom) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.palette.outlineVariant.opacity(0.45))
                        Capsule()
                            .fill(theme.palette.primary)
                            .frame(width: max(0, proxy.size.width * CGFloat(model.player.progress)))
                    }
                }
                .frame(height: 2.5)
                .padding(.horizontal, 16)
                .padding(.bottom, 7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
            .offset(y: dragOffset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        dragOffset = min(0, value.translation.height)
                    }
                    .onEnded { value in
                        if value.translation.height < -36 { model.showPlayer = true }
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { dragOffset = 0 }
                    }
            )
        }
    }
}

// MARK: - 底部导航

struct BottomNavigation: View {
    /// 有歌曲在播时用 Android 版同款的通栏导航条；否则是悬浮胶囊。
    var docked: Bool
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    model.select(tab)
                } label: {
                    VStack(spacing: 3) {
                        ZStack {
                            Capsule()
                                .fill(model.tab == tab ? theme.palette.secondaryContainer : Color.clear)
                                .frame(width: 48, height: 30)
                            Image(systemName: tab.icon)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(model.tab == tab ? theme.palette.primary : theme.palette.onSurfaceVariant)
                        }
                        Text(tab.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(model.tab == tab ? theme.palette.primary : theme.palette.onSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 7)
        .padding(.bottom, docked ? 4 : 6)
        .background {
            if docked {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(theme.palette.surface.opacity(0.55))
                    .ignoresSafeArea(edges: .bottom)
            } else {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(theme.palette.surfaceContainer.opacity(0.66)))
                    .shadow(color: .black.opacity(0.10), radius: 18, y: 6)
            }
        }
        .clipShape(docked ? AnyShape(RoundedRectangle(cornerRadius: 0)) : AnyShape(Capsule()))
        .padding(.horizontal, docked ? 0 : 20)
    }
}

/// iOS 16 的 `clipShape` 需要具体 Shape，用一个轻量类型擦除。
struct AnyShape: Shape {
    private let pathBuilder: (CGRect) -> Path

    init<S: Shape>(_ shape: S) {
        pathBuilder = { shape.path(in: $0) }
    }

    func path(in rect: CGRect) -> Path { pathBuilder(rect) }
}

struct BottomChrome: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            if model.player.current != nil {
                MiniPlayerView()
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                BottomNavigation(docked: true)
            } else {
                BottomNavigation(docked: false)
                    .padding(.bottom, 2)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: model.player.current?.id)
    }
}
