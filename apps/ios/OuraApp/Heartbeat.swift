import CoreHaptics
import SwiftUI

/// Keeps a steady beat at the live heart rate and plays it through the phone.
/// Beats reach the phone over Bluetooth late and in bunches, so tapping as each one
/// arrives feels uneven. This follows the measured bpm instead.
@MainActor
final class Heartbeat: ObservableObject {
    /// Goes up by one on every beat.
    @Published private(set) var count = 0
    /// Recent beats, for drawing. `next` is known ahead so the trace can lead into it.
    private(set) var times: [Date] = []
    private(set) var next: Date?
    /// The same beats with the gap before each one, which shapes how it is drawn.
    private(set) var marks: [MonitorSweep.Mark] = []
    @Published private(set) var lastGap: Double?
    private var waiting: [Double] = []
    private var lastTaken = -1
    var vibrate = true { didSet { if vibrate { player.prepare() } } }
    private var bpm: Int?
    private var loop: Task<Void, Never>?
    private let player = HeartHaptics()

    /// When the beat after `last` is due. A long gap starts afresh rather than catching up.
    nonisolated static func due(after last: Date?, bpm: Int, gap measured: Double? = nil, now: Date) -> Date {
        let gap = measured ?? 60 / Double(max(30, min(220, bpm)))
        guard let last, now.timeIntervalSince(last) < gap + 0.5 else { return now.addingTimeInterval(0.25) }
        return max(last.addingTimeInterval(gap), now)
    }

    /// A gap far from the current rate is a missed or extra beat, not a heartbeat.
    nonisolated static func believable(_ gap: Double, bpm: Int) -> Bool { let usual = 60 / Double(max(30, bpm)); return gap > usual * 0.7 && gap < usual * 1.35 }

    /// Queues the gaps the ring timed, so they can be played back one by one however they arrive.
    func take(_ beats: [Beat]) {
        let new = beats.filter { $0.id > lastTaken }
        guard let last = new.last else { return }
        lastTaken = last.id
        // Never more than a few beats behind: the oldest go first.
        waiting = Array((waiting + new.suffix(6).compactMap { b in b.gap.flatMap { Self.believable($0, bpm: bpm ?? b.bpm) ? $0 : nil } }).suffix(6))
    }

    /// Pass nil when there is no reading: the beat stops rather than carrying on without one.
    func follow(_ new: Int?) {
        bpm = new
        guard new != nil else { loop?.cancel(); loop = nil; next = nil; waiting = []; lastGap = nil; return }
        guard loop == nil else { return }
        player.prepare()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let bpm = self.bpm else { return }
                let measured = self.waiting.isEmpty ? nil : self.waiting.removeFirst()
                let due = Self.due(after: self.times.last, bpm: bpm, gap: measured, now: Date())
                self.next = due
                let gap = measured ?? 60 / Double(max(30, bpm))
                // A longer pause lets the heart fill more, so the beat after it is drawn a little taller.
                let mark = MonitorSweep.Mark(at: due.timeIntervalSinceReferenceDate, gap: gap, size: 1 + max(-0.16, min(0.16, (gap * Double(bpm) / 60 - 1) * 2.2)))
                self.marks = Array((self.marks + [mark]).suffix(16))
                try? await Task.sleep(nanoseconds: UInt64(max(0, due.timeIntervalSinceNow) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self.times = Array((self.times + [due]).suffix(24))
                self.lastGap = measured
                if self.vibrate { self.player.play(bpm: bpm) }
                self.count += 1
            }
        }
    }
}

/// The "lub-dub": a deep thump, then a lighter one.
@MainActor
private final class HeartHaptics {
    private var engine: CHHapticEngine?
    private let fallback = UIImpactFeedbackGenerator(style: .heavy)

    func prepare() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { fallback.prepare(); return }
        if engine == nil {
            engine = try? CHHapticEngine()
            engine?.playsHapticsOnly = true
            engine?.isAutoShutdownEnabled = true
        }
        try? engine?.start()
    }

    func play(bpm: Int) {
        // The second sound follows sooner as the heart speeds up.
        let gap = min(0.3, 60 / Double(bpm) * 0.32)
        func thump(_ at: Double, _ power: Float, _ length: Double) -> [CHHapticEvent] {
            [CHHapticEvent(eventType: .hapticTransient, parameters: [.init(parameterID: .hapticIntensity, value: power), .init(parameterID: .hapticSharpness, value: 0.25)], relativeTime: at),
             CHHapticEvent(eventType: .hapticContinuous, parameters: [.init(parameterID: .hapticIntensity, value: power * 0.75), .init(parameterID: .hapticSharpness, value: 0.05)], relativeTime: at, duration: length)]
        }
        do {
            guard let engine else { throw CancellationError() }
            // iOS stops the engine after interruptions; starting a running one is harmless.
            try engine.start()
            let pattern = try CHHapticPattern(events: thump(0, 1, 0.09) + thump(gap, 0.6, 0.06), parameters: [])
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
            fallback.impactOccurred(intensity: 1)
            prepare()
        }
    }
}

/// Draws the way a bedside monitor does: a bright pen crosses the screen leaving the line where
/// it was drawn, and the line fades until the pen comes round again. Nothing slides, so the tall
/// peaks keep their height instead of shimmering between pixels.
enum MonitorSweep {
    /// Height of a textbook heartbeat, `t` seconds from its peak.
    static func wave(_ t: Double, gap: Double = 1) -> Double {
        // Everything after the peak draws in as the heart speeds up.
        let k = sqrt(max(0.3, min(1.3, gap)))
        func bump(_ c: Double, _ w: Double, _ h: Double) -> Double { h * exp(-pow((t - c) / w, 2)) }
        return bump(-0.17 * k, 0.036 * k, 0.16) + bump(-0.05, 0.016, -0.13) + bump(0, 0.021, 1) + bump(0.056, 0.019, -0.27) + bump(0.28 * k, 0.062 * k, 0.32)
    }
    /// How long ago the pen passed a point, both as fractions of the width.
    static func age(at x: Double, pen: Double, window: Double) -> Double { (pen >= x ? pen - x : pen - x + 1) * window }

    struct Mark { let at: Double; var gap = 1.0; var size = 1.0 }

    /// Marks are beats in the same clock as `now`.
    static func draw(_ ctx: GraphicsContext, size: CGSize, now: Double, marks: [Mark], window: Double, color: Color, line: Double, base: Double = 0.7, lift: Double = 0.58) {
        let w = Double(size.width), h = Double(size.height)
        let pen = (now / window).truncatingRemainder(dividingBy: 1), gap = 0.07
        func point(_ x: Double) -> CGPoint {
            let t = now - age(at: x, pen: pen, window: window)
            let v = marks.reduce(0.0) { abs(t - $1.at) < 0.65 ? $0 + $1.size * wave(t - $1.at, gap: $1.gap) : $0 }
            return .init(x: x * w, y: h * (base - lift * v))
        }
        func fade(_ x: Double) -> Double { let a = age(at: x, pen: pen, window: window) / window; return max(0, min(1, (1 - gap - a) / 0.25)) * (0.22 + 0.78 * pow(1 - a, 2.2)) }
        func stroke(from a: Double, to b: Double) {
            guard b - a > 0.002 else { return }
            var p = Path(); p.move(to: point(a))
            for x in stride(from: a, to: b, by: 0.5 / w) { p.addLine(to: point(x)) }
            // Stop just short of the pen on the far side, where the point belongs to the next lap.
            p.addLine(to: point(b))
            func shade(_ k: Double) -> GraphicsContext.Shading {
                .linearGradient(.init(stops: (0...10).map { i in
                    let f = Double(i) / 10
                    return .init(color: color.opacity(k * fade(a + (b - a) * f)), location: f)
                }), startPoint: .init(x: a * w, y: 0), endPoint: .init(x: b * w, y: 0))
            }
            for (width, k) in [(line * 5, 0.10), (line * 2.6, 0.22), (line, 1.0)] {
                ctx.stroke(p, with: shade(k), style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }
        stroke(from: 0, to: pen)
        stroke(from: pen + gap, to: 1)
        // The freshest stretch burns white, so the eye follows it being drawn.
        let hot = 0.3 / window, from = max(0, pen - hot)
        if pen - from > 0.004 {
            var p = Path(); p.move(to: point(from))
            for x in stride(from: from, to: pen, by: 0.5 / w) { p.addLine(to: point(x)) }
            p.addLine(to: point(pen))
            let shade = GraphicsContext.Shading.linearGradient(.init(colors: [.white.opacity(0), .white.opacity(0.95)]), startPoint: .init(x: (pen - hot) * w, y: 0), endPoint: .init(x: pen * w, y: 0))
            ctx.stroke(p, with: shade, style: .init(lineWidth: line * 1.05, lineCap: .round, lineJoin: .round))
        }

        // The pen swells as each beat lands.
        let since = marks.map(\.at).filter { $0 <= now }.max().map { now - $0 } ?? 9
        let kick = exp(-since * 6), tip = point(pen), r = line * (5 + 7 * kick)
        ctx.fill(Path(ellipseIn: .init(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)),
                 with: .radialGradient(.init(colors: [color.opacity(0.75), color.opacity(0)]), center: tip, startRadius: 0, endRadius: r))
        let c = line * 1.5
        ctx.fill(Path(ellipseIn: .init(x: tip.x - c, y: tip.y - c, width: c * 2, height: c * 2)), with: .color(.white))
    }
}

/// The ring measures pulse with light, not electricity, so the shape is a standard heartbeat
/// drawn at the measured rate. It is not an ECG recording.
struct HeartTrace: View {
    /// Not observed: the timeline already redraws every frame, in step with the vibration.
    let heart: Heartbeat
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let step = size.height / 10
                for i in 0...Int(size.width / step) {
                    let x = Double(i) * step
                    ctx.stroke(Path { $0.move(to: .init(x: x, y: 0)); $0.addLine(to: .init(x: x, y: size.height)) }, with: .color(color.opacity(i % 5 == 0 ? 0.13 : 0.05)), lineWidth: 0.6)
                }
                for i in 0...10 {
                    let y = Double(i) * step
                    ctx.stroke(Path { $0.move(to: .init(x: 0, y: y)); $0.addLine(to: .init(x: size.width, y: y)) }, with: .color(color.opacity(i % 5 == 0 ? 0.13 : 0.05)), lineWidth: 0.6)
                }
            }
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.5 : nil)) { clock in
                Canvas { ctx, size in
                    MonitorSweep.draw(ctx, size: size, now: clock.date.timeIntervalSinceReferenceDate,
                                      marks: heart.marks, window: 3, color: color, line: 2.4)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
