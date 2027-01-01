import Charts
import SwiftUI

/// The night as blocks of time, and the sums the sleep page shows.
enum SleepNight {
    struct Run: Identifiable, Equatable { let stage: Int; let start: Date; let end: Date; var id: Date { start } }
    /// Codes: 1 deep, 2 light, 3 REM, 4 awake. Anything else is a gap in the data.
    static let names = [1: "Deep", 2: "Light", 3: "REM", 4: "Awake"]
    static func color(_ stage: Int) -> Color { [1: Glow.blue, 2: Glow.violet, 3: Glow.teal][stage] ?? Glow.amber }

    static func runs(_ n: NightRow) -> [Run] {
        let st = n.analysisStages
        guard st.count > 1, let t0 = n.stages_t0_unix ?? n.start_unix.map(Double.init) else { return [] }
        let step = n.stages_t0_unix != nil ? 30 : n.durationS / Double(st.count)
        var out: [Run] = [], i = 0
        while i < st.count {
            var j = i
            while j < st.count, st[j] == st[i] { j += 1 }
            if (1...4).contains(st[i]) { out.append(.init(stage: st[i], start: Date(timeIntervalSince1970: t0 + Double(i) * step), end: Date(timeIntervalSince1970: t0 + Double(j) * step))) }
            i = j
        }
        return out
    }
    static func minutes(_ n: NightRow) -> [Int: Double] {
        let r = runs(n)
        if !r.isEmpty { return Dictionary(r.map { ($0.stage, $0.end.timeIntervalSince($0.start) / 60) }, uniquingKeysWith: +) }
        guard let h = n.in_bed_h else { return [:] }
        var out: [Int: Double] = [:]
        for (k, p) in [(1, n.deep_pct), (2, n.light_pct), (3, n.rem_pct), (4, n.wake_pct)] { if let p { out[k] = h * 60 * p / 100 } }
        return out
    }
    static func text(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
    }
    static func verdict(_ score: Double) -> String { score >= 85 ? "Great night" : score >= 75 ? "Good night" : score >= 60 ? "Fair night" : "Rough night" }
}

extension NightRow {
    /// A short daytime sleep. Never treated as the night itself.
    var isNap: Bool {
        guard let start_unix, let h = in_bed_h, h < 3 else { return false }
        return (9..<20).contains(Calendar.current.component(.hour, from: Date(timeIntervalSince1970: Double(start_unix))))
    }
}
extension Summary {
    func naps(on day: String) -> [NightRow] { nights.filter { $0.isNap && wakeYmd($0) == day }.sorted { ($0.start_unix ?? 0) < ($1.start_unix ?? 0) } }
}
extension Notification.Name { static let bedtimeChanged = Notification.Name("bedtimeChanged") }

struct SleepPage: View {
    let s: Summary
    let day: String
    @State private var at: Date?
    @State private var editing = false
    @State private var power = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let n = s.night(forDay: day) { night(n) }
            else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No night recorded").font(.headline)
                    Text("Wear the ring to bed, then open the app in the morning.").font(.subheadline).foregroundStyle(Glow.soft)
                }
                .glowCard()
            }
            napCard
            ForEach(GoalStore.shared.goals.sleep) { i in
                VStack(alignment: .leading, spacing: 6) { Label(i.title, systemImage: i.icon).font(.headline.weight(.medium)).labelStyle(TintedLabel(color: Glow.violet)); Text(i.plan).font(.subheadline).foregroundStyle(Glow.soft) }.glowCard()
            }
            let tags = TagStore.shared.tags(TagStore.shift(day, by: -1))
            if !tags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Logged the day before").font(.headline.weight(.medium))
                    Text(tags.map(\.title).joined(separator: ", ")).font(.subheadline).foregroundStyle(Glow.soft)
                }
                .glowCard()
            }
            Text("Sleep stages and scores are estimates from your ring’s readings, not a medical sleep study.").font(.footnote).foregroundStyle(Glow.soft).padding(.horizontal, 4)
        }
        .foregroundStyle(Glow.text)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 1.1)) { power = 1 } }
    }

    @ViewBuilder private func night(_ n: NightRow) -> some View {
        let mins = SleepNight.minutes(n)
        let asleep = [1, 2, 3].compactMap { mins[$0] }.reduce(0, +)
        if let score = n.sleep_score {
            VStack(spacing: 12) {
                Reactor(level: power * score.score / 100, color: score.score < 60 ? Glow.amber : Glow.violet)
                    .overlay {
                        VStack(spacing: 2) { CountingNumber(value: score.score * power, size: 62); Text("Sleep score").font(.subheadline).foregroundStyle(Glow.soft) }
                    }
                    .frame(maxWidth: 230)
                Text(SleepNight.verdict(score.score)).font(Glow.title(24))
                if let low = score.components.filter({ $0.weight > 0 }).min(by: { $0.score < $1.score }), low.score < 75 {
                    Text("What held it back most: \(low.label)").font(.body).foregroundStyle(Glow.soft).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
        }
        HStack(alignment: .top, spacing: 10) {
            stat(asleep > 0 ? SleepNight.text(asleep) : "–", "asleep")
            stat(n.in_bed_h.map { SleepNight.text($0 * 60) } ?? "–", "in bed")
            stat(n.efficiency.map { "\(Int($0.rounded()))%" } ?? (asleep > 0 && n.durationS > 0 ? "\(Int((asleep * 6000 / n.durationS).rounded()))%" : "–"), "of it asleep")
        }
        .glowCard().rise(1)
        timeline(n).rise(2)
        if asleep > 0 { stages(mins, asleep).rise(3) }
        vitals(n).rise(4)
        if let score = n.sleep_score, !score.components.isEmpty { breakdown(score).rise(5) }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) { Text(v).font(Glow.number(25, .regular)).lineLimit(1).minimumScaleFactor(0.7); Text(label).font(.footnote).foregroundStyle(Glow.soft) }
            .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func timeline(_ n: NightRow) -> some View {
        let runs = SleepNight.runs(n)
        let hr: [Beat] = (n.series_t?.hr ?? []).filter { $0.count > 1 && $0[1] > 0 }.map { Beat(at: Date(timeIntervalSince1970: $0[0]), bpm: $0[1]) }
        let from = runs.first?.start ?? n.start_unix.map { Date(timeIntervalSince1970: Double($0)) } ?? hr.first?.at
        let to = runs.last?.end ?? n.end_unix.map { Date(timeIntervalSince1970: Double($0)) } ?? hr.last?.at
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your night").font(.headline.weight(.medium)); Spacer()
                Button { editing = true } label: { Label("\(n.start ?? "–") to \(n.end ?? "–")", systemImage: "pencil").font(.subheadline.monospacedDigit()).foregroundStyle(Glow.teal).frame(minHeight: 44) }
                    .buttonStyle(.plain).accessibilityHint("Change your bedtime or wake time")
            }
            if let from, let to, to > from, !runs.isEmpty || hr.count > 1 {
                Text(readout(runs, hr)).font(.subheadline.monospacedDigit()).foregroundStyle(at == nil ? Glow.soft : Glow.text).contentTransition(.opacity)
                if !runs.isEmpty {
                    stageChart(runs, from, to)
                }
                if hr.count > 1 {
                    heartChart(hr, from, to)
                    Label("Heart rate, bpm", systemImage: "heart.fill").font(.footnote).labelStyle(TintedLabel(color: Glow.coral)).foregroundStyle(Glow.soft)
                }
            } else {
                Text("The ring didn’t send enough detail to draw this night.").font(.subheadline).foregroundStyle(Glow.soft)
            }
        }
        .glowCard()
        .sheet(isPresented: $editing) { BedtimeEditor(night: n, day: day) }
    }

    private struct Beat { let at: Date; let bpm: Double }
    private func stageChart(_ runs: [SleepNight.Run], _ from: Date, _ to: Date) -> some View {
                    Chart {
                        ForEach(runs) { r in
                            RectangleMark(xStart: .value("From", r.start), xEnd: .value("To", r.end), yStart: .value("Stage", Double(r.stage - 1) + 0.14), yEnd: .value("Stage", Double(r.stage - 1) + 0.86))
                                .foregroundStyle(SleepNight.color(r.stage)).cornerRadius(2)
                        }
                        if let at { RuleMark(x: .value("Time", at)).foregroundStyle(Glow.text.opacity(0.7)) }
                    }
                    .chartYScale(domain: 0...4).chartXScale(domain: from...to).chartXSelection(value: $at)
                    .chartYAxis { AxisMarks(position: .leading, values: [0.5, 1.5, 2.5, 3.5]) { v in
                        AxisValueLabel { Text(["Deep", "Light", "REM", "Awake"][v.index]).font(.caption).foregroundStyle(Glow.soft).frame(width: 42, alignment: .leading) } } }
                    .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 2)) { _ in AxisGridLine().foregroundStyle(Glow.line) } }
                    .frame(height: 150)
    }
    private func heartChart(_ hr: [Beat], _ from: Date, _ to: Date) -> some View {
                    Chart {
                        ForEach(hr, id: \.at) { p in LineMark(x: .value("Time", p.at), y: .value("bpm", p.bpm)).foregroundStyle(Glow.coral).lineStyle(.init(lineWidth: 2)).interpolationMethod(.monotone) }
                        if let at { RuleMark(x: .value("Time", at)).foregroundStyle(Glow.text.opacity(0.7)) }
                    }
                    .chartYScale(domain: .automatic(includesZero: false)).chartXScale(domain: from...to).chartXSelection(value: $at)
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine().foregroundStyle(Glow.line); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(Glow.soft).frame(width: 42, alignment: .leading) } } }
                    .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 2)) { _ in AxisGridLine().foregroundStyle(Glow.line); AxisValueLabel(format: .dateTime.hour()).foregroundStyle(Glow.soft) } }
                    .frame(height: 110)
    }

    private func readout(_ runs: [SleepNight.Run], _ hr: [Beat]) -> String {
        guard let at else { return "Slide across the chart to see any moment." }
        let stage = runs.first { $0.start <= at && at < $0.end }.flatMap { SleepNight.names[$0.stage] }
        let near = hr.min { abs($0.at.timeIntervalSince(at)) < abs($1.at.timeIntervalSince(at)) }
        let bpm = near.flatMap { abs($0.at.timeIntervalSince(at)) < 900 ? "\(Int($0.bpm.rounded())) bpm" : nil }
        return [at.formatted(date: .omitted, time: .shortened), stage, bpm].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private func stages(_ mins: [Int: Double], _ asleep: Double) -> some View {
        let notes = [1: "Body repair. Often 13–23% of sleep.", 2: "Usually about half the night.", 3: "Dreaming and memory. Often 20–25%.", 4: "Short wake-ups are normal."]
        return VStack(alignment: .leading, spacing: 16) {
            Text("Sleep stages").font(.headline.weight(.medium))
            ForEach([1, 3, 2, 4], id: \.self) { k in
                let m = mins[k] ?? 0
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(SleepNight.names[k]!); Spacer()
                        Text(SleepNight.text(m)).fontWeight(.medium)
                        Text(k == 4 ? "" : "\(Int((m / asleep * 100).rounded()))%").foregroundStyle(Glow.soft).frame(width: 44, alignment: .trailing)
                    }
                    .font(.subheadline.monospacedDigit())
                    GeometryReader { g in
                        ZStack(alignment: .leading) { Capsule().fill(Color.white.opacity(0.08)); Capsule().fill(SleepNight.color(k)).frame(width: max(4, g.size.width * min(1, m / asleep) * power)) }
                    }
                    .frame(height: 7)
                    Text(notes[k]!).font(.footnote).foregroundStyle(Glow.soft)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .glowCard()
    }

    /// The same nights the recovery score counts, before this one.
    private func normal(_ k: KeyPath<NightRow, Double?>) -> Double? {
        let v = Recovery.usable(s).filter { $0.day < day }.prefix(14).compactMap { $0.night[keyPath: k] }
        return v.count >= Recovery.nightsNeeded ? v.reduce(0, +) / Double(v.count) : nil
    }
    private func vitals(_ n: NightRow) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your body overnight").font(.headline.weight(.medium))
            vital("heart.fill", Glow.coral, "Resting heart rate", \.rhr, n, "bpm", 0)
            vital("waveform.path.ecg", Glow.violet, "HRV", \.hrv_ms, n, "ms", 0)
            vital("thermometer.medium", Glow.amber, "Skin temperature", \.skin_temp, n, "°C", 1)
            vital("lungs.fill", Glow.blue, "Blood oxygen", \.spo2_mean, n, "%", 0)
            vital("wind", Glow.teal, "Breathing rate", \.breath_rate, n, "a minute", 1)
        }
        .glowCard()
    }
    private func vital(_ icon: String, _ c: Color, _ name: String, _ k: KeyPath<NightRow, Double?>, _ n: NightRow, _ unit: String, _ places: Int) -> some View {
        let f = { (v: Double) in v.formatted(.number.precision(.fractionLength(places))) }
        return HStack {
            Image(systemName: icon).foregroundStyle(c).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline)
                if n[keyPath: k] != nil { Text(normal(k).map { "Your normal is \(f($0))" } ?? "Learning your normal").font(.footnote).foregroundStyle(Glow.soft) }
            }
            Spacer()
            if let v = n[keyPath: k] { Text(f(v)).font(Glow.number(21, .regular)); Text(unit).font(.footnote).foregroundStyle(Glow.soft) }
            else { Text("No reading").font(.footnote).foregroundStyle(Glow.soft) }
        }
        .accessibilityElement(children: .combine)
    }

    private func breakdown(_ score: SleepScore) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What made the score").font(.headline.weight(.medium))
            ForEach(score.components) { c in
                VStack(spacing: 6) {
                    HStack { Text(c.label.prefix(1).uppercased() + c.label.dropFirst()); Spacer(); Text("\(Int(c.score.rounded()))").monospacedDigit() }.font(.subheadline)
                    GeometryReader { g in
                        ZStack(alignment: .leading) { Capsule().fill(Color.white.opacity(0.08)); Capsule().fill(c.score < 60 ? Glow.amber : Glow.teal).frame(width: max(4, g.size.width * c.score / 100 * power)) }
                    }
                    .frame(height: 6)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Each part is out of 100. Some count more than others.").font(.footnote).foregroundStyle(Glow.soft)
        }
        .glowCard()
    }

    @ViewBuilder private var napCard: some View {
        let naps = s.naps(on: day)
        if !naps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(naps.count == 1 ? "Nap" : "Naps", systemImage: "sun.max").font(.headline.weight(.medium)).labelStyle(TintedLabel(color: Glow.amber))
                ForEach(naps) { n in
                    HStack { Text("\(n.start ?? "–") to \(n.end ?? "–")").foregroundStyle(Glow.soft); Spacer(); Text(SleepNight.text((n.in_bed_h ?? 0) * 60)) }.font(.subheadline.monospacedDigit())
                }
                Text("Counts towards your sleep debt, not your sleep score.").font(.footnote).foregroundStyle(Glow.soft)
            }
            .glowCard()
        }
    }
}

private struct BedtimeEditor: View {
    let night: NightRow
    let day: String
    @State private var start = Date()
    @State private var end = Date()
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    private static func date(_ hm: String?) -> Date {
        let p = (hm ?? "23:00").split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: p.first ?? 23, minute: p.count > 1 ? p[1] : 0, second: 0, of: Date()) ?? Date()
    }
    private static func hm(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
    private func apply(_ change: () throws -> Void) {
        do { try change(); NotificationCenter.default.post(name: .bedtimeChanged, object: nil); dismiss() } catch { problem = error.localizedDescription }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Went to bed", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Woke up", selection: $end, displayedComponents: .hourAndMinute)
                } footer: { Text(problem ?? "The night is worked out again after you save, which can take a few seconds.") }
                .listRowBackground(Glow.card)
                if night.isBedtimeManual {
                    Button("Use the ring’s times") { apply { try BedtimeOverrideStore.clear(forNightKey: night.date ?? day, night: night) } }.listRowBackground(Glow.card)
                }
            }
            .scrollContentBackground(.hidden).background(GlowBackground(tint: Glow.violet)).foregroundStyle(Glow.text)
            .navigationTitle("Sleep times").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { apply { try BedtimeOverrideStore.set(startHM: Self.hm(start), endHM: Self.hm(end), forNightKey: night.date ?? day, night: night) } } }
            }
            .onAppear { start = Self.date(night.start); end = Self.date(night.end) }
        }
        .presentationDetents([.medium])
    }
}
