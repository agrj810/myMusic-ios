import SwiftUI

// MARK: - 播放页

struct PlayerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var chrome = true
    @State private var showLyrics = false
    @State private var showKaraoke = false
    @State private var seekDrag: Double?
    @State private var hideItem: DispatchWorkItem?

    private var player: AudioPlayer { model.player }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                CoverGlowBackground(cover: player.current?.cover)
                if let song = player.current {
                    VStack(spacing: 0) {
                        topBar(song: song)
                        Spacer(minLength: 8)
                        cover(song: song, width: min(geo.size.width - 84, geo.size.height * 0.38, 336))
                        metadata(song: song)
                        Spacer(minLength: 10)
                        bottom(song: song)
                    }
                    .padding(.bottom, 8)
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "music.note")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(.white.opacity(0.7))
                        Text("还没有在播放")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("从榜单、歌单或搜索结果开始，播放器会一直留在这里。")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 44)
                        Button("返回") { model.showPlayer = false }
                            .foregroundStyle(theme.palette.accent)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .statusBarHidden(true)
        .contentShape(Rectangle())
        .onTapGesture { toggleChrome() }
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    if value.translation.height > 96 { model.showPlayer = false }
                    else if value.translation.height < -96 { showLyrics = true }
                }
        )
        .task { scheduleHide() }
        .onChange(of: player.isPlaying) { _ in scheduleHide() }
        .onDisappear { hideItem?.cancel() }
        .fullScreenCover(isPresented: $showLyrics) {
            LyricsFullView()
                .environmentObject(model)
                .environment(\.appTheme, model.playerTheme)
        }
        .fullScreenCover(isPresented: $showKaraoke) {
            KaraokeView()
                .environmentObject(model)
                .environment(\.appTheme, model.playerTheme)
        }
        .sheet(isPresented: $model.showQueue) {
            QueueSheet()
                .environmentObject(model)
                .environment(\.appTheme, model.playerTheme)
        }
    }

    // MARK: - 顶栏

    private func topBar(song: Song) -> some View {
        HStack(spacing: 4) {
            Button {
                model.showPlayer = false
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 1) {
                Text("正在播放")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text(SourceCatalog.name(song.source))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }

            Spacer()

            Menu {
                Button {
                    model.toggleLike(song)
                } label: {
                    Label(model.library.isLiked(song) ? "取消喜欢" : "喜欢", systemImage: "heart")
                }
                Button {
                    model.pendingAddSong = song
                } label: { Label("加入歌单", systemImage: "text.badge.plus") }
                Button {
                    model.library.download(song)
                    model.showToast("已开始下载")
                } label: { Label("下载到本机", systemImage: "arrow.down.circle") }
                Button {
                    showKaraoke = true
                } label: { Label("K 歌", systemImage: "mic.fill") }
                Menu {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { value in
                        Button {
                            player.setPlaybackRate(Float(value))
                        } label: {
                            Label(speedLabel(value),
                                  systemImage: abs(Double(player.playbackRate) - value) < 0.001 ? "checkmark" : "speedometer")
                        }
                    }
                } label: {
                    Label("倍速 · \(player.playbackRateLabel)", systemImage: "speedometer")
                }
                Menu {
                    Button("关闭定时") { player.setSleepTimer(minutes: nil) }
                    Button("15 分钟") { player.setSleepTimer(minutes: 15) }
                    Button("30 分钟") { player.setSleepTimer(minutes: 30) }
                    Button("45 分钟") { player.setSleepTimer(minutes: 45) }
                    Button("60 分钟") { player.setSleepTimer(minutes: 60) }
                    Button("90 分钟") { player.setSleepTimer(minutes: 90) }
                } label: {
                    Label(player.sleepTimerEnd == nil ? "定时关闭" : "定时关闭 · \(player.sleepTimerRemainingText)",
                          systemImage: "moon.zzz")
                }
                ShareLink(item: "\(song.name) — \(song.artist)") {
                    Label("分享歌曲", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .opacity(chrome ? 1 : 0)
    }

    // MARK: - 封面

    private func speedLabel(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        if text.hasSuffix("0") { text.removeLast() }
        return text + "×"
    }

    private func cover(song: Song, width: CGFloat) -> some View {
        RemoteImage(url: song.cover)
            .frame(width: width, height: width)
            .clipShape(CookieShape(petals: model.settings.coverPetals, amplitude: 0.068, rotation: .degrees(-8)))
            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        if value.translation.width < -60 {
                            player.next()
                        } else if value.translation.width > 60 {
                            player.previous()
                        } else if value.translation.height < -60 {
                            showLyrics = true
                        } else if value.translation.height > 60 {
                            model.showPlayer = false
                        }
                    }
            )
            .onLongPressGesture(minimumDuration: 0.5) { model.showQueue = true }
            .padding(.bottom, 26)
    }

    // MARK: - 标题 / 歌词预览

    private func metadata(song: Song) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(song.name)
                .font(.system(size: 29, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(song.artist)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.palette.accent)
                .lineLimit(1)
                .padding(.top, 3)
            if !player.playbackFormat.isEmpty {
                Text(player.playbackFormat)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .padding(.top, 2)
            }

            Button {
                showLyrics = true
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    Text(currentLyric)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(nextLyric)
                        .font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.42))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 20)
        }
        .padding(.horizontal, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var currentLyric: String {
        if player.lyrics.isEmpty { return player.isLoading ? "正在加载…" : "暂无歌词" }
        return player.lyrics.line(at: player.activeLyricIndex)?.text ?? ""
    }

    private var nextLyric: String {
        guard !player.lyrics.isEmpty else { return "" }
        return player.lyrics.line(at: player.activeLyricIndex + 1)?.text ?? ""
    }

    // MARK: - 底部

    private func bottom(song: Song) -> some View {
        VStack(spacing: 16) {
            PlayerProgressBar(player: player, seekDrag: $seekDrag)
            if chrome {
                HStack(spacing: 46) {
                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                    }
                    .buttonStyle(.plain)

                    Button { player.togglePlay() } label: {
                        ZStack {
                            Circle().fill(.white)
                            if player.isLoading {
                                ProgressView().tint(Color(hex: 0x0B1512))
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 27, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0x0B1512))
                            }
                        }
                        .frame(width: 72, height: 72)
                    }
                    .buttonStyle(.plain)

                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 44) {
                    Button { model.showQueue = true } label: {
                        Image(systemName: "list.bullet")
                    }
                    Button { showLyrics = true } label: {
                        Image(systemName: "quote.bubble")
                    }
                    Button {
                        model.toggleLike(song)
                    } label: {
                        Image(systemName: model.library.isLiked(song) ? "heart.fill" : "heart")
                            .foregroundStyle(model.library.isLiked(song) ? theme.palette.accent : .white.opacity(0.9))
                    }
                    Button {
                        player.repeatMode = nextRepeatMode
                        model.showToast(player.repeatMode.label)
                    } label: {
                        Image(systemName: player.repeatMode.icon)
                    }
                }
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.bottom, 12)
            } else {
                Color.clear.frame(height: 92)
            }
        }
        .animation(.easeOut(duration: 0.22), value: chrome)
    }

    private var nextRepeatMode: AudioPlayer.RepeatMode {
        switch player.repeatMode {
        case .sequence: return .repeatOne
        case .repeatOne: return .shuffle
        case .shuffle: return .sequence
        }
    }

    // MARK: - Chrome

    private func toggleChrome() {
        withAnimation(.easeOut(duration: 0.2)) { chrome.toggle() }
        if chrome { scheduleHide() } else { hideItem?.cancel() }
    }

    private func scheduleHide() {
        hideItem?.cancel()
        guard player.isPlaying else {
            chrome = true
            return
        }
        let item = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.4)) { chrome = false }
        }
        hideItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
    }
}

/// 进度条单独成视图：播放时 position 每 0.25s 变一次，如果直接在
/// PlayerView.body 里读，整页（封面、模糊背景、按钮）都会跟着重算。
private struct PlayerProgressBar: View {
    @ObservedObject var player: AudioPlayer
    @Binding var seekDrag: Double?
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { proxy in
                let value = seekDrag.map { max(0, min(1, $0 / max(player.duration, 1))) } ?? player.progress
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule()
                        .fill(theme.palette.accent)
                        .frame(width: proxy.size.width * CGFloat(value))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            guard player.duration > 0 else { return }
                            seekDrag = Double(max(0, min(1, gesture.location.x / proxy.size.width))) * player.duration
                        }
                        .onEnded { _ in
                            if let target = seekDrag { player.seek(to: target) }
                            seekDrag = nil
                        }
                )
            }
            .frame(height: 5)

            HStack {
                Text(Int(seekDrag ?? player.position).secondsMMSS)
                Spacer()
                Text(Int(max(0, player.duration - (seekDrag ?? player.position))).secondsMMSS)
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 4)
    }
}

// MARK: - 全屏歌词

struct LegacyLyricsFullView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var player: AudioPlayer { model.player }
    @State private var lyricsAnimated = true

    var body: some View {
        ZStack {
            CoverGlowBackground(cover: player.current?.cover, darken: 0.55)
            VStack(spacing: 0) {
                header
                if player.lyrics.isEmpty {
                    Spacer()
                    EmptyStateView(icon: "quote.bubble", title: "没有歌词", message: "这首歌暂时没有拿到时间轴歌词")
                        .foregroundStyle(.white)
                    Spacer()
                } else {
                    lyricsScroll
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .statusBarHidden(true)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)

            RemoteImage(url: player.current?.cover)
                .frame(width: 38, height: 38)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.name ?? "正在播放")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.current?.artist ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.accent)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                lyricsAnimated.toggle()
                model.showToast(lyricsAnimated ? "歌词动效已开启" : "歌词动效已关闭")
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.palette.accent)
                    .frame(width: 38, height: 38)
                    .overlay(Circle().stroke(theme.palette.accent.opacity(0.7), lineWidth: 1.2))
            }
            .buttonStyle(.plain)
            if let song = player.current {
                Button {
                    model.toggleLike(song)
                } label: {
                    Image(systemName: model.library.isLiked(song) ? "heart.fill" : "heart")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 38)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var lyricsScroll: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(player.lyrics.lines) { line in
                        lyricLine(line)
                            .id(line.id)
                    }
                    Color.clear.frame(height: 120)
                }
                .padding(.horizontal, 24)
                .padding(.top, 34)
            }
            .onAppear {
                proxy.scrollTo(player.activeLyricIndex, anchor: .center)
            }
            .onChange(of: player.activeLyricIndex) { index in
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    private func lyricLine(_ line: LyricLine) -> some View {
        let active = line.id == player.activeLyricIndex
        let distance = abs(line.id - player.activeLyricIndex)
        return Button {
            player.seek(to: line.time)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(line.text)
                    .font(.system(size: active ? 25 : 19, weight: active ? .semibold : .regular))
                    .foregroundStyle(
                        active
                        ? AnyShapeStyle(LinearGradient(colors: [theme.palette.accent, .white, theme.palette.accent],
                                                      startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(.white.opacity(max(0.2, 0.72 - Double(distance) * 0.07)))
                    )
                    .shadow(color: active && lyricsAnimated ? theme.palette.accent.opacity(0.45) : .clear,
                            radius: active && lyricsAnimated ? 14 : 0)
                    .scaleEffect(active && lyricsAnimated ? 1.015 : 1)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true), value: lyricsAnimated)
                if let translation = line.translation, !translation.isEmpty {
                    Text(translation)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(active ? 0.72 : 0.3))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 播放队列

struct QueueSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var player: AudioPlayer { model.player }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(.white.opacity(0.3))
                .frame(width: 40, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("播放队列").font(.system(size: 26, weight: .bold))
                    Text("\(player.queue.count) 首 · 正在播放第 \(min(player.queue.count, player.index + 1)) 首")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            HStack(spacing: 8) {
                queueModeChip("随机", mode: .shuffle, icon: "shuffle")
                queueModeChip("顺序播放", mode: .sequence, icon: "repeat")
                queueModeChip("单曲循环", mode: .repeatOne, icon: "repeat.1")
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 6) {
                    ForEach(player.queue.indices, id: \.self) { index in
                        let song = player.queue[index]
                        Button {
                            player.select(index: index)
                        } label: {
                            HStack(spacing: 12) {
                                RemoteImage(url: song.cover)
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(index == player.index ? theme.palette.accent : theme.palette.onSurface)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.system(size: 12))
                                        .foregroundStyle(theme.palette.onSurfaceVariant)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if index == player.index {
                                    PlayingBars(active: player.isPlaying, color: theme.palette.accent)
                                } else {
                                    Text(song.durationText)
                                        .font(.system(size: 11))
                                        .monospacedDigit()
                                        .foregroundStyle(theme.palette.onSurfaceVariant)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(index == player.index ? theme.palette.primaryContainer.opacity(0.45) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                player.playNext(song)
                            } label: { Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") }
                            Button {
                                player.moveInQueue(song, by: -1)
                            } label: { Label("上移一位", systemImage: "arrow.up") }
                            Button {
                                player.moveInQueue(song, by: 1)
                            } label: { Label("下移一位", systemImage: "arrow.down") }
                            Button(role: .destructive) {
                                player.removeFromQueue(song)
                            } label: { Label("从队列移除", systemImage: "trash") }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 30)
            }
        }
        .background(theme.palette.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
    }

    private func queueModeChip(_ title: String, mode: AudioPlayer.RepeatMode, icon: String) -> some View {
        Button {
            player.repeatMode = mode
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(player.repeatMode == mode ? theme.palette.onPrimary : theme.palette.onSurfaceVariant)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                Capsule().fill(player.repeatMode == mode ? theme.palette.primary : theme.palette.surfaceContainerHigh)
            )
        }
        .buttonStyle(.plain)
    }
}
