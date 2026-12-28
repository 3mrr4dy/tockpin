import SwiftUI

// The drag profile keeps the rounded ends while the long edges bend inward.
struct ComposerShell: Shape {
    var pinch: CGFloat
    var radius: CGFloat = 15
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(pinch, radius) }
        set { pinch = newValue.first; radius = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        let x0 = rect.minX, x1 = rect.maxX, y0 = rect.minY, y1 = rect.maxY
        let r = min(max(0, radius), rect.width / 2, rect.height / 2)
        let controlInset = 2 * min(pinch, rect.height / 6)
        var p = Path()
        p.move(to: CGPoint(x: x0 + r, y: y0))
        p.addQuadCurve(to: CGPoint(x: x1 - r, y: y0),
                       control: CGPoint(x: rect.midX, y: y0 + controlInset))
        p.addArc(center: CGPoint(x: x1 - r, y: y0 + r), radius: r,
                 startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: x1, y: y1 - r))
        p.addArc(center: CGPoint(x: x1 - r, y: y1 - r), radius: r,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addQuadCurve(to: CGPoint(x: x0 + r, y: y1),
                       control: CGPoint(x: rect.midX, y: y1 - controlInset))
        p.addArc(center: CGPoint(x: x0 + r, y: y1 - r), radius: r,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: x0, y: y0 + r))
        p.addArc(center: CGPoint(x: x0 + r, y: y0 + r), radius: r,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

struct EntryGripMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for dx in [-4.5, 0, 4.5] {
            path.move(to: CGPoint(x: rect.midX + dx, y: rect.midY - 5.35))
            path.addLine(to: CGPoint(x: rect.midX + dx, y: rect.midY + 5.35))
        }
        return path
    }
}

struct DialMark: Shape {
    let minutes: Int
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let angle = Double(max(1, minutes) % 60) * 2 * .pi / 60 - 2.2
        var p = Path(ellipseIn: rect.insetBy(dx: 1.1, dy: 1.1))
        p.move(to: c)
        p.addLine(to: CGPoint(x: c.x + cos(angle) * rect.width * 0.21,
                              y: c.y + sin(angle) * rect.height * 0.21))
        return p
    }
}
