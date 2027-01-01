import SwiftUI

struct CaffeineEntry: Codable, Identifiable, Equatable { var id = UUID(); var at: Date; var name: String; var mg: Double }

enum CaffeineMath {
    /// The usual guide for a healthy adult in a day.
    static let guide = 400.0
    /// Half is cleared in about five hours. People vary a lot, roughly three to seven.
    static let halfLife = 5.0 * 3600
    static let drinks: [(name: String, mg: Double, icon: String)] = [("Pre-workout", 200, "dumbbell.fill"), ("Energy drink", 80, "bolt.fill"), ("Instant coffee", 100, "cup.and.saucer.fill"), ("Filter coffee", 140, "mug.fill"), ("Espresso", 65, "cup.and.saucer"),
                                                                     ("Tea", 75, "leaf.fill"), ("Cola", 40, "waterbottle.fill")]
    static func mg(_ name: String) -> Double { UserDefaults.standard.object(forKey: "caffeine.mg." + name) as? Double ?? drinks.first { $0.name == name }?.mg ?? 0 }
    static func left(_ all: [CaffeineEntry], at t: Date) -> Double {
        all.filter { $0.at <= t }.map { $0.mg * pow(0.5, t.timeIntervalSince($0.at) / halfLife) }.reduce(0, +)
    }
    static func isLate(_ d: Date, calendar: Calendar = .current) -> Bool { !(4..<14).contains(calendar.component(.hour, from: d)) }
}

@MainActor
final class CaffeineStore: ObservableObject {
    static let shared = CaffeineStore()
    @Published private(set) var all: [CaffeineEntry]
    private init() {
        all = LocalStore.load([CaffeineEntry].self, "caffeine") ?? []
        #if DEBUG
        if DemoData.active { let d = Calendar.current.startOfDay(for: Date()); all = [.init(at: d.addingTimeInterval(8 * 3600), name: "Filter coffee", mg: 140), .init(at: d.addingTimeInterval(11 * 3600), name: "Tea", mg: 75)] }
        #endif
    }
    var today: [CaffeineEntry] { all.filter { TagStore.current($0.at) == TagStore.current() } }
    func add(_ name: String, _ mg: Double, at: Date = Date()) {
        all.append(.init(at: at, name: name, mg: mg)); save()
        let day = TagStore.current(at)
        if CaffeineMath.isLate(at), !TagStore.shared.tags(day).contains(.caffeine) { TagStore.shared.toggle(.caffeine, on: day) }
    }
    func undo() { if let last = today.last { all.removeAll { $0.id == last.id }; save() } }
    private func save() { if !DemoData.active { LocalStore.save(all, "caffeine") } }
}

struct CaffeineCard: View {
    @ObservedObject private var store = CaffeineStore.shared
    @State private var editing = false
    var body: some View {
        let total = store.today.map(\.mg).reduce(0, +), now = Date()
        let c = LocalStore.load(CoachContext.self, "coach-context")
        let bed = Calendar.current.startOfDay(for: now.addingTimeInterval(-4 * 3600)).addingTimeInterval(Double(Reminders.bedtime(wake: c?.wake, issues: GoalStore.shared.goals.sleep)) * 60)
        let left = CaffeineMath.left(store.all, at: max(now, bed))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Caffeine", systemImage: "cup.and.saucer.fill").font(.headline.weight(.medium)).labelStyle(TintedLabel(color: Glow.amber)); Spacer()
                if total > 0 { Button("Undo") { withAnimation(.snappy) { store.undo() } }.font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minWidth: 44, minHeight: 44).buttonStyle(.plain) }
            }
            if total > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 5) { Text("\(Int(total))").font(Glow.number(36)).contentTransition(.numericText()); Text("of \(Int(CaffeineMath.guide)) mg").foregroundStyle(Glow.soft) }
                GoalBar(fraction: total / CaffeineMath.guide, color: total > CaffeineMath.guide ? Glow.coral : Glow.amber)
                Text(total > CaffeineMath.guide ? "That’s over the usual daily guide for adults." : left >= 50 ? "About \(Int((left / 5).rounded() * 5)) mg could still be active at bedtime." : "Most of it should have worn off by bedtime.").font(.subheadline).foregroundStyle(Glow.soft)
            } else { Text("Tap what you had, when you have it.").font(.subheadline).foregroundStyle(Glow.soft) }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(CaffeineMath.drinks, id: \.name) { d in
                        Button { withAnimation(.snappy) { store.add(d.name, CaffeineMath.mg(d.name)) } } label: {
                            Label("\(d.name) \(Int(CaffeineMath.mg(d.name)))", systemImage: d.icon).font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 44).background(Color.white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(PressStyle()).accessibilityLabel("Add \(d.name), \(Int(CaffeineMath.mg(d.name))) milligrams")
                    }
                }
            }
            .scrollIndicators(.hidden)
            Button("Set the mg in yours") { editing = true }.font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minHeight: 44).buttonStyle(.plain)
        }
        .sheet(isPresented: $editing) { CaffeineAmounts() }
        .foregroundStyle(Glow.text).glowCard().sensoryFeedback(.impact(weight: .light), trigger: store.all.count)
    }
}

/// Brands differ a lot, so the label wins over the defaults.
private struct CaffeineAmounts: View {
    @Environment(\.dismiss) private var dismiss
    @State private var mg = Dictionary(uniqueKeysWithValues: CaffeineMath.drinks.map { ($0.name, CaffeineMath.mg($0.name)) })
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CaffeineMath.drinks, id: \.name) { d in
                        LabeledContent {
                            HStack(spacing: 5) {
                                TextField("mg", value: Binding(get: { mg[d.name] ?? d.mg }, set: { mg[d.name] = min(600, max(1, $0)) }), format: .number.precision(.fractionLength(0)))
                                    .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 64)
                                Text("mg").foregroundStyle(Glow.soft)
                            }
                        } label: { Label(d.name, systemImage: d.icon) }
                    }
                } footer: { Text("Use the caffeine per serving on the label. For pre-workout, that’s per scoop, so double it if you take two.") }
            }
            .navigationTitle("Caffeine in yours").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { for (k, v) in mg { UserDefaults.standard.set(v, forKey: "caffeine.mg." + k) }; dismiss() } }
            }
        }
    }
}
