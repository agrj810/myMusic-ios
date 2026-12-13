import WidgetKit
import SwiftUI

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedPlayerSnapshot
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), snapshot: SharedPlayerSnapshot(title: "myMusic", artist: "正在播放"))
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(NowPlayingEntry(date: Date(), snapshot: SharedPlayerStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        let entry = NowPlayingEntry(date: Date(), snapshot: SharedPlayerStore.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30))))
    }
}

struct LibraryEntry: TimelineEntry {
    let date: Date
    let library: SharedLibrarySnapshot
    let player: SharedPlayerSnapshot
}

struct LibraryProvider: TimelineProvider {
    func placeholder(in context: Context) -> LibraryEntry {
        LibraryEntry(date: Date(), library: SharedLibrarySnapshot(), player: SharedPlayerSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (LibraryEntry) -> Void) {
        completion(LibraryEntry(date: Date(), library: SharedLibraryStore.load(), player: SharedPlayerStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LibraryEntry>) -> Void) {
        let entry = LibraryEntry(date: Date(), library: SharedLibraryStore.load(), player: SharedPlayerStore.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(60))))
    }
}

struct MyMusicWidget: Widget {
    let kind = "MyMusicNowPlaying"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
                .background(
                    LinearGradient(colors: [Color.black.opacity(0.92), Color(red: 0.18, green: 0.12, blue: 0.28)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
        }
        .configurationDisplayName("正在播放")
        .description("显示 myMusic 当前歌曲与歌词")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                cover
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.snapshot.title.isEmpty ? "myMusic" : entry.snapshot.title)
                        .font(.system(size: family == .systemSmall ? 12 : 15, weight: .semibold))
                        .lineLimit(1)
                    Text(entry.snapshot.artist.isEmpty ? "还没有播放" : entry.snapshot.artist)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            if family == .systemMedium {
                Text(entry.snapshot.lyric.isEmpty ? "打开 myMusic 开始播放" : entry.snapshot.lyric)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack {
                Image(systemName: entry.snapshot.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 10))
                Text(entry.snapshot.isPlaying ? "正在播放" : "已暂停")
                    .font(.system(size: 9))
                Spacer()
                if entry.snapshot.duration > 0 {
                    Text(time(entry.snapshot.position) + " / " + time(entry.snapshot.duration))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .foregroundStyle(.white.opacity(0.65))
        }
    }

    private var cover: some View {
        Group {
            if let url = URL(string: entry.snapshot.coverURL) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.white.opacity(0.12)
                }
            } else {
                Color.white.opacity(0.12)
            }
        }
        .frame(width: family == .systemSmall ? 34 : 42,
               height: family == .systemSmall ? 34 : 42)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func time(_ value: Double) -> String {
        let seconds = max(0, Int(value))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct MyMusicLyricsWidget: Widget {
    let kind = "MyMusicLyrics"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowPlayingProvider()) { entry in
            LyricsWidgetView(entry: entry)
                .background(
                    LinearGradient(colors: [Color.black.opacity(0.94), Color(red: 0.10, green: 0.16, blue: 0.24)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .widgetURL(URL(string: "mymusic://player"))
        }
        .configurationDisplayName("歌词")
        .description("在桌面显示当前歌词与播放进度")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct LyricsWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                cover
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.snapshot.title.isEmpty ? "myMusic" : entry.snapshot.title)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(entry.snapshot.artist.isEmpty ? "还没有播放" : entry.snapshot.artist)
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                Spacer()
                Image(systemName: entry.snapshot.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 12)).foregroundStyle(.pink)
            }
            Text(entry.snapshot.lyric.isEmpty ? "打开 myMusic 播放歌曲后显示歌词" : entry.snapshot.lyric)
                .font(.system(size: family == .systemLarge ? 22 : 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(family == .systemLarge ? 4 : 2)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if entry.snapshot.duration > 0 {
                ProgressView(value: min(1, max(0, entry.snapshot.position / entry.snapshot.duration)))
                    .tint(.pink)
            }
        }
    }

    private var cover: some View {
        Group {
            if let url = URL(string: entry.snapshot.coverURL) {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.12) }
            } else { Color.white.opacity(0.12) }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct MyMusicRecentWidget: Widget {
    let kind = "MyMusicRecent"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LibraryProvider()) { entry in
            RecentWidgetView(entry: entry)
                .background(Color.black.opacity(0.92))
                .widgetURL(URL(string: "mymusic://recent"))
        }
        .configurationDisplayName("最近播放")
        .description("最近听过的歌曲")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct RecentWidgetView: View {
    let entry: LibraryEntry
    @Environment(\.widgetFamily) private var family

    private var songs: [SharedSongSummary] {
        Array(entry.library.recent.prefix(family == .systemLarge ? 5 : 3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header("最近播放", icon: "clock.arrow.circlepath")
            if songs.isEmpty {
                Text("播放几首歌后会出现在这里").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            } else {
                ForEach(songs) { song in
                    HStack(spacing: 7) {
                        cover(song.cover, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            Text(song.artist).font(.system(size: 9)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct MyMusicChartsWidget: Widget {
    let kind = "MyMusicCharts"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LibraryProvider()) { entry in
            ChartsWidgetView(entry: entry)
                .background(Color.black.opacity(0.92))
                .widgetURL(URL(string: "mymusic://charts"))
        }
        .configurationDisplayName("榜单")
        .description("快速打开 myMusic 榜单")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ChartsWidgetView: View {
    let entry: LibraryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header("榜单", icon: "chart.line.uptrend.xyaxis")
            if entry.library.charts.isEmpty {
                Text("打开 App 刷新榜单").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            } else {
                ForEach(Array(entry.library.charts.prefix(family == .systemMedium ? 3 : 2))) { chart in
                    HStack(spacing: 7) {
                        cover(chart.cover, size: 24)
                        Text(chart.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
            Text("点击打开榜单").font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
        }
    }
}

struct MyMusicPlaylistsWidget: Widget {
    let kind = "MyMusicPlaylists"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LibraryProvider()) { entry in
            PlaylistsWidgetView(entry: entry)
                .background(Color.black.opacity(0.92))
                .widgetURL(URL(string: "mymusic://playlists"))
        }
        .configurationDisplayName("我的歌单")
        .description("喜欢、下载与自建歌单数量")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct PlaylistsWidgetView: View {
    let entry: LibraryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header("我的音乐", icon: "music.note.list")
            HStack(spacing: 10) {
                count(entry.library.favoriteCount, "喜欢")
                count(entry.library.downloadCount, "下载")
                count(entry.library.playlistCount, "歌单")
            }
            if family == .systemMedium, let first = entry.library.playlists.first {
                HStack(spacing: 7) {
                    cover(first.cover, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(first.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        Text("\(first.count) 首").font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func count(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(value)").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
            Text(label).font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
        }
    }
}

struct MyMusicQuickListenWidget: Widget {
    let kind = "MyMusicQuickListen"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LibraryProvider()) { entry in
            QuickListenWidgetView(entry: entry)
                .background(
                    LinearGradient(colors: [Color(red: 0.30, green: 0.10, blue: 0.28), Color.black.opacity(0.94)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .widgetURL(URL(string: "mymusic://random"))
        }
        .configurationDisplayName("随便听听")
        .description("从喜欢、最近播放和下载里随机播放")
        .supportedFamilies([.systemSmall])
    }
}

struct QuickListenWidgetView: View {
    let entry: LibraryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: "shuffle").font(.system(size: 18, weight: .bold)).foregroundStyle(.pink)
            Text("随便听听").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            Text(entry.player.title.isEmpty ? "从你的音乐里随机挑一首" : "上次：\(entry.player.title)")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            Spacer(minLength: 0)
            Text("点击播放").font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
        }
    }
}

private func header(_ title: String, icon: String) -> some View {
    HStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(.pink)
        Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
        Spacer(minLength: 0)
    }
}

private func cover(_ urlString: String, size: CGFloat) -> some View {
    Group {
        if let url = URL(string: urlString) {
            AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.12) }
        } else {
            Color.white.opacity(0.12)
        }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
}

@available(iOSApplicationExtension 16.1, *)
struct MyMusicLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MyMusicActivityAttributes.self) { context in
            HStack(spacing: 10) {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(.pink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(context.state.lyric.isEmpty ? context.state.artist : context.state.lyric)
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .activityBackgroundTint(Color.black.opacity(0.82))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill").foregroundStyle(.pink)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 1) {
                        Text(context.state.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(context.state.artist).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.lyric.isEmpty ? "myMusic" : context.state.lyric)
                        .font(.system(size: 11)).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "music.note").foregroundStyle(.pink)
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
            } minimal: {
                Image(systemName: "music.note").foregroundStyle(.pink)
            }
        }
    }
}

@main
struct MyMusicWidgetBundle: WidgetBundle {
    var body: some Widget {
        MyMusicWidget()
        MyMusicLyricsWidget()
        MyMusicRecentWidget()
        MyMusicChartsWidget()
        MyMusicPlaylistsWidget()
        MyMusicQuickListenWidget()
        if #available(iOSApplicationExtension 16.1, *) {
            MyMusicLiveActivityWidget()
        }
    }
}
