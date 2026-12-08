import SwiftUI

/// Material 3 Expressive 的 Cookie 形状：12/9/7 瓣的圆角花形，用来裁专辑封面。
struct CookieShape: Shape {
    var petals: Int = 12
    var amplitude: CGFloat = 0.085
    var rotation: Angle = .degrees(0)

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseRadius = min(rect.width, rect.height) / 2
        var path = Path()
        let steps = max(180, petals * 24)
        for step in 0...steps {
            let theta = 2 * Double.pi * Double(step) / Double(steps)
            let wave = 1 + Double(amplitude) * cos(Double(petals) * theta)
            let radius = baseRadius * CGFloat(wave)
            let angle = theta + rotation.radians
            let x = center.x + radius * CGFloat(cos(angle))
            let y = center.y + radius * CGFloat(sin(angle))
            if step == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        path.closeSubpath()
        return path
    }
}

/// 榜单/封面用的“拱门”形：上半圆、下角小圆角。
struct ArchShape: Shape {
    var bottomCorner: CGFloat = 28

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width / 2, rect.height / 2)
        let corner = min(bottomCorner, rect.width / 2)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height - corner))
        path.addArc(
            center: CGPoint(x: corner, y: rect.height - corner),
            radius: corner,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.width - corner, y: rect.height))
        path.addArc(
            center: CGPoint(x: rect.width - corner, y: rect.height - corner),
            radius: corner,
            startAngle: .degrees(90),
            endAngle: .degrees(0),
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.width, y: radius))
        path.addArc(
            center: CGPoint(x: rect.width / 2, y: radius),
            radius: rect.width / 2,
            startAngle: .degrees(0),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 0, y: rect.height - corner))
        path.closeSubpath()
        return path
    }
}

/// 列表里“正在播放”的三根小柱。
struct PlayingBars: View {
        var active: Bool
    var color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.28, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = t * 2.4 + Double(index) * 1.1
                    let height: CGFloat = active ? CGFloat(6 + 8 * (0.5 + 0.5 * sin(phase))) : 5
                    Capsule()
                        .fill(color)
                        .frame(width: 3, height: height)
                }
            }
            .frame(width: 18, height: 16, alignment: .bottom)
        }
    }
}

/// 缓慢流动的封面光背景，用于播放页和歌词页。
struct CoverGlowBackground: View {
    let cover: String?
    var darken: Double = 0.42

    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: 0x090C0B))
            RemoteImage(url: cover)
                .blur(radius: 70)
                .opacity(0.75)
                .overlay(Color.black.opacity(darken))
            LinearGradient(
                colors: [Color.black.opacity(0.15), Color.black.opacity(0.65)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}
