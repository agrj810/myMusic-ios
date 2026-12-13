import Foundation
import AVFoundation

enum KaraokeDuetPart: String, CaseIterable, Identifiable {
    case all = "全曲"
    case first = "男声"
    case second = "女声"

    var id: String { rawValue }
}

/// K 歌偏好：存在 UserDefaults，录制页与设置页共享。
enum KaraokePreferences {
    private static let duetKey = "myMusic.karaoke.duet"
    private static let gainKey = "myMusic.karaoke.micGain"
    private static let reverbKey = "myMusic.karaoke.reverb"
    private static let separatorKey = "myMusic.karaoke.centerChannel"

    static var duet: KaraokeDuetPart {
        get { KaraokeDuetPart(rawValue: UserDefaults.standard.string(forKey: duetKey) ?? "") ?? .all }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: duetKey) }
    }

    static var micGainDB: Double {
        get {
            if UserDefaults.standard.object(forKey: gainKey) == nil { return 0 }
            return UserDefaults.standard.double(forKey: gainKey)
        }
        set { UserDefaults.standard.set(min(12, max(-12, newValue)), forKey: gainKey) }
    }

    static var reverbWet: Double {
        get {
            if UserDefaults.standard.object(forKey: reverbKey) == nil { return 45 }
            return UserDefaults.standard.double(forKey: reverbKey)
        }
        set { UserDefaults.standard.set(min(100, max(0, newValue)), forKey: reverbKey) }
    }

    static var centerChannelEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: separatorKey) }
        set { UserDefaults.standard.set(newValue, forKey: separatorKey) }
    }
}

enum KaraokeVoice {
    /// 从歌词行首识别对唱声部，返回清理后的正文。
    static func parse(_ text: String) -> (part: KaraokeDuetPart?, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let patterns: [(String, KaraokeDuetPart)] = [
            ("[男]", .first), ("【男】", .first), ("(男)", .first), ("（男）", .first), ("[M]", .first),
            ("[女]", .second), ("【女】", .second), ("(女)", .second), ("（女）", .second), ("[F]", .second),
            ("[合]", .all), ("【合】", .all), ("(合)", .all), ("（合）", .all)
        ]
        for (prefix, part) in patterns where trimmed.hasPrefix(prefix) {
            return (part, String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
        }
        return (nil, trimmed)
    }

    static func containsDuet(_ lines: [LyricLine]) -> Bool {
        lines.contains { parse($0.text).part != nil }
    }
}
