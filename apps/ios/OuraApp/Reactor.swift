import SwiftUI

/// A card outline with two cut corners.
struct HudShape: InsettableShape {
    var cut: CGFloat = 16, inset: CGFloat = 0
    func inset(by amount: CGFloat) -> HudShape { var s = self; s.inset += amount; return s }
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset), c = min(cut, r.height / 3)
        var p = Path()
        p.move(to: .init(x: r.minX, y: r.minY)); p.addLine(to: .init(x: r.maxX - c, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.minY + c))
        p.addLine(to: .init(x: r.maxX, y: r.maxY)); p.addLine(to: .init(x: r.minX + c, y: r.maxY)); p.addLine(to: .init(x: r.minX, y: r.maxY - c))
        p.closeSubpath()
        return p
    }
}
/// The lit edges on the two cut corners.
struct HudCorners: Shape {
    var cut: CGFloat = 16, arm: CGFloat = 20
    func path(in r: CGRect) -> Path {
        let c = min(cut, r.height / 3)
        var p = Path()
        p.move(to: .init(x: r.maxX - c - arm, y: r.minY)); p.addLine(to: .init(x: r.maxX - c, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.minY + c)); p.addLine(to: .init(x: r.maxX, y: r.minY + c + arm * 0.5))
        p.move(to: .init(x: r.minX + c + arm, y: r.maxY)); p.addLine(to: .init(x: r.minX + c, y: r.maxY)); p.addLine(to: .init(x: r.minX, y: r.maxY - c)); p.addLine(to: .init(x: r.minX, y: r.maxY - c - arm * 0.5))
        return p
    }
}

/// A faint honeycomb behind every screen. Still, so it costs nothing.
struct HexGrid: View {
    var color = Glow.teal
    var body: some View {
        Canvas { ctx, size in
            let r = 24.0, w = r * sqrt(3), h = r * 1.5
            var p = Path()
            for row in 0...Int(size.height / h) + 1 {
                for col in 0...Int(size.width / w) + 1 {
                    let c = CGPoint(x: (Double(col) + (row % 2 == 0 ? 0 : 0.5)) * w, y: Double(row) * h)
                    for i in 0..<3 {
                        let a = Double(i) * .pi / 3 - .pi / 2, b = a + .pi / 3
                        p.move(to: .init(x: c.x + cos(a) * r, y: c.y + sin(a) * r)); p.addLine(to: .init(x: c.x + cos(b) * r, y: c.y + sin(b) * r))
                    }
                }
            }
            ctx.stroke(p, with: .color(color.opacity(0.07)), lineWidth: 0.7)
        }
        .mask(LinearGradient(colors: [.white, .white.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The core. The bright segments are the gauge; everything else is light and movement.
struct Reactor: View, Animatable {
    var level: Double            // 0...1
    var color: Color = Glow.teal
    nonisolated var animatableData: Double { get { level } set { level = newValue } }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    static let segments = 30
    static func lit(_ level: Double) -> Int { Int((min(1, max(0, level)) * Double(segments)).rounded()) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || phase != .active)) { clock in
            let t = reduceMotion ? 0 : clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 7200)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), R = min(size.width, size.height) / 2 - 2
                func arc(_ radius: Double, _ from: Double, _ to: Double) -> Path {
                    var p = Path(); p.addArc(center: c, radius: radius, startAngle: .degrees(from - 90), endAngle: .degrees(to - 90), clockwise: false); return p
                }
                /// One solid block of the gauge.
                func block(_ inner: Double, _ outer: Double, _ from: Double, _ to: Double) -> Path {
                    func at(_ radius: Double, _ f: Double) -> CGPoint { let a = (from + (to - from) * f - 90) * .pi / 180; return .init(x: c.x + cos(a) * radius, y: c.y + sin(a) * radius) }
                    var p = Path()
                    p.addLines([0, 0.25, 0.5, 0.75, 1].map { at(outer, $0) } + [1, 0.75, 0.5, 0.25, 0].map { at(inner, $0) }); p.closeSubpath()
                    return p
                }
                let breathe = 0.5 + 0.5 * sin(t * 1.6)
                ctx.fill(Path(ellipseIn: .init(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)),
                         with: .radialGradient(.init(colors: [color.opacity(0.30 + 0.10 * breathe), color.opacity(0.10), .clear]), center: c, startRadius: 0, endRadius: R))

                var fine = Path()
                for i in 0..<90 {
                    let a = Double(i) * 4 * .pi / 180 + t * 0.05, inner = R * (i % 15 == 0 ? 0.945 : 0.97)
                    fine.move(to: .init(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner)); fine.addLine(to: .init(x: c.x + cos(a) * R, y: c.y + sin(a) * R))
                }
                ctx.stroke(fine, with: .color(color.opacity(0.45)), lineWidth: 1)

                let step = 360 / Double(Self.segments), on = Self.lit(level)
                var bright = Path(), dim = Path()
                for i in 0..<Self.segments {
                    let p = block(R * 0.78, R * 0.88, Double(i) * step + 1.6, Double(i + 1) * step - 1.6)
                    if i < on { bright.addPath(p) } else { dim.addPath(p) }
                }
                ctx.fill(dim, with: .color(.white.opacity(0.10)))
                var halo = ctx; halo.addFilter(.blur(radius: 9)); halo.fill(bright, with: .color(color.opacity(0.8)))
                ctx.fill(bright, with: .color(color))

                let spin = t * 14
                for k in 0..<3 { ctx.stroke(arc(R * 0.70, Double(k) * 120 - spin, Double(k) * 120 + 74 - spin), with: .color(color.opacity(0.6)), style: .init(lineWidth: 1.5, lineCap: .round)) }
                for k in 0..<2 { ctx.stroke(arc(R * 0.64, Double(k) * 180 + spin * 1.7, Double(k) * 180 + 38 + spin * 1.7), with: .color(Glow.amber.opacity(0.75)), style: .init(lineWidth: 2, lineCap: .round)) }
                ctx.stroke(arc(R * 0.58, 0, 360), with: .color(color.opacity(0.22)), lineWidth: 1)
            }
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

/// The single most useful thing to do now. Setup comes first, then what the time of day calls for.
struct NextStep: Equatable {
    enum Action { case pair, workout, profile, health, sleep, food, train, move, none }
    var icon: String, title: String, detail: String
    var button: String?
    var action: Action

    static func make(paired: Bool, recording: Bool, hasProfile: Bool, connected: Bool, hour: Int, recovery: Int?, trainedToday: Bool,
                     sessions: Int, weekly: Int, eaten: Int, proteinLeft: Int?, moveLeft: Int?) -> NextStep {
        func step(_ i: String, _ t: String, _ d: String, _ b: String?, _ a: Action) -> NextStep { .init(icon: i, title: t, detail: d, button: b, action: a) }
        let tired = (recovery ?? 100) < 60
        if !paired { return step("circle.dashed", "Pair your ring", "Put it on the charger next to your phone first.", "Pair ring", .pair) }
        if recording { return step("timer", "Workout running", "Your heart rate is being recorded.", "Open workout", .workout) }
        if !hasProfile { return step("person", "Add your details", "Age, height and weight are needed to work out calories.", "Add details", .profile) }
        if !connected { return step("heart.text.square", "Connect Apple Health", "Brings in your food, weight and workouts.", "Connect", .health) }
        if tired, !trainedToday, hour < 12 { return step("moon.fill", "Swap the gym for a walk", "Your recovery is low, so an early night will help more than a hard session.", "See last night", .sleep) }
        if eaten == 0, hour >= 13 { return step("fork.knife", "Log your food", "Nothing has come through from your food app today.", "See food", .food) }
        if !tired, !trainedToday, sessions < weekly, (5..<21).contains(hour) {
            return step("dumbbell.fill", "Train today", "\(weekly - sessions) of \(weekly) sessions left this week. " + (recovery == nil ? "No recovery score yet, so go by how you feel." : "Your body is ready for it."), "Start a workout", .train)
        }
        if let p = proteinLeft, p >= 20, hour >= 17 { return step("fork.knife", "Eat \(p) g more protein", "That gets you to today’s target.", "See food", .food) }
        if let m = moveLeft, m > 0, hour < 21 { return step("flame.fill", "Burn \(m) more kcal", "A brisk walk counts.", "Start a walk", .move) }
        if hour >= 21 { return step("moon.fill", "Wind down", "Wear your ring to bed for tomorrow’s scores.", nil, .none) }
        return step("checkmark", "You’re on track", "Nothing needs doing right now.", nil, .none)
    }
}

struct NextStepCard: View {
    let step: NextStep
    let action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: step.icon).font(.system(size: 20, weight: .medium)).foregroundStyle(Glow.amber).frame(width: 48, height: 48)
                    .background(Glow.amber.opacity(0.14), in: HudShape(cut: 10)).overlay(HudShape(cut: 10).strokeBorder(Glow.amber.opacity(0.5)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(step.title).font(.title3.weight(.semibold)).foregroundStyle(Glow.text)
                    Text(step.detail).font(.subheadline).foregroundStyle(Glow.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let b = step.button { PillButton(title: b, action: action) }
        }
        .glowCard().animation(.easeInOut(duration: 0.25), value: step)
    }
}
