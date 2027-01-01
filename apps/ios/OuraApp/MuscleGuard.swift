import SwiftUI

/// Watches whether strength is holding while weight comes down. Strength is a stand-in:
/// the app can't see muscle itself.
struct MuscleGuard: Equatable {
    enum State { case learning, holding, slipping }
    struct Lift: Equatable, Identifiable { let name: String; let before: Double; let now: Double; var id: String { name }; var change: Double { (now / before - 1) * 100 } }
    static let recentDays = 21.0, earlierDays = 112.0, slip = -5.0
    /// One lift alone has to fall further, because a few weeks of lighter sets looks like a small drop.
    static let clear = -7.5
    var state = State.learning
    var losing = false
    var lifts: [Lift] = []
    var reasons: [String] = []

    /// Epley's estimate of a single from a set of several, good to about ten reps.
    static func single(_ e: LiftEntry) -> Double { e.reps <= 1 ? e.kg : e.kg * (1 + Double(e.reps) / 30) }

    static func make(_ all: [LiftEntry], cut: CutStats, protein: Double?, kg: Double?, sleep: Double?, now: Date, calendar: Calendar = .current) -> MuscleGuard {
        var g = MuscleGuard()
        for (name, list) in Dictionary(grouping: all.filter { $0.reps <= 10 && $0.date <= now }, by: \.lift) {
            func days(_ from: Double, _ to: Double) -> [Double] {
                let inside = list.filter { let age = now.timeIntervalSince($0.date) / 86400; return age >= from && age < to }
                return Dictionary(grouping: inside) { calendar.startOfDay(for: $0.date) }.values.compactMap { $0.map(single).max() }.sorted(by: >)
            }
            let recent = days(0, recentDays), earlier = days(recentDays, earlierDays)
            // Two sessions on each side, so one bad day can't raise it, and the second best
            // from before, so one all-out PB isn't the bar every normal week is held to.
            guard recent.count >= 2, earlier.count >= 2 else { continue }
            g.lifts.append(.init(name: name, before: earlier[1], now: recent[0]))
        }
        g.lifts.sort { $0.change < $1.change }
        g.losing = (cut.lossPerWeek ?? 0) > 0.1
        guard !g.lifts.isEmpty else { return g }
        g.state = g.losing && (g.lifts.contains { $0.change <= clear } || g.lifts.filter { $0.change <= slip }.count >= 2) ? .slipping : .holding
        if let p = cut.lossPct, p > 1 { g.reasons.append("You’re losing \(p.formatted(.number.precision(.fractionLength(1))))% a week. Eat a little more to bring it under 1%.") }
        if let protein, let kg, protein < kg * 1.6 { g.reasons.append("Protein has averaged \(Int(protein)) g a day. Aim for about \(Int((kg * 2 / 5).rounded() * 5)) g.") }
        if let sleep, sleep < 7 { g.reasons.append("You’ve averaged \(TodayView.hours(sleep)) in bed this week. More sleep helps hold muscle.") }
        return g
    }

    @MainActor static func current(_ s: Summary, now: Date = Date()) -> MuscleGuard {
        let health = HealthReader.shared, cal = Calendar.current, start = cal.startOfDay(for: now)
        let cut = CutStats(weights: health.weights, food: health.food, today: now)
        // Only fully logged days, or a forgotten dinner would look like low protein.
        let p = health.food.filter { $0.key < start && $0.key >= start.addingTimeInterval(-7.5 * 86400) && $0.value.kcal >= CutStats.fullDayKcal }.map(\.value.protein)
        let nights = Recovery.usable(s).prefix(7).compactMap(\.night.in_bed_h)
        func mean(_ v: [Double], _ least: Int) -> Double? { v.count >= least ? v.reduce(0, +) / Double(v.count) : nil }
        return make(LiftStore.shared.all, cut: cut, protein: mean(p, 3), kg: cut.trendKg, sleep: mean(Array(nights), 4), now: now)
    }
}

struct MuscleGuardCard: View {
    let s: Summary
    /// On Today it only appears when something is wrong.
    var onlyAlert = false
    var onSeen: (() -> Void)?
    @ObservedObject private var store = LiftStore.shared
    @ObservedObject private var health = HealthReader.shared

    var body: some View {
        let g = MuscleGuard.current(s)
        if !onlyAlert || g.state == .slipping {
            let color = g.state == .slipping ? Glow.amber : g.state == .holding ? Glow.teal : Glow.soft
            VStack(alignment: .leading, spacing: 14) {
                Label("Muscle guard", systemImage: "shield.lefthalf.filled").font(.headline.weight(.medium)).labelStyle(TintedLabel(color: color))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(g)).font(Glow.title(20)).fixedSize(horizontal: false, vertical: true)
                    Text(detail(g)).font(.subheadline).foregroundStyle(Glow.soft)
                }
                ForEach(g.lifts.prefix(onlyAlert ? 2 : 4)) { l in
                    HStack(spacing: 10) {
                        Text(l.name).font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(l.before.formatted(.number.precision(.fractionLength(0)))) → \(l.now.formatted(.number.precision(.fractionLength(0)))) kg").font(.subheadline.monospacedDigit()).foregroundStyle(Glow.soft)
                        Label(abs(l.change) < 0.5 ? "0%" : "\(l.change > 0 ? "+" : "")\(l.change.formatted(.number.precision(.fractionLength(0))))%", systemImage: l.change <= MuscleGuard.slip ? "arrow.down" : l.change >= 1 ? "arrow.up" : "equal")
                            .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(l.change <= MuscleGuard.slip ? Glow.amber : Glow.teal).frame(minWidth: 62, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
                if g.state == .slipping {
                    ForEach(g.reasons.isEmpty ? ["Food and sleep look fine, so try an easier week, then build back up."] : g.reasons, id: \.self) { r in
                        Label(r, systemImage: "arrow.turn.down.right").font(.subheadline).labelStyle(TintedLabel(color: Glow.amber))
                    }
                }
                if !g.lifts.isEmpty { Text("Estimated one-rep max: last three weeks against the three months before. Strength is a sign of muscle, not a measurement of it.").font(.footnote).foregroundStyle(Glow.soft) }
                if let onSeen { Button("Got it", action: onSeen).font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minHeight: 44).buttonStyle(.plain) }
            }
            .foregroundStyle(Glow.text).glowCard()
        }
    }
    private func title(_ g: MuscleGuard) -> String {
        switch g.state { case .learning: "Needs a few more sets"; case .holding: g.losing ? "Your strength is holding" : "All clear"; case .slipping: "Your lifts are slipping" }
    }
    private func detail(_ g: MuscleGuard) -> String {
        switch g.state {
        case .learning: "Log your heaviest set of a lift after the gym. It needs two sessions in the last three weeks and two from before."
        case .holding: g.losing ? "You’re losing weight without losing strength." : "You’re not losing weight at the moment, so there’s nothing to guard against."
        case .slipping: "Strength has dropped while your weight is coming down."
        }
    }
}
