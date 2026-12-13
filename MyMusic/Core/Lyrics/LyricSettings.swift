import SwiftUI

enum LyricAnimationStyle: String, CaseIterable, Codable, Identifiable {
    case classic = "经典"
    case rush = "Rush"
    case amll = "AMLL"
    case aurora = "虹光"
    case hz52 = "52Hz"
    case shimmer = "波光"
    case vinyl = "黑胶"
    case miside = "MiSide"
    case cinerama = "巨幕"
    case stardrift = "星潮"
    case jump = "跳一跳"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .classic: return "逐行高亮与柔和辉光，接近上游默认"
        case .rush: return "逐字推进，整行轻微放大"
        case .amll: return "单词胶囊背景，Apple Music 风格"
        case .aurora: return "彩色极光在文字后方流动"
        case .hz52: return "同心圆环脉冲，孤独的频率"
        case .shimmer: return "金属高光从左到右扫过"
        case .vinyl: return "旋转黑胶与暖色灯光"
        case .miside: return "故障错位与像素抖动"
        case .cinerama: return "宽银幕字距与横向光带"
        case .stardrift: return "星尘粒子随节拍漂移"
        case .jump: return "逐字弹跳，活泼的卡拉 OK 感"
        }
    }
}

enum LyricSubline: String, CaseIterable, Codable, Identifiable {
    case translation = "翻译"
    case romanization = "罗马音"
    case both = "翻译 + 罗马音"
    case none = "关闭"

    var id: String { rawValue }
}

enum LyricFontDesign: String, CaseIterable, Codable, Identifiable {
    case system = "系统"
    case rounded = "圆体"
    case serif = "衬线"
    case monospaced = "等宽"

    var id: String { rawValue }
    var design: Font.Design {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

enum LyricAlignment: String, CaseIterable, Codable, Identifiable {
    case leading = "左对齐"
    case center = "居中"
    case trailing = "右对齐"

    var id: String { rawValue }
    var horizontal: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
    var frame: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

struct LyricSettings: Codable, Equatable {
    var style: LyricAnimationStyle = .classic
    var animated = true
    var traditional = false
    var subline: LyricSubline = .translation
    var fontScale: Double = 1
    var offsetMS: Int = 0
    var showTranslationInPreview = true
    var showSpectrum = false
    var showBeatPulse = true
    var strokeWidth: Double = 0
    var shadowRadius: Double = 8
    var alignment: LyricAlignment = .leading
    var dualLine = false
    var fontDesign: LyricFontDesign = .system

    private enum CodingKeys: String, CodingKey {
        case style, animated, traditional, subline, fontScale, offsetMS, showTranslationInPreview
        case showSpectrum, showBeatPulse, strokeWidth, shadowRadius, alignment, dualLine, fontDesign
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(LyricAnimationStyle.self, forKey: .style)) ?? .classic
        animated = (try? c.decode(Bool.self, forKey: .animated)) ?? true
        traditional = (try? c.decode(Bool.self, forKey: .traditional)) ?? false
        subline = (try? c.decode(LyricSubline.self, forKey: .subline)) ?? .translation
        fontScale = (try? c.decode(Double.self, forKey: .fontScale)) ?? 1
        offsetMS = (try? c.decode(Int.self, forKey: .offsetMS)) ?? 0
        showTranslationInPreview = (try? c.decode(Bool.self, forKey: .showTranslationInPreview)) ?? true
        showSpectrum = (try? c.decode(Bool.self, forKey: .showSpectrum)) ?? false
        showBeatPulse = (try? c.decode(Bool.self, forKey: .showBeatPulse)) ?? true
        strokeWidth = (try? c.decode(Double.self, forKey: .strokeWidth)) ?? 0
        shadowRadius = (try? c.decode(Double.self, forKey: .shadowRadius)) ?? 8
        alignment = (try? c.decode(LyricAlignment.self, forKey: .alignment)) ?? .leading
        dualLine = (try? c.decode(Bool.self, forKey: .dualLine)) ?? false
        fontDesign = (try? c.decode(LyricFontDesign.self, forKey: .fontDesign)) ?? .system
    }
}

@MainActor
final class LyricSettingsStore: ObservableObject {
    static let shared = LyricSettingsStore()
    @Published var value: LyricSettings {
        didSet { persist() }
    }

    private let key = "myMusic.lyricSettings.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(LyricSettings.self, from: data) {
            value = decoded
        } else {
            value = LyricSettings()
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func update(_ mutate: (inout LyricSettings) -> Void) {
        var copy = value
        mutate(&copy)
        value = copy
    }
}
