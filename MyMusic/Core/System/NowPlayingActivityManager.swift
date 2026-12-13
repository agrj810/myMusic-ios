import Foundation
import ActivityKit
import WidgetKit

/// 把当前播放状态同步给 WidgetKit 与 Live Activity / 灵动岛。
@MainActor
final class NowPlayingActivityManager {
    static let shared = NowPlayingActivityManager()
    private weak var player: AudioPlayer?
    private var timer: Timer?
    private var lastWidgetReload = Date.distantPast
    private var lastWidgetSongID: String?
    private var lastWidgetPlaying: Bool?
    private var activity: Any?

    func attach(_ player: AudioPlayer) {
        self.player = player
        publish()
        timer?.invalidate()
        // 2s 一次 ActivityKit 更新 + 10s 一次全量 Widget 刷新对老机器太重，
        // 播放时会把主线程和磁盘 I/O 一直占着；Live Activity 用 5s 足够。
        let timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.publish() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func publish() {
        guard let player, let song = player.current else { return }
        let lyric = player.lyrics.lines.indices.contains(player.activeLyricIndex)
            ? player.lyrics.lines[player.activeLyricIndex].text : ""
        let snapshot = SharedPlayerSnapshot(
            title: song.name, artist: song.artist, album: song.album,
            coverURL: song.cover, lyric: lyric,
            isPlaying: player.isPlaying, position: player.position,
            duration: player.duration, updatedAt: Date()
        )
        SharedPlayerStore.save(snapshot)
        // Widget 只在换歌/暂停恢复/超过 60s 时重载，避免 10s 一次的整组时间线刷新。
        let stateChanged = lastWidgetSongID != song.id || lastWidgetPlaying != snapshot.isPlaying
        if stateChanged || Date().timeIntervalSince(lastWidgetReload) >= 60 {
            lastWidgetReload = Date()
            lastWidgetSongID = song.id
            lastWidgetPlaying = snapshot.isPlaying
            WidgetCenter.shared.reloadAllTimelines()
        }
        updateLiveActivity(snapshot, songID: song.id)
    }

    private func updateLiveActivity(_ snapshot: SharedPlayerSnapshot, songID: String) {
        guard #available(iOS 16.1, *) else { return }
        let state = MyMusicActivityAttributes.ContentState(
            title: snapshot.title, artist: snapshot.artist, lyric: snapshot.lyric,
            isPlaying: snapshot.isPlaying, position: snapshot.position, duration: snapshot.duration
        )
        if let activity = activity as? Activity<MyMusicActivityAttributes> {
            Task { try? await activity.update(using: state) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = MyMusicActivityAttributes(songID: songID)
        if let started = try? Activity.request(attributes: attributes, contentState: state, pushType: nil) {
            activity = started
        }
    }

    func end() {
        guard #available(iOS 16.1, *) else { return }
        guard let activity = activity as? Activity<MyMusicActivityAttributes> else { return }
        Task { await activity.end(dismissalPolicy: .immediate) }
        self.activity = nil
    }
}
