import Foundation

/// 用平台返回的响度元数据算增益，不采样音频。
/// 网易云 / 酷狗 / QQ / 千千的原始字段由 Provider 写进 `Song.extra`，这里统一换算成 dB。
enum VolumeNormalization {
    static let targetLUFS: Float = -14
    static let maxBoostDB: Float = 6
    static let maxCutDB: Float = -20
    static let peakLimit: Float = 0.98

    static func gainDB(_ song: Song?) -> Float {
        guard let song else { return 0 }
        let extra = song.extra
        switch song.source {
        case "netease":
            let closedGain = extra.float("netease_closed_gain")
            let closed = (closedGain.map { abs($0) > 0.05 } ?? false)
            let gain = closed ? closedGain : extra.float("netease_gain")
            let peak = closed ? extra.float("netease_closed_peak") : extra.float("netease_peak")
            return effective(gain, peak: peak)
        case "kugou":
            let volume = extra.float("kugou_volume") ?? 0
            let boost = extra.float("kugou_volume_gain") ?? 0
            return effective(volume != 0 ? targetLUFS - volume + boost : boost,
                             peak: extra.float("kugou_volume_peak"))
        case "qq":
            return effective(extra.float("qq_gain"), peak: extra.float("qq_peak"))
        case "qianqian":
            let mean = extra.float("qianqian_mean_volume") ?? 0
            let gain = mean != 0 ? targetLUFS - mean : extra.float("qianqian_replay_gain")
            let maxDB = extra.float("qianqian_max_volume")
            let peak = (mean != 0 && maxDB != nil) ? Float(pow(10.0, Double(maxDB!) / 20.0)) : nil
            return effective(gain, peak: peak)
        default:
            if song.source.hasPrefix("subsonic") {
                return effective(extra.float("replay_gain"), peak: extra.float("replay_peak"))
            }
            return 0
        }
    }

    static func hasMetadata(_ song: Song?) -> Bool {
        guard let song else { return false }
        let extra = song.extra
        switch song.source {
        case "netease": return extra["netease_gain"] != nil || extra["netease_peak"] != nil
        case "kugou": return nonZero(extra, ["kugou_volume", "kugou_volume_gain", "kugou_volume_peak"])
        case "qq": return extra["qq_gain"] != nil || extra["qq_peak"] != nil
        case "qianqian":
            return nonZero(extra, ["qianqian_mean_volume", "qianqian_replay_gain", "qianqian_max_volume"])
        default:
            return song.source.hasPrefix("subsonic") &&
                (extra["replay_gain"] != nil || extra["replay_peak"] != nil)
        }
    }

    static func linearGain(_ song: Song?) -> Float {
        let db = gainDB(song)
        guard abs(db) > 0.05 else { return 1 }
        return Float(pow(10.0, Double(db) / 20.0))
    }

    private static func effective(_ gain: Float?, peak: Float?) -> Float {
        guard let gain, gain.isFinite else { return 0 }
        var value = min(max(gain, maxCutDB), maxBoostDB)
        if value > 0, let peak, peak.isFinite, peak > 0 {
            let allowed = Float(20 * log10(Double(peakLimit) / Double(peak)))
            if allowed < value { value = max(0, allowed) }
        }
        return abs(value) < 0.05 ? 0 : value
    }

    private static func nonZero(_ extra: [String: String], _ keys: [String]) -> Bool {
        keys.contains { (Float(extra[$0] ?? "") ?? 0) != 0 }
    }
}

private extension Dictionary where Key == String, Value == String {
    func float(_ key: String) -> Float? { self[key].flatMap { Float($0) } }
}
