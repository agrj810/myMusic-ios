import SwiftUI

struct ChartsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var featured: PlaylistItem?
    @State private var featuredSongs: [Song] = []
    @State private var loadingFeatured = false

    private var carousel: [PlaylistItem] { Array(model.charts.prefix(6)) }
    private var moreCharts: [PlaylistItem] { Array(model.charts.dropFirst(4)) }
    private var previewSongs: [Song] { Array(featuredSongs.dropFirst().prefix(7)) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageHeader(title: "榜单", subtitle: model.chartsUpdated) {
                    HStack(spacing: 2) {
                        CircleIconButton(icon: "checklist") {
                            if let chart = featured ?? model.charts.first {
                                model.push(.chart(chart))
                            } else {
                                model.showToast("榜单还在加载")
                            }
                        }
                        CircleIconButton(icon: "arrow.clockwise") {
                            model.refreshCharts()
                        }
                    }
                }
                .padding(.top, 4)

                SourceChips(scope: .charts)
                    .padding(.top, 14)

                chartCarousel
                    .padding(.top, 16)

                featuredSection
                    .padding(.top, 22)

                if !moreCharts.isEmpty {
                    SectionHeader("更多榜单")
                        .padding(.horizontal, 20)
                        .padding(.top, 26)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(moreCharts.prefix(10)) { chart in
                                MiniChartCard(chart: chart) {
                                    model.push(.chart(chart))
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.top, 12)
                }

                Button {
                    if let chart = featured ?? model.charts.first {
                        model.push(.chart(chart))
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("查看完整榜单")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.palette.primary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .background(theme.palette.surface)
        .task(id: model.charts.first?.id) {
            await loadFeatured()
        }
        .onChange(of: model.sourceID) { _ in
            featured = nil
            featuredSongs = []
        }
    }

    // MARK: - 轮播

    private var chartCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(carousel) { chart in
                    ChartCarouselCard(chart: chart) {
                        model.push(.chart(chart))
                    } onPlay: {
                        playChart(chart)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: - 飙升榜预览

    @ViewBuilder
    private var featuredSection: some View {
        if let chart = featured {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(chart.name)
                        .font(.system(size: 18, weight: .semibold))
                    Spacer()
                    PlayAllChip(title: "播放全部") {
                        model.playAll(featuredSongs)
                    }
                }
                .padding(.horizontal, 20)

                if loadingFeatured {
                    LoadingRow()
                } else if featuredSongs.isEmpty {
                    EmptyStateView(icon: "music.note", title: "暂时没有拿到榜单内容", message: "下拉刷新或稍后再试")
                } else {
                    VStack(spacing: 8) {
                        if let first = featuredSongs.first {
                            HeroSongCard(song: first, chart: chart, cover: first.cover.isEmpty ? chart.cover : first.cover) {
                                model.play(featuredSongs, startAt: 0)
                            }
                        }
                        ForEach(previewSongs.indices, id: \.self) { offset in
                            SongRow(song: previewSongs[offset], index: offset + 2) {
                                model.play(featuredSongs, startAt: offset + 1)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        } else if model.chartsLoading {
            LoadingRow().padding(.top, 10)
        }
    }

    @MainActor
    private func loadFeatured() async {
        guard let chart = model.charts.first else { return }
        featured = chart
        loadingFeatured = true
        defer { loadingFeatured = false }
        featuredSongs = (try? await model.chartSongs(for: chart)) ?? []
    }

    @MainActor
    private func playChart(_ chart: PlaylistItem) {
        Task {
            if let songs = try? await model.chartSongs(for: chart), !songs.isEmpty {
                model.playAll(songs)
            } else {
                model.showToast("榜单内容加载失败")
            }
        }
    }
}

// MARK: - 轮播大卡

struct ChartCarouselCard: View {
    let chart: PlaylistItem
    var onOpen: () -> Void
    var onPlay: () -> Void
    @Environment(\.appTheme) private var theme
    private let cardWidth: CGFloat = 172
    private let cardHeight: CGFloat = 212

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: chart.cover)
                .frame(width: cardWidth, height: cardHeight)
            LinearGradient(
                colors: [.clear, .black.opacity(0.05), .black.opacity(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(chart.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(chart.updateFrequency.isEmpty ? "刚刚更新" : chart.updateFrequency)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(12)
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            Button(action: onPlay) {
                ZStack {
                    Circle().fill(Color.black.opacity(0.42))
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .padding(12)
        }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onTapGesture(perform: onOpen)
    }
}

struct MiniChartCard: View {
    let chart: PlaylistItem
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: chart.cover)
                    .frame(width: 116, height: 142)
                LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
                Text(chart.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(10)
            }
            .frame(width: 116, height: 142)
            .clipShape(ArchShape(bottomCorner: 18))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 榜首大卡

struct HeroSongCard: View {
    let song: Song
    let chart: PlaylistItem
    let cover: String
    var onPlay: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(theme.palette.primaryContainer.opacity(0.52))
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("NO.")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(theme.palette.onPrimaryContainer.opacity(0.7))
                    Text("1")
                        .font(.system(size: 38, weight: .bold))
                        .foregroundStyle(theme.palette.onPrimaryContainer)
                        .monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.name)
                        .font(.system(size: 19, weight: .bold))
                        .lineLimit(1)
                    Text(song.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(1)
                    Button(action: onPlay) {
                        ZStack {
                            Circle().fill(theme.palette.primary)
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(theme.palette.onPrimary)
                        }
                        .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                Spacer(minLength: 4)
                RemoteImage(url: cover)
                    .frame(width: 112, height: 112)
                    .clipShape(CookieShape(petals: 9))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            }
            .padding(16)
        }
        .frame(height: 152)
    }
}
