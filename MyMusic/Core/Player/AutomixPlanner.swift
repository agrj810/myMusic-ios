import Foundation

/// 过渡计划：把「淡出淡入」按当前歌曲的节拍对齐。
///
/// 上游的 Automix 是双轨混音：下一首提前起播、两路音量交叉、按节拍对齐相位。
/// iOS 侧当前只有一个 AVPlayer，能做到的是「按 BPM 决定淡出起点与时长」，
/// 让切歌落在整拍上；真正的双轨混音仍在后面（这里不假装已经做到）。
struct AutomixPlan: Equatable {
    /// 淡出时长（秒），已对齐到整数拍。
    var fadeSeconds: Double
    /// 当前歌的估算 BPM；nil 表示本地还没分析出节拍，用默认时长。
    var bpm: Double?
    /// 淡出跨越的拍数；没有 BPM 时为 0。
    var beats: Int
    /// 是否真的做了节拍对齐（用于界面提示，不夸大）。
    var beatAligned: Bool { bpm != nil && beats > 0 }
}

enum AutomixPlanner {
    /// 把用户设定的过渡时长对齐到最近的整数拍。
    /// - Parameters:
    ///   - song: 当前播放的歌，用来查本地分析出的 BPM。
    ///   - target: 用户设定的过渡秒数（2–12）。
    ///   - aligned: 用户是否开启节拍对齐。
    static func plan(for song: Song?, target: Double, aligned: Bool) -> AutomixPlan {
        guard aligned, let song, let bpm = bpm(for: song), bpm >= 40, bpm <= 220 else {
            return AutomixPlan(fadeSeconds: target, bpm: nil, beats: 0)
        }
        let beat = 60.0 / bpm
        let beats = max(2, Int((target / beat).rounded()))
        let seconds = min(12, max(2, Double(beats) * beat))
        return AutomixPlan(fadeSeconds: seconds, bpm: bpm, beats: beats)
    }

    /// 本地歌取离线分析的 BPM；平台歌没有本地文件，返回 nil。
    static func bpm(for song: Song) -> Double? {
        guard song.isLocal else { return nil }
        guard let metrics = LocalAudioAnalyzer.cachedMetrics(for: song),
              metrics.completed, metrics.estimatedBPM > 0 else { return nil }
        return metrics.estimatedBPM
    }
}
