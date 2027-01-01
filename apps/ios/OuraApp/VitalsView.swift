import SwiftUI

struct VitalsView: View {
    let s: Summary
    let today: String
    var onVital: (VitalKind) -> Void
    var onReport: (ReportSel) -> Void
    var onSleepDebt: () -> Void
    var onAllDays: () -> Void

    private var night: NightRow? { s.night(forDay: today) }
    private var recovery: Recovery? { Recovery.estimate(s, today: today) }

    private static func compare(_ d: Int, _ unit: String) -> String {
        d == 0 ? "Right on your normal" : "\(abs(d))\(unit) \(d > 0 ? "above" : "below") your normal"
    }
    private func versusNormal(_ t: Trend) -> String {
        guard t.latest != nil else { return "After a night’s sleep" }
        guard let d = t.delta_pct, t.series.count >= 3 else { return "Learning your normal" }
        return abs(d) < 3 ? "Close to your normal" : "\(Int(abs(d).rounded()))% \(d > 0 ? "above" : "below") your normal"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle("Vitals")
                heading("Heart", "heart").rise(0)
                row {
                    tile("waveform.path.ecg", Glow.violet, "HRV", s.vitals.hrv.latest.map { "\(Int($0.rounded()))" }, "ms",
                         recovery.map { Self.compare($0.hrvPct, "%") } ?? versusNormal(s.vitals.hrv), s.vitals.hrv.series) { onVital(.hrv) }
                    tile("heart", Glow.coral, "Resting heart rate", s.vitals.rhr.latest.map { "\(Int($0.rounded()))" }, "bpm",
                         recovery.map { Self.compare($0.rhrDiff, " bpm") } ?? versusNormal(s.vitals.rhr), s.vitals.rhr.series) { onVital(.heartRate) }
                }.rise(1)
                StressCard(s: s).rise(2)
                BodyCheckRow(check: BodyCheck.make(s, today: TagStore.ymd(Date()))).rise(2)
                heading("Body", "figure.stand").rise(2)
                row {
                    tile("thermometer.medium", Glow.amber, "Skin temperature", night?.skin_temp.map { String(format: "%.1f", $0) }, "°C",
                         night?.skin_temp == nil ? "After a night’s sleep" : "Last night", s.nights.compactMap(\.skin_temp).prefix(14).reversed()) { onVital(.temp) }
                    tile("lungs", Glow.blue, "Blood oxygen", night?.spo2_mean.map { "\(Int($0.rounded()))" }, "%",
                         night?.spo2_mean == nil ? "After a night’s sleep" : "Last night’s average", s.nights.compactMap(\.spo2_mean).prefix(14).reversed()) { onVital(.oxygen) }
                }.rise(3)
                heading("Movement", "figure.walk").rise(4)
                row {
                    tile("figure.walk", Glow.teal, "Steps", s.activity_daily[today]?.steps.map { Int($0).formatted() }, "",
                         s.activity_daily[today]?.steps == nil ? "Builds up as you wear it" : "So far today", week(\.steps)) { onReport(.init(day: today, sleep: false)) }
                    tile("flame", Glow.amber, "Calories burned", ProfileStore.exists ? s.activity_daily[today]?.total_kcal.map { Int($0).formatted() } : nil, "kcal",
                         ProfileStore.exists ? "So far today" : "Add your details first", ProfileStore.exists ? week(\.total_kcal) : []) { onReport(.init(day: today, sleep: false)) }
                }.rise(5)
                if let debt = s.sleepDebt, debt.valid { SleepDebtCard(debt: debt, action: onSleepDebt).glowCard() }
                if let radar = s.symptomRadar, radar.available { IllnessCard(illness: radar).glowCard() }
                if !s.days.isEmpty {
                    Button(action: onAllDays) {
                        HStack {
                            Label("All days", systemImage: "calendar"); Spacer()
                            Text("\(s.days.count)").foregroundStyle(Glow.soft)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Glow.soft)
                        }
                        .foregroundStyle(Glow.text).glowCard()
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 18).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden).demoScrolledToEnd().background(GlowBackground(tint: Glow.violet))
    }

    private func week(_ k: KeyPath<DailyStat, Double?>) -> [Double] {
        s.activity_daily.keys.sorted().suffix(7).compactMap { s.activity_daily[$0]?[keyPath: k] }
    }
    private func heading(_ t: String, _ icon: String) -> some View {
        Label(t, systemImage: icon).font(.title3.weight(.medium)).foregroundStyle(Glow.text).padding(.top, 12)
    }
    private func row<C: View>(@ViewBuilder _ c: () -> C) -> some View { HStack(alignment: .top, spacing: 12) { c() } }
    private func tile(_ icon: String, _ color: Color, _ title: String, _ value: String?, _ unit: String, _ note: String,
                      _ series: [Double], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            MetricTile(icon: icon, color: color, title: title, value: value, unit: unit, note: note, series: series)
        }
        .buttonStyle(PressStyle())
    }
}

struct PageTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(Glow.title(30)).foregroundStyle(Glow.text).padding(.top, 14)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A plain trend line that draws itself in.
struct MiniLine: View {
    let values: [Double]
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = 0.0
    var body: some View {
        GeometryReader { g in
            let lo = values.min() ?? 0, hi = values.max() ?? 1, span = max(hi - lo, 0.001)
            let pts = values.enumerated().map { i, v in
                CGPoint(x: g.size.width * Double(i) / Double(max(1, values.count - 1)), y: 3 + (g.size.height - 6) * (hi == lo ? 0.5 : 1 - (v - lo) / span))
            }
            Path { p in p.addLines(pts) }.trim(from: 0, to: drawn)
                .stroke(color.opacity(0.85), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let l = pts.last { Circle().fill(color).frame(width: 6, height: 6).position(l).opacity(drawn) }
        }
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 1)) { drawn = 1 } }
        .accessibilityHidden(true)
    }
}
