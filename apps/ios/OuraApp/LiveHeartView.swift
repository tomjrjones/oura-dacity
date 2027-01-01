import SwiftUI

struct LiveHeartView: View {
    @ObservedObject var ring: RingSync
    let age: Double?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    @StateObject private var heart = Heartbeat()
    @AppStorage("live.vibrate") private var vibrate = true

    private func guidance(_ now: Date, bpm: Int?) -> (String, String) {
        switch ring.liveLink {
        case .searching: return (ring.busy ? "Finishing a sync first" : "Looking for your ring", "Keep your hand close to your phone.")
        case .waitingForPulse: return ("Connected. Finding your pulse", "Wear the ring snugly with the sensors on the palm side, and keep still. It can’t read on the charger.")
        case .live where bpm == nil: return ("Signal lost", "Still connected. Keep your hand still for a few seconds.")
        case .live:
            if let bpm, let age { return (LiveRate.zone(bpm, age: age).name, "Live from your ring") }
            return ("Live", "From your ring")
        case .failed(let why): return ("Not connected", why)
        case .unpaired: return ("No ring paired", "Pair your ring first.")
        case .syncing, .idle, .connected: return ("Stopped", "Live heart rate is off, to save your ring’s battery.")
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            let bpm = ring.liveLink == .live ? LiveRate.smoothed(ring.beats, now: clock.date) : nil
            let text = guidance(clock.date, bpm: bpm)
            let color = bpm.flatMap { b in age.map { LiveRate.zone(b, age: $0).color } } ?? (bpm == nil ? Glow.soft : Glow.teal)
            VStack(spacing: 0) {
                HStack {
                    HStack(spacing: 9) {
                        StatusDot(color: ring.liveLink.color, active: ring.liveLink.active)
                        Text(bpm != nil ? "Live" : ring.liveLink == .searching ? "Connecting" : ring.liveLink.active ? "Connected" : "Off")
                            .font(.subheadline.weight(.medium))
                    }
                    Spacer()
                    Button { vibrate.toggle() } label: {
                        Image(systemName: vibrate ? "iphone.radiowaves.left.and.right" : "iphone.slash").font(.system(size: 15, weight: .medium))
                            .foregroundStyle(vibrate ? Glow.teal : Glow.soft)
                            .frame(width: 44, height: 44).background(Glow.card, in: Circle()).contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel("Vibrate with each beat").accessibilityValue(vibrate ? "On" : "Off")
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                            .frame(width: 44, height: 44).background(Glow.card, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }
                Spacer(minLength: 20)
                ZStack {
                    Color.clear.overlay { if !reduceMotion { BeatRipples(heart: heart, color: color) } }
                    Circle().fill(color.opacity(0.12)).blur(radius: 30).scaleEffect(pulse ? 1.12 : 0.96)
                    Reactor(level: bpm.map { min(1, Double($0) / (208 - 0.7 * (age ?? 30))) } ?? 0, color: color)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: bpm)
                    if let bpm {
                        VStack(spacing: 0) {
                            Image(systemName: "heart.fill").font(.system(size: 20)).foregroundStyle(color).scaleEffect(pulse ? 1.2 : 1)
                            Text("\(bpm)").font(Glow.number(74, .light)).contentTransition(.numericText())
                            Text("bpm").font(.subheadline).foregroundStyle(Glow.soft)
                        }
                    } else if let last = ring.lastPulse {
                        VStack(spacing: 2) {
                            Text("Last reading").font(.subheadline).foregroundStyle(Glow.soft)
                            Text("\(last.bpm)").font(Glow.number(58, .light)).foregroundStyle(Glow.soft)
                            Text(TodayView.ago(last.at, now: clock.date)).font(.subheadline).foregroundStyle(Glow.soft)
                            if ring.liveLink.active { ProgressView().tint(Glow.text).padding(.top, 8) }
                        }
                    } else if ring.liveLink.active {
                        ProgressView().controlSize(.large).tint(Glow.text)
                    } else {
                        Image(systemName: "heart.slash").font(.system(size: 44, weight: .thin)).foregroundStyle(Glow.soft)
                    }
                }
                .frame(maxWidth: 290).aspectRatio(1, contentMode: .fit)
                VStack(spacing: 8) {
                    Text(text.0).font(.title2.weight(.medium))
                    Text(text.1).font(.body).foregroundStyle(Glow.soft).multilineTextAlignment(.center)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 30).padding(.horizontal, 12)
                Spacer(minLength: 20)
                if ring.liveLink.active { trace(now: clock.date, bpm: bpm, color: color) }
                if !ring.liveLink.active {
                    Button { ring.startLive() } label: {
                        Text("Start again").font(.headline).foregroundStyle(Glow.hex(0x0b0f18))
                            .frame(maxWidth: .infinity, minHeight: 54).background(Glow.brand, in: Capsule())
                    }
                    .padding(.top, 16)
                }
            }
            .foregroundStyle(Glow.text).buttonStyle(.plain)
            .padding(.horizontal, 24).padding(.vertical, 12)
            .background(GlowBackground(tint: color))
            .onChange(of: scenePhase == .active ? bpm : nil, initial: true) { _, rate in heart.follow(rate); if rate != nil { heart.take(ring.beats) } }
            .onChange(of: ring.beats.last?.id) { _, _ in heart.take(ring.beats) }
        }
        .onAppear { heart.vibrate = vibrate; ring.startLive() }
        .onChange(of: vibrate) { _, on in heart.vibrate = on }
        .onDisappear { heart.follow(nil); if !ring.workoutRunning { ring.stopLive() } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { ring.startLive() } }
        .onChange(of: heart.count) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.12)) { pulse = true }
            withAnimation(.easeIn(duration: 0.35).delay(0.12)) { pulse = false }
        }
    }

    private func trace(now: Date, bpm: Int?, color: Color) -> some View {
        // Each point is the same steadied number shown above, never a raw single beat.
        let steady: [Int] = ring.beats.indices.compactMap { i in
            let b = ring.beats[i]
            guard now.timeIntervalSince(b.at) < 120 else { return nil }
            return LiveRate.smoothed(Array(ring.beats[max(0, i - 8)...i]), now: b.at)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(bpm == nil ? "Waiting for your pulse" : "Your heartbeat").font(.subheadline.weight(.medium))
                if bpm != nil, let gap = heart.lastGap { Text("\(Int((gap * 1000).rounded())) ms").font(.subheadline.monospacedDigit()).foregroundStyle(color).contentTransition(.numericText()).accessibilityLabel("Gap since the last beat, \(Int(gap * 1000)) milliseconds") }
                Spacer()
                if let low = steady.min(), let high = steady.max() {
                    Text("Low \(low)   High \(high)").font(.subheadline.monospacedDigit()).foregroundStyle(Glow.soft)
                }
            }
            HeartTrace(heart: heart, color: bpm == nil ? Glow.soft : color).frame(height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text("Spaced by the beats your ring picks up, a few seconds behind. The shape is illustrative, not a medical ECG.").font(.caption).foregroundStyle(Glow.soft)
        }
        .glowCard()
    }
}

/// A ring spreads out from the dial on every beat.
private struct BeatRipples: View {
    @ObservedObject var heart: Heartbeat
    let color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40)) { clock in
            Canvas { ctx, size in
                let base = min(size.width, size.height) / 2
                for at in heart.times.suffix(4) {
                    let age = clock.date.timeIntervalSince(at) / 1.5
                    guard age >= 0, age < 1 else { continue }
                    let r = base * (0.62 + 0.38 * (1 - pow(1 - age, 2)))
                    ctx.stroke(Path(ellipseIn: .init(x: size.width / 2 - r, y: size.height / 2 - r, width: r * 2, height: r * 2)),
                               with: .color(color.opacity(0.5 * (1 - age))), lineWidth: 2.5 * (1 - age) + 0.5)
                }
            }
        }
        .frame(width: 400, height: 400).allowsHitTesting(false).accessibilityHidden(true)
    }
}
