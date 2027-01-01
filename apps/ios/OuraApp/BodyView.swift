import Charts
import SwiftUI
import UniformTypeIdentifiers

struct BodyView: View {
    let s: Summary
    let today: String
    @ObservedObject var health: HealthReader
    @ObservedObject var bloods: BloodStore
    @State private var importing = false
    @State private var adding = false
    @State private var comparing = false
    @State private var note: String?
    @State private var marker: String?
    @State private var days = 30
    @ObservedObject private var goals = GoalStore.shared
    @AppStorage("goal.weight") private var goal = WeightGoal.cut

    private var day0: Date { Calendar.current.startOfDay(for: Date()) }
    private var cut: CutStats { CutStats(weights: health.weights, food: health.food, today: Date()) }

    var body: some View {
        let c = cut
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle("Body")
                if !health.connected { connect.rise(0) } else {
                    if CutStats.recoveryWarning(s, losing: (c.lossPerWeek ?? 0) > 0) {
                        Label("Your resting heart rate is up and HRV is down over the last three nights while you’re losing weight. Consider eating a little more or an easier day.", systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(Glow.amber).glowCard()
                    }
                    foodCard(c).rise(0)
                    weightCard(c).rise(1)
                    maintenanceCard(c).rise(2)
                }
                bloodCard.rise(3)
                if let m = health.message { Text(m).font(.footnote).foregroundStyle(Glow.soft) }
            }
            .foregroundStyle(Glow.text).padding(.horizontal, 18).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden).demoScrolledToEnd().background(GlowBackground(tint: Glow.teal))
        .refreshable { await health.refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text, .json, .item], allowsMultipleSelection: true) { read($0) }
        .sheet(isPresented: $comparing) { BloodCompareView(bloods: bloods, health: health, male: s.profile?.sex == "M" && ProfileStore.exists) }
        .onAppear { if DemoData.active, CommandLine.arguments.contains("-demoCompare") { comparing = true } }
        .sheet(isPresented: $adding) { AddBlood { note = bloods.add([$0]) == 1 ? nil : "That result is already saved." } }
        .sheet(item: Binding(get: { marker.map { Marker(id: $0) } }, set: { marker = $0?.id })) { m in BloodDetail(key: m.id, bloods: bloods, health: health) }
        .alert("Blood results", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} } message: { Text(note ?? "") }
    }
    private struct Marker: Identifiable { let id: String }

    private func read(_ result: Result<[URL], Error>) {
        do {
            var found: [BloodResult] = [], failed: [String] = []
            for url in try result.get() {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { found += try BloodImport.read(Data(contentsOf: url)) } catch { failed.append("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
            save(found, failed)
        } catch { note = error.localizedDescription }
    }
    private func save(_ found: [BloodResult], _ failed: [String] = []) {
        let n = bloods.add(found)
        let days = Set(found.map { Calendar.current.startOfDay(for: $0.date) }).sorted().map { $0.formatted(date: .abbreviated, time: .omitted) }.joined(separator: " and ")
        let done = found.isEmpty ? nil : n == 0 ? "All \(found.count) results were already saved." : "Added \(n) results from \(days). Check them against your lab report."
        note = ([done].compactMap { $0 } + failed).joined(separator: "\n\n")
    }
    private func paste() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else { note = "Nothing to paste. Copy the HL7 text from your lab’s page first."; return }
        do { save(try BloodImport.read(Data(text.utf8))) } catch { note = error.localizedDescription }
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Bring it all together").font(.title3.weight(.medium))
            ForEach([("scalemass", "Weight and body fat", "from Renpho"), ("fork.knife", "Calories and protein", "from MyNetDiary"), ("dumbbell", "Workouts", "from Gravitus")], id: \.0) { r in
                HStack(spacing: 14) {
                    Image(systemName: r.0).foregroundStyle(Glow.teal).frame(width: 26)
                    VStack(alignment: .leading) { Text(r.1); Text(r.2).font(.footnote).foregroundStyle(Glow.soft) }
                }
            }
            Text("Turn on Apple Health in each of those apps first. This app only reads the data and keeps it on your iPhone.").font(.footnote).foregroundStyle(Glow.soft)
            PillButton(title: "Connect Apple Health", icon: "heart.fill") { Task { await health.connect() } }
        }
        .glowCard()
    }

    private func foodCard(_ c: CutStats) -> some View {
        let f = health.food[day0]
        let burned = ProfileStore.exists ? s.activity_daily[today]?.total_kcal : nil
        let target = (c.trendKg ?? s.profile?.weight_kg).map { $0 * 2 }
        return VStack(alignment: .leading, spacing: 16) {
            header("Food today", "fork.knife", health.sources["food"])
            if let f, f.kcal > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 5) { CountUp(f.kcal, size: 46); Text("kcal eaten").foregroundStyle(Glow.soft) }
                if let burned { Text("\(Int(burned).formatted()) kcal burned so far").font(.subheadline).foregroundStyle(Glow.soft) }
                bar("Protein", f.protein, target, Glow.teal)
                HStack { macro("Carbs", f.carbs, Glow.blue); macro("Fat", f.fat, Glow.amber) }
            } else {
                Text("Nothing logged yet today. Food you add in MyNetDiary appears here once it reaches Apple Health.").font(.subheadline).foregroundStyle(Glow.soft)
            }
        }
        .glowCard()
    }
    private func bar(_ t: String, _ v: Double, _ goal: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(t); Spacer(); Text("\(Int(v)) g" + (goal.map { " of \(Int($0)) g" } ?? "")).monospacedDigit().foregroundStyle(Glow.soft) }.font(.subheadline)
            if let goal { GoalBar(fraction: v / goal, color: color) }
        }
    }
    private func macro(_ t: String, _ v: Double, _ c: Color) -> some View {
        HStack(spacing: 7) { Circle().fill(c).frame(width: 8, height: 8); Text(t).foregroundStyle(Glow.soft); Text("\(Int(v)) g").monospacedDigit() }
            .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weightCard(_ c: CutStats) -> some View {
        let shown = health.weights.filter { $0.day >= Calendar.current.date(byAdding: .day, value: -days, to: day0)! }
        return VStack(alignment: .leading, spacing: 14) {
            header("Weight", "scalemass", health.sources["weight"])
            if let last = health.weights.last {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(last.kg.formatted(.number.precision(.fractionLength(1)))).font(Glow.number(46)); Text("kg").foregroundStyle(Glow.soft)
                    Spacer()
                    if let bf = health.bodyFat { Text("\(bf.formatted(.number.precision(.fractionLength(1))))% body fat").font(.subheadline).foregroundStyle(Glow.soft) }
                }
                if let loss = c.lossPerWeek, let pct = c.lossPct, let pace = c.pace {
                    let (word, color): (String, Color) = switch pace {
                    case _ where goal == .maintain: abs(pct) < 0.25 ? ("Holding steady", Glow.teal) : (loss > 0 ? "Drifting down" : "Drifting up", Glow.amber)
                    case _ where goal == .gain: loss >= 0 ? ("Not gaining yet", Glow.amber) : pct >= -0.5 ? ("Gaining steadily", Glow.teal) : ("Gaining fast, so some will be fat", Glow.amber)
                    case _ where goal == .recomp && loss > 0: pct < 0.25 ? ("Slow, but fine if your lifts are going up", Glow.blue) : pct <= 0.75 ? ("On track", Glow.teal) : ("Fast for getting stronger, so eat a bit more", Glow.amber)
                    case .gaining: ("Going up", Glow.amber)
                    case .slow: ("Slower than the 0.5–1% range", Glow.blue)
                    case .onTrack: ("On track", Glow.teal)
                    case .fast: ("Faster than 1% a week", Glow.coral)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(word).font(.headline.weight(.medium)).foregroundStyle(color)
                        Text("\(abs(loss).formatted(.number.precision(.fractionLength(2)))) kg a week \(loss >= 0 ? "down" : "up"), \(abs(pct).formatted(.number.precision(.fractionLength(1))))% of your weight").font(.subheadline).foregroundStyle(Glow.soft)
                    }
                } else { Text("Your weekly rate shows after four weigh-ins over a week.").font(.subheadline).foregroundStyle(Glow.soft) }
                if let t = goals.goals.targetKg, goal != .maintain, let now = c.trendKg {
                    let left = goal.losing ? now - t : t - now
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text("Goal \(GoalMath.kg(t))").fontWeight(.medium); Spacer(); Text(left > 0 ? "\(GoalMath.kg(left)) to go" : "Reached").foregroundStyle(Glow.soft) }.font(.subheadline.monospacedDigit())
                        GoalBar(fraction: GoalMath.progress(start: goals.goals.startKg, target: t, now: now) ?? 0, color: Glow.amber)
                        if left > 0, let rate = c.lossPerWeek, (goal.losing ? rate : -rate) >= 0.1 {
                            let w = Int((left / abs(rate)).rounded(.up))
                            Text("About \(w) week\(w == 1 ? "" : "s") at your current pace.").font(.footnote).foregroundStyle(Glow.soft)
                        }
                    }
                }
                Picker("Range", selection: $days) { Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90) }.pickerStyle(.segmented)
                if shown.count > 1 {
                    Chart(shown) { w in
                        LineMark(x: .value("Day", w.day), y: .value("kg", w.kg)).interpolationMethod(.monotone).foregroundStyle(Glow.teal).lineStyle(.init(lineWidth: 2, lineCap: .round))
                        PointMark(x: .value("Day", w.day), y: .value("kg", w.kg)).foregroundStyle(Glow.teal).symbolSize(shown.count > 35 ? 0 : 22)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(Glow.soft) } }
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month()).foregroundStyle(Glow.soft) } }
                    .frame(height: 150).animation(.spring(response: 0.6), value: days)
                }
            } else { Text("No weigh-ins in Apple Health yet. Turn on Apple Health in the Renpho app, then weigh yourself.").font(.subheadline).foregroundStyle(Glow.soft) }
        }
        .glowCard()
    }

    private func maintenanceCard(_ c: CutStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Your real maintenance", "equal.circle", nil)
            if let m = c.maintenance, let i = c.averageIntake {
                HStack(alignment: .firstTextBaseline, spacing: 5) { CountUp(m, size: 40); Text("kcal a day").foregroundStyle(Glow.soft) }
                Text("You’ve averaged \(Int(i).formatted()) kcal on fully logged days. This is worked out from that and how your weight actually moved over four weeks.").font(.subheadline).foregroundStyle(Glow.soft)
            } else {
                Text("After about two weeks of food and weigh-ins, this works out how much you really burn. It corrects itself as you go.").font(.subheadline).foregroundStyle(Glow.soft)
            }
        }
        .glowCard()
    }

    private var bloodCard: some View {
        let markers = bloods.markers
        return VStack(alignment: .leading, spacing: 14) {
            header("Bloods", "drop", nil)
            if markers.isEmpty {
                Text("Add your results to see them next to everything else. Copy the HL7 text from your lab’s page and tap Paste, choose an HL7 or FHIR file, or type them in.").font(.subheadline).foregroundStyle(Glow.soft)
            } else {
                BloodList(markers: markers) { marker = Self.key($0) }
                Button { comparing = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.left.arrow.right").foregroundStyle(Glow.violet).frame(width: 40, height: 40).background(Glow.violet.opacity(0.15), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bloods.tests.count > 1 ? "Compare your \(bloods.tests.count) tests" : "Add another test to compare").font(.subheadline.weight(.semibold))
                            Text("Next to your weight, food and training").font(.footnote).foregroundStyle(Glow.soft)
                        }
                        Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(Glow.soft)
                    }
                    .frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                Text("Compared with the range printed by your lab. Ask your doctor what any result means for you.").font(.footnote).foregroundStyle(Glow.soft)
            }
            HStack(spacing: 10) {
                small("Paste", "doc.on.clipboard") { paste() }
                small("File", "square.and.arrow.down") { importing = true }
                small("Type", "plus") { adding = true }
            }
        }
        .glowCard()
    }
    static func key(_ r: BloodResult) -> String { BloodMarker.key(r) }
    private func small(_ t: String, _ i: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Label(t, systemImage: i).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46).background(Color.white.opacity(0.08), in: Capsule()) }
            .buttonStyle(PressStyle())
    }
    private func header(_ t: String, _ icon: String, _ source: String?) -> some View {
        HStack { Label(t, systemImage: icon).font(.headline.weight(.medium)).labelStyle(TintedLabel(color: Glow.teal)); Spacer(); if let source { Text(source).font(.footnote).foregroundStyle(Glow.soft) } }
    }
}

struct CountUp: View {
    let target: Double; let size: CGFloat
    @State private var v = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(_ t: Double, size: CGFloat) { target = t; self.size = size }
    var body: some View {
        CountingNumber(value: v, size: size)
            .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.9)) { v = target } }
            .onChange(of: target) { _, n in withAnimation(reduceMotion ? nil : .easeOut(duration: 0.5)) { v = n } }
    }
}

struct GoalBar: View {
    let fraction: Double; let color: Color
    @State private var f = 0.0
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Color.white.opacity(0.08))
            Capsule().fill(color).frame(width: g.size.width * min(1, max(0, f)))
        }
        .frame(height: 10)
        .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.8)) { f = fraction } }
        .onChange(of: fraction) { _, n in withAnimation { f = n } }
    }
}

struct BloodTag: View {
    let status: BloodResult.Status
    var body: some View {
        switch status {
        case .low: Label("Below range", systemImage: "arrow.down").font(.caption).foregroundStyle(Glow.amber)
        case .high: Label("Above range", systemImage: "arrow.up").font(.caption).foregroundStyle(Glow.amber)
        case .inRange: Label("In range", systemImage: "checkmark").font(.caption).foregroundStyle(Glow.teal)
        case .noRange: Text("No range given").font(.caption).foregroundStyle(Glow.soft)
        }
    }
}

private struct BloodDetail: View {
    let key: String
    @ObservedObject var bloods: BloodStore
    let health: HealthReader
    @State private var history = HealthHistory()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let list = bloods.markers.first { BodyView.key($0.results[0]) == key }?.results ?? []
        NavigationStack {
            List {
                if let r = list.first {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) { Text(r.valueText).font(Glow.number(46)); Text(r.unit).foregroundStyle(Glow.soft); Spacer(); BloodTag(status: r.status) }
                        RangeBar(now: r, before: list.dropFirst().first, numbers: true)
                        if let about = BloodGroup.find(r.name).about { Text(about).font(.subheadline).foregroundStyle(Glow.soft) }
                    }
                    .listRowBackground(Glow.card)
                }
                if list.count > 1 {
                    Chart(list) { r in
                        if let lo = r.low, let hi = r.high, r.id == list[0].id { RectangleMark(yStart: .value("Low", lo), yEnd: .value("High", hi)).foregroundStyle(Glow.teal.opacity(0.1)) }
                        LineMark(x: .value("Date", r.date), y: .value(r.unit, r.value)).foregroundStyle(Glow.teal)
                        PointMark(x: .value("Date", r.date), y: .value(r.unit, r.value)).foregroundStyle(Glow.teal)
                    }
                    .chartYScale(domain: .automatic(includesZero: false)).frame(height: 170)
                    .chartXScale(domain: list[list.count - 1].date.addingTimeInterval(-15 * 86400)...list[0].date.addingTimeInterval(15 * 86400))
                    .listRowBackground(Glow.card)
                    let kg = list.compactMap { r in TestContext(day: Calendar.current.startOfDay(for: r.date), history: history, note: bloods.note(r.date)).kg.map { WeighIn(day: r.date, kg: $0) } }
                    if kg.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Your weight at each test, in kg").font(.footnote).foregroundStyle(Glow.soft)
                            Chart(kg) { w in
                                LineMark(x: .value("Date", w.day), y: .value("kg", w.kg)).foregroundStyle(Glow.violet)
                                PointMark(x: .value("Date", w.day), y: .value("kg", w.kg)).foregroundStyle(Glow.violet)
                            }
                            .chartYScale(domain: .automatic(includesZero: false)).frame(height: 110)
                            .chartXScale(domain: list[list.count - 1].date.addingTimeInterval(-15 * 86400)...list[0].date.addingTimeInterval(15 * 86400))
                        }
                        .listRowBackground(Glow.card)
                    }
                }
                ForEach(list) { r in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(r.date.formatted(date: .long, time: .omitted))
                            if let t = r.rangeText { Text("Lab range \(t) \(r.unit)").font(.footnote).foregroundStyle(Glow.soft) }
                        }
                        Spacer()
                        VStack(alignment: .trailing) { Text("\(r.valueText) \(r.unit)").monospacedDigit(); BloodTag(status: r.status) }
                    }
                    .listRowBackground(Glow.card)
                }
                .onDelete { idx in idx.map { list[$0] }.forEach(bloods.delete) }
            }
            .task { if let first = list.last?.date { history = await health.history(since: first) } }
            .scrollContentBackground(.hidden).background(GlowBackground(tint: Glow.teal))
            .navigationTitle(list.first?.name ?? "").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Glow.teal) } }
        }
    }
}

private struct AddBlood: View {
    let onSave: (BloodResult) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var value = ""
    @State private var unit = ""
    @State private var range = ""
    @State private var date = Date()
    /// Accepts a comma as the decimal point, as many keyboards type it.
    private var parsed: (String, Double)? { BloodImport.number(value.replacingOccurrences(of: ",", with: ".")) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Test, such as Ferritin", text: $name)
                    TextField("Result", text: $value).keyboardType(.numbersAndPunctuation)
                    TextField("Unit, such as µg/L", text: $unit).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Lab range, such as 30-400", text: $range).keyboardType(.numbersAndPunctuation)
                    DatePicker("Date taken", selection: $date, in: ...Date(), displayedComponents: .date)
                } footer: { Text("Copy these from your lab report. Stays on this iPhone.") }
            }
            .scrollContentBackground(.hidden).background(GlowBackground(tint: Glow.teal))
            .navigationTitle("Add a result").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let (q, v) = parsed else { return }
                        let (lo, hi) = BloodImport.range(range.replacingOccurrences(of: ",", with: "."))
                        onSave(.init(date: Calendar.current.startOfDay(for: date), name: name.trimmingCharacters(in: .whitespaces), value: v, qualifier: q,
                                     unit: unit.trimmingCharacters(in: .whitespaces), low: lo, high: hi))
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || parsed == nil)
                }
            }
        }
    }
}
