import SwiftUI
import UIKit

/// 品牌种子色，与 Android 版 `BrandSeed = Color(0xFF006B5F)` 一致。
enum Brand {
    static let seed = Color(hex: 0x006B5F)
    static let seedHex: UInt32 = 0x006B5F
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    func uiColor() -> UIColor { UIColor(self) }
}

/// Material 3 的一小组角色色。Android 版用 material-kolor 生成完整 scheme，
/// iOS 版用同一套“种子色 → 色相不变、明度分层”的规则近似，观感对齐截图。
struct M3Palette {
    var primary: Color
    var onPrimary: Color
    var primaryContainer: Color
    var onPrimaryContainer: Color
    var secondary: Color
    var secondaryContainer: Color
    var onSecondaryContainer: Color
    var surface: Color
    var surfaceContainerLowest: Color
    var surfaceContainerLow: Color
    var surfaceContainer: Color
    var surfaceContainerHigh: Color
    var surfaceContainerHighest: Color
    var onSurface: Color
    var onSurfaceVariant: Color
    var outline: Color
    var outlineVariant: Color
    var error: Color
    var onErrorContainer: Color
    var errorContainer: Color
    /// 播放页用的“封面取色”强调色（比 primary 鲜艳）。
    var accent: Color
}

struct AppTheme {
    var seed: Color
    var isDark: Bool
    /// 播放页固定深色、并用更鲜艳的取色。
    var vivid: Bool = false
    /// 系统“增强对比度”时提高前景/背景差。
    var contrast: Bool = false

    struct HSB {
        var h: CGFloat
        var s: CGFloat
        var b: CGFloat
    }

    private var hsb: HSB {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(seed).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.12 { s = 0.28 }
        return HSB(h: h, s: s, b: b)
    }

    private func tone(_ lightness: CGFloat, chroma: CGFloat = 1) -> Color {
        let base = hsb
        let saturation = min(1, base.s * chroma * (vivid ? 1.25 : 1))
        return Color(
            hue: Double(base.h),
            saturation: Double(max(0, min(1, saturation))),
            brightness: Double(max(0, min(1, lightness)))
        )
    }

    var palette: M3Palette {
        let dark = isDark
        let base = M3Palette(
            primary: dark ? tone(0.80, chroma: 0.42) : tone(0.38, chroma: 0.62),
            onPrimary: dark ? tone(0.12, chroma: 0.16) : Color(hex: 0xFFFFFF),
            primaryContainer: dark ? tone(0.30, chroma: 0.34) : tone(0.88, chroma: 0.30),
            onPrimaryContainer: dark ? tone(0.92, chroma: 0.18) : tone(0.22, chroma: 0.45),
            secondary: dark ? tone(0.78, chroma: 0.28) : tone(0.44, chroma: 0.38),
            secondaryContainer: dark ? tone(0.30, chroma: 0.20) : tone(0.92, chroma: 0.18),
            onSecondaryContainer: dark ? tone(0.92, chroma: 0.12) : tone(0.24, chroma: 0.30),
            surface: dark ? tone(0.10, chroma: 0.06) : tone(0.985, chroma: 0.04),
            surfaceContainerLowest: dark ? tone(0.06, chroma: 0.04) : Color(hex: 0xFFFFFF),
            surfaceContainerLow: dark ? tone(0.13, chroma: 0.07) : tone(0.972, chroma: 0.05),
            surfaceContainer: dark ? tone(0.16, chroma: 0.08) : tone(0.945, chroma: 0.06),
            surfaceContainerHigh: dark ? tone(0.20, chroma: 0.09) : tone(0.918, chroma: 0.07),
            surfaceContainerHighest: dark ? tone(0.24, chroma: 0.10) : tone(0.89, chroma: 0.07),
            onSurface: dark ? tone(0.93, chroma: 0.04) : tone(0.13, chroma: 0.10),
            onSurfaceVariant: dark ? tone(0.76, chroma: 0.08) : tone(0.38, chroma: 0.12),
            outline: dark ? tone(0.55, chroma: 0.10) : tone(0.55, chroma: 0.10),
            outlineVariant: dark ? tone(0.32, chroma: 0.08) : tone(0.80, chroma: 0.08),
            error: dark ? Color(hex: 0xFFB4AB) : Color(hex: 0xBA1A1A),
            onErrorContainer: dark ? Color(hex: 0xFFDAD6) : Color(hex: 0x410002),
            errorContainer: dark ? Color(hex: 0x93000A) : Color(hex: 0xFFDAD6),
            accent: dark ? tone(0.82, chroma: 0.50) : tone(0.42, chroma: 0.60)
        )
        guard contrast else { return base }
        var high = base
        high.onSurface = dark ? Color(hex: 0xFFFFFF) : Color(hex: 0x050505)
        high.onSurfaceVariant = dark ? tone(0.88, chroma: 0.04) : tone(0.24, chroma: 0.08)
        high.surface = dark ? Color(hex: 0x050505) : Color(hex: 0xFFFFFF)
        high.surfaceContainerLow = dark ? Color(hex: 0x111111) : Color(hex: 0xF7F7F7)
        high.outline = dark ? Color(hex: 0xD0D0D0) : Color(hex: 0x3A3A3A)
        high.outlineVariant = dark ? Color(hex: 0x9A9A9A) : Color(hex: 0x6A6A6A)
        return high
    }
}

private struct AppThemeKey: EnvironmentKey {
    static let defaultValue = AppTheme(seed: Brand.seed, isDark: false)
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}

// MARK: - 从封面取主色

enum ColorExtractor {
    /// 缩小到 32×32，挑出饱和度与亮度综合得分最高的一批像素取平均，
    /// 结果再过一遍 HSB 下限，避免深色封面把界面拖成一片黑。
    static func dominantColor(from image: UIImage) -> Color? {
        guard let cg = image.cgImage else { return nil }
        let side = 32
        var raw = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &raw,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        var candidates: [(score: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat)] = []
        for i in stride(from: 0, to: raw.count, by: 4) {
            let r = CGFloat(raw[i]) / 255
            let g = CGFloat(raw[i + 1]) / 255
            let b = CGFloat(raw[i + 2]) / 255
            let a = CGFloat(raw[i + 3]) / 255
            guard a > 0.3 else { continue }
            let maxV = max(r, g, b), minV = min(r, g, b)
            let sat = maxV > 0 ? (maxV - minV) / maxV : 0
            let bright = maxV
            // 排除接近纯黑 / 纯白、以及几乎无彩度的像素
            guard bright > 0.12, bright < 0.97, sat > 0.12 else { continue }
            candidates.append((sat * (0.45 + bright), r, g, b))
        }
        guard !candidates.isEmpty else { return nil }
        candidates.sort { $0.score > $1.score }
        let top = candidates.prefix(max(6, candidates.count / 5))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        for c in top { r += c.r; g += c.g; b += c.b }
        let n = CGFloat(top.count)
        var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: r / n, green: g / n, blue: b / n, alpha: 1).getHue(&h, saturation: &s, brightness: &br, alpha: &alpha)
        s = max(s, 0.34)
        br = min(max(br, 0.44), 0.72)
        return Color(hue: Double(h), saturation: Double(s), brightness: Double(br))
    }
}
