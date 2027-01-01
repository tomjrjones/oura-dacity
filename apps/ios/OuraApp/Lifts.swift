import Charts
import SwiftUI

/// One heavy set worth remembering, and what you weighed at the time.
struct LiftEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var lift: String
    var date: Date
    var kg: Double
    var reps: Int = 1
    var bodyKg: Double?
    /// The bodyweight is a rough figure, so a real weigh-in near the date replaces it.
    var bodyIsRough: Bool?
}

struct LiftPoint: Identifiable, Equatable {
    let entry: LiftEntry; let body: Double?; let rough: Bool
    var id: UUID { entry.id }
    var ratio: Double? { body.map { entry.kg / $0 } }
}

enum LiftMath {
    /// Heaviest first. Equal bests go by name, or they would swap places on every redraw.
    static func names(_ all: [LiftEntry]) -> [String] {
        var best: [String: Double] = [:]
        for e in all { best[e.lift] = max(best[e.lift] ?? 0, e.kg) }
        return best.keys.sorted { a, b in
            let x = best[a] ?? 0, y = best[b] ?? 0
            return x == y ? a < b : x > y
        }
    }
    static func weighIn(near date: Date, _ weights: [WeighIn]) -> Double? {
        weights.min { abs($0.day.timeIntervalSince(date)) < abs($1.day.timeIntervalSince(date)) }
            .flatMap { abs($0.day.timeIntervalSince(date)) <= 10 * 86400 ? $0.kg : nil }
    }
    static func points(_ all: [LiftEntry], lift: String, weights: [WeighIn]) -> [LiftPoint] {
        all.filter { $0.lift == lift }.sorted { $0.date < $1.date }.map { e in
            if let b = e.bodyKg, e.bodyIsRough != true { return .init(entry: e, body: b, rough: false) }
            if let b = weighIn(near: e.date, weights) { return .init(entry: e, body: b, rough: false) }
            return .init(entry: e, body: e.bodyKg, rough: e.bodyKg != nil)
        }
    }
    /// The next quarter of bodyweight above the best ratio, as a weight on the bar today.
    static func next(best: Double, body: Double) -> (ratio: Double, kg: Double) {
        let r = (floor(best / body * 4 + 1e-9) + 1) / 4
        return (r, r * body)
    }
}

@MainActor
final class LiftStore: ObservableObject {
    static let shared = LiftStore()
    @Published private(set) var all: [LiftEntry]

    private init() {
        all = LocalStore.load([LiftEntry].self, "lifts") ?? []
        #if DEBUG
        if DemoData.active { all = DemoData.lifts
            if CommandLine.arguments.contains("-demoMuscle") {
                for (n, kg) in [("Row", [90.0, 92.5, 92.5, 85, 82.5]), ("Squat", [120, 122.5, 125, 122.5, 125])] {
                    for (d, v) in zip([70.0, 50, 35, 12, 4], kg) { all.append(.init(lift: n, date: Date().addingTimeInterval(-d * 86400), kg: v, reps: 3)) }
                }
            }
            return }
        #endif
        takeImport()
    }
    /// History copied over from a gym log is merged once, then the copy is removed.
    func takeImport() {
        guard !DemoData.active else { return }
        if let new = LocalStore.load([LiftEntry].self, "lifts-import") {
            for e in new where !all.contains(where: { $0.lift == e.lift && $0.kg == e.kg && $0.reps == e.reps && Calendar.current.isDate($0.date, inSameDayAs: e.date) }) { all.append(e) }
            LocalStore.save(all, "lifts")
            LocalStore.remove("lifts-import")
        }
    }
    var names: [String] {
        LiftMath.names(all)
    }
    func add(_ e: LiftEntry) { all.append(e); LocalStore.save(all, "lifts") }
    func delete(_ e: LiftEntry) { all.removeAll { $0.id == e.id }; LocalStore.save(all, "lifts") }
}

struct StrengthCard: View {
    @ObservedObject var store: LiftStore
    let weights: [WeighIn]
    let recovery: Int?
    @State private var lift = ""
    @State private var adding = false
    @State private var listing = false

    private var current: String { store.names.contains(lift) ? lift : store.names.first ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Strength", systemImage: "trophy.fill").font(.headline.weight(.medium)).labelStyle(TintedIcon(color: Glow.amber))
                Spacer()
                Button { adding = true } label: { Label("Log a lift", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minHeight: 44) }.buttonStyle(.plain)
            }
            if store.all.isEmpty {
                Text("Add your best lifts to see them against your bodyweight.").font(.subheadline).foregroundStyle(Glow.soft)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(store.names, id: \.self) { n in
                            Button { withAnimation(.spring(response: 0.4)) { lift = n } } label: {
                                Text(n).font(.subheadline.weight(.medium)).foregroundStyle(n == current ? Glow.hex(0x0b0f18) : Glow.text)
                                    .padding(.horizontal, 14).frame(minHeight: 36)
                                    .background(n == current ? AnyShapeStyle(Glow.brand) : AnyShapeStyle(Color.white.opacity(0.07)), in: Capsule())
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(n == current ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
                detail(LiftMath.points(store.all, lift: current, weights: weights))
            }
        }
        .foregroundStyle(Glow.text).glowCard()
        .sheet(isPresented: $adding) { AddLift(store: store, names: store.names, lift: current) }
        .sheet(isPresented: $listing) { LiftList(store: store, lift: current, weights: weights) }
    }

    @ViewBuilder private func detail(_ pts: [LiftPoint]) -> some View {
        if let best = pts.max(by: { ($0.entry.kg, $0.entry.reps) < ($1.entry.kg, $1.entry.reps) }) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(best.entry.kg.formatted()).font(Glow.number(46)).contentTransition(.numericText())
                        Text(best.entry.reps > 1 ? "kg × \(best.entry.reps)" : "kg").foregroundStyle(Glow.soft)
                    }
                    Text("Best, \(best.entry.date.formatted(.dateTime.day().month().year()))").font(.footnote).foregroundStyle(Glow.soft)
                }
                Spacer()
                if let r = best.ratio {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(best.rough ? "~" : "")\(r.formatted(.number.precision(.fractionLength(2))))×").font(Glow.number(34)).foregroundStyle(Glow.amber).contentTransition(.numericText())
                        Text("bodyweight").font(.footnote).foregroundStyle(Glow.soft)
                    }
                }
            }
            let known = pts.filter { $0.ratio != nil }
            if known.count > 1 {
                Chart(known) { p in
                    LineMark(x: .value("Date", p.entry.date), y: .value("Times bodyweight", p.ratio ?? 0))
                        .foregroundStyle(Glow.amber).lineStyle(.init(lineWidth: 2, lineCap: .round)).interpolationMethod(.monotone)
                    PointMark(x: .value("Date", p.entry.date), y: .value("Times bodyweight", p.ratio ?? 0))
                        .foregroundStyle(Glow.amber).symbolSize(p.id == best.id ? 110 : 42)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel { if let d = v.as(Double.self) { Text("\(d.formatted(.number.precision(.fractionLength(0...2))))×") } }.foregroundStyle(Glow.soft)
                } }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)).foregroundStyle(Glow.soft) } }
                .frame(height: 150)
                .accessibilityLabel("\(best.entry.lift) relative to bodyweight over time")
            }
            if let first = known.first, let b0 = first.body, let b1 = best.body, first.id != best.id, b0 - b1 >= 2, best.entry.kg >= first.entry.kg {
                let up = best.entry.kg - first.entry.kg
                Text("\(up < 0.5 ? "Same weight" : "\(up.formatted(.number.precision(.fractionLength(0...1)))) kg more") on the bar at \((b0 - b1).formatted(.number.precision(.fractionLength(0)))) kg lighter.").font(.subheadline.weight(.medium)).foregroundStyle(Glow.teal)
            }
            if let g = GoalStore.shared.goals.lifts[best.entry.lift] {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("Goal \(GoalMath.kg(g))").fontWeight(.medium); Spacer(); Text(g > best.entry.kg ? "\(GoalMath.kg(g - best.entry.kg)) to go" : "Reached").foregroundStyle(Glow.soft) }.font(.subheadline.monospacedDigit())
                    GoalBar(fraction: best.entry.kg / g, color: Glow.amber)
                }
            }
            if let body = weights.last?.kg ?? best.body {
                let n = LiftMath.next(best: best.entry.kg, body: body)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Next: \(n.ratio.formatted())× bodyweight").font(.subheadline.weight(.medium))
                    Text("\(n.kg.formatted(.number.precision(.fractionLength(0)))) kg at your current \(body.formatted(.number.precision(.fractionLength(0...1)))) kg. \(advice)").font(.footnote).foregroundStyle(Glow.soft)
                }
            }
            Button("See all \(pts.count)") { listing = true }.font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minHeight: 44).buttonStyle(.plain)
        }
    }
    private var advice: String {
        guard let recovery else { return "Save max attempts for days you feel fresh." }
        return recovery < 60 ? "Not today: your recovery is \(recovery)." : recovery >= 80 ? "Recovery is \(recovery), so today suits heavy work." : "Recovery is \(recovery): train, but leave a rep in the tank."
    }
}

struct TintedIcon: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8) { configuration.icon.foregroundStyle(color); configuration.title } }
}

private struct LiftList: View {
    @ObservedObject var store: LiftStore
    let lift: String; let weights: [WeighIn]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(LiftMath.points(store.all, lift: lift, weights: weights).reversed()) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(p.entry.kg.formatted()) kg\(p.entry.reps > 1 ? " × \(p.entry.reps)" : "")").font(.body.weight(.medium))
                            Text(p.entry.date.formatted(date: .abbreviated, time: .omitted)).font(.footnote).foregroundStyle(Glow.soft)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(p.ratio.map { "\($0.formatted(.number.precision(.fractionLength(2))))×" } ?? "–").monospacedDigit()
                            Text(p.body.map { "\(p.rough ? "about " : "")\($0.formatted(.number.precision(.fractionLength(0...1)))) kg" } ?? "No bodyweight").font(.footnote).foregroundStyle(Glow.soft)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                    .swipeActions { Button("Delete", role: .destructive) { store.delete(p.entry) } }
                }
            }
            .scrollContentBackground(.hidden).background(GlowBackground(tint: Glow.amber)).foregroundStyle(Glow.text)
            .navigationTitle(lift).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Glow.teal) } }
        }
    }
}

private struct AddLift: View {
    @ObservedObject var store: LiftStore
    let names: [String]
    @State var lift: String
    @State private var kg: Double?
    @State private var reps = 1
    @State private var body_: Double?
    @State private var date = Date()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Lift, such as Deadlift", text: $lift).textInputAutocapitalization(.words)
                    LabeledContent("Weight (kg)") { TextField("0", value: $kg, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    Stepper("Reps: \(reps)", value: $reps, in: 1...12)
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    LabeledContent("Bodyweight (kg)") { TextField("From your scales", value: $body_, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                } footer: { Text("Log your heaviest set, even when it isn’t a PB, so muscle guard can keep watch. Leave bodyweight empty to use your nearest weigh-in.") }
                .listRowBackground(Color.white.opacity(0.05))
            }
            .scrollContentBackground(.hidden).background(GlowBackground(tint: Glow.amber)).foregroundStyle(Glow.text)
            .navigationTitle("Log a lift").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let name = lift.trimmingCharacters(in: .whitespaces)
                        let same = names.first { $0.caseInsensitiveCompare(name) == .orderedSame }
                        store.add(.init(lift: same ?? name, date: date, kg: kg ?? 0, reps: reps, bodyKg: body_)); dismiss()
                    }
                    .disabled(lift.trimmingCharacters(in: .whitespaces).isEmpty || (kg ?? 0) <= 0 || (body_.map { $0 < 30 } ?? false))
                }
            }
        }
    }
}
