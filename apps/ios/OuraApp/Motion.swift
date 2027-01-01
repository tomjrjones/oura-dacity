import SwiftUI
import UIKit

/// A number that counts up to its value.
struct CountingNumber: View, Animatable {
    var value: Double
    var size: CGFloat
    var weight: Font.Weight = .light
    nonisolated var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { Text("\(Int(value.rounded()))").font(Glow.number(size, weight)) }
}

/// Cards rise into place one after another.
private struct Rise: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 26)
            .onAppear {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82).delay(0.05 * Double(order))) { shown = true }
            }
    }
}
extension View { func rise(_ order: Int) -> some View { modifier(Rise(order: order)) } }

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .brightness(configuration.isPressed ? 0.05 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.65), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: configuration.isPressed) { _, down in down }
    }
}

struct PillButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.headline).foregroundStyle(Glow.hex(0x0b0f18))
            .frame(maxWidth: .infinity, minHeight: 54).background(Glow.brand, in: HudShape(cut: 12))
        }
        .buttonStyle(PressStyle())
    }
}

/// A heartbeat trace that runs at the given rate. Decoration for the live state only.
struct PulseTrace: View {
    let bpm: Int
    var color = Glow.coral
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { clock in
            Canvas { ctx, size in
                let gap = 60 / Double(max(30, bpm)), now = clock.date.timeIntervalSinceReferenceDate, last = (now / gap).rounded(.up)
                MonitorSweep.draw(ctx, size: size, now: now, marks: (0..<8).map { .init(at: (last - Double($0)) * gap, gap: gap) }, window: 2.4, color: color, line: 1.8, lift: 0.52)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The ring itself, with its battery as the lit part of the band.
struct RingBadge: View {
    let battery: Int?
    let connected: Bool
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: size * 0.15)
            Circle().trim(from: 0, to: Double(battery ?? 0) / 100)
                .stroke((battery ?? 100) < 20 ? AnyShapeStyle(Glow.coral) : AnyShapeStyle(Glow.brand),
                        style: .init(lineWidth: size * 0.15, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if connected { Circle().fill(Glow.teal).frame(width: size * 0.26) }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.6), value: battery)
    }
}

extension View {
    @ViewBuilder func demoScrolledToEnd() -> some View {
        #if DEBUG
        if CommandLine.arguments.contains("-demoEnd") { defaultScrollAnchor(.bottom) }
        else if CommandLine.arguments.contains("-demoMid") { defaultScrollAnchor(UnitPoint(x: 0.5, y: 0.42)) } else { self }
        #else
        self
        #endif
    }
}
