import Charts
import SwiftUI

struct BloodCompareView: View {
    @ObservedObject var bloods: BloodStore
    let health: HealthReader
    let male: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var history = HealthHistory()
    @State private var from: Date?
    @State private var to: Date?
    @State private var editing: BloodTest?
    @State private var showSteady = false

    private var tests: [BloodTest] { bloods.tests }
    private var new: BloodTest? { tests.first { $0.day == to } ?? tests.first }
    private var old: BloodTest? { tests.first { $0.day == from && $0.day != new?.day } ?? tests.first { $0.day < (new?.day ?? .distantPast) } ?? tests.first { $0.day != new?.day } }
    private func context(_ t: BloodTest) -> TestContext { TestContext(day: t.day, history: history, note: bloods.note(t.day)) }
    private func label(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year()) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageTitle("Blood tests")
                    if let new, let old { compare(old, new) }
                    else if let new { single(new) }
                }
                .foregroundStyle(Glow.text).padding(.horizontal, 18).padding(.bottom, 40)
            }
            .scrollIndicators(.hidden).demoScrolledToEnd().background(GlowBackground(tint: Glow.violet))
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Glow.teal) }
                if let new, let old {
                    ToolbarItem(placement: .cancellationAction) { ShareLink(item: summary(old, new)) { Label("Share", systemImage: "square.and.arrow.up") }.tint(Glow.teal) }
                }
            }
            .sheet(item: $editing) { t in EditBloodTest(test: t, found: TestContext(day: t.day, history: history, note: nil).kg, bloods: bloods) }
            .task(id: tests.last?.day) { if let first = tests.last?.day { history = await health.history(since: first) } }
        }
    }

    @ViewBuilder private func single(_ t: BloodTest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("One test so far").font(.headline.weight(.medium))
            Text("Add another and this page shows what changed, next to your weight, food and training at the time. Older tests are useful too: paste each one in the same way.").font(.subheadline).foregroundStyle(Glow.soft)
        }
        .glowCard().rise(0)
        testRow(t).glowCard().rise(1)
    }

    @ViewBuilder private func compare(_ old: BloodTest, _ new: BloodTest) -> some View {
        let a = context(old), b = context(new)
        let changes = BloodInsight.changes(old, new)
        HStack(spacing: 10) {
            picker("From", old.day, avoid: new.day) { from = $0 }
            Image(systemName: "arrow.right").foregroundStyle(Glow.soft)
            picker("To", new.day, avoid: old.day) { to = $0 }
        }
        .rise(0)
        VStack(alignment: .leading, spacing: 14) {
            Text("What was different").font(.headline.weight(.medium))
            row("Weight", a.kg, b.kg, "kg", 1)
            row("Calories", a.food?.kcal, b.food?.kcal, "kcal", 0)
            row("Protein", a.food?.protein, b.food?.protein, "g", 0)
            row("Carbs", a.food?.carbs, b.food?.carbs, "g", 0)
            row("Fat", a.food?.fat, b.food?.fat, "g", 0)
            row("Training", a.sessions, b.sessions, "a week", 1)
            Text("Weight is from that week. Food and training are daily and weekly averages over the four weeks before each test, where they were logged.").font(.footnote).foregroundStyle(Glow.soft)
            if a.kg == nil || b.kg == nil {
                Button { editing = a.kg == nil ? old : new } label: { Label("Add your weight on \(label(a.kg == nil ? old.day : new.day))", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minHeight: 44) }.buttonStyle(.plain)
            }
        }
        .glowCard().rise(1)

        if !changes.isEmpty { headline(changes).glowCard().rise(2) }
        if changes.isEmpty {
            Text("These two tests have no markers in common, so there’s nothing to compare.").font(.subheadline).foregroundStyle(Glow.soft).glowCard()
        }
        ForEach(BloodChange.Kind.allCases, id: \.self) { kind in
            let list = changes.filter { $0.kind == kind }
            if !list.isEmpty {
                let folded = kind == .steady && !showSteady
                VStack(alignment: .leading, spacing: 14) {
                    Button { if kind == .steady { withAnimation(.spring(response: 0.4)) { showSteady.toggle() } } } label: {
                        HStack {
                            Text(kind.title).font(.headline.weight(.medium)); Spacer()
                            Text("\(list.count)").monospacedDigit().foregroundStyle(Glow.soft)
                            if kind == .steady { Image(systemName: "chevron.down").font(.caption).foregroundStyle(Glow.soft).rotationEffect(.degrees(showSteady ? 180 : 0)) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).allowsHitTesting(kind == .steady)
                    if !folded {
                        ForEach(list) { c in
                            changeRow(c, BloodInsight.notes(c, from: a, to: b, test: new.results, male: male))
                            if c.id != list.last?.id { Divider().overlay(Glow.line) }
                        }
                    }
                }
                .glowCard().rise(2)
            }
        }
        Text("Two tests can show what changed together, not what caused it. Time of day, fasting, illness, medication and hard training just before a test all matter too.").font(.footnote).foregroundStyle(Glow.soft).padding(.horizontal, 4)
        Text("Your tests").font(.title3.weight(.medium)).padding(.top, 10)
        VStack(spacing: 14) { ForEach(tests) { t in testRow(t); if t.id != tests.last?.id { Divider().overlay(Glow.line) } } }.glowCard()
    }

    private func headline(_ all: [BloodChange]) -> some View {
        let back = all.filter { $0.kind == .nowInside }.count, out = all.filter { $0.kind == .nowOutside }.count, still = all.filter { $0.kind == .stillOutside }.count
        return VStack(alignment: .leading, spacing: 12) {
            Text("In short").font(.headline.weight(.medium))
            HStack(alignment: .top) { count(back, "back in range", Glow.teal); count(out, "newly outside", Glow.amber); count(still, "still outside", Glow.blue) }
            HStack(spacing: 14) {
                HStack(spacing: 6) { Circle().strokeBorder(Glow.soft, lineWidth: 2).frame(width: 10, height: 10); Text("Before") }
                HStack(spacing: 6) { Circle().fill(Glow.teal).frame(width: 11, height: 11); Text("Now") }
                HStack(spacing: 6) { Capsule().fill(Glow.teal.opacity(0.38)).frame(width: 22, height: 6); Text("Lab’s range") }
            }
            .font(.caption).foregroundStyle(Glow.soft)
        }
    }
    private func count(_ n: Int, _ t: String, _ c: Color) -> some View {
        VStack(spacing: 2) { Text("\(n)").font(Glow.number(30)).foregroundStyle(c); Text(t).font(.caption).foregroundStyle(Glow.soft) }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func picker(_ title: String, _ day: Date, avoid: Date, _ pick: @escaping (Date) -> Void) -> some View {
        Menu {
            ForEach(tests.filter { $0.day != avoid }) { t in Button(label(t.day)) { withAnimation { from = old?.day; to = new?.day; pick(t.day) } } }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote).foregroundStyle(Glow.soft)
                HStack { Text(label(day)).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 2); Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(Glow.soft) }
            }
            .foregroundStyle(Glow.text).padding(.horizontal, 14).padding(.vertical, 10).background(Glow.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func row(_ name: String, _ x: Double?, _ y: Double?, _ unit: String, _ places: Int) -> some View {
        func f(_ v: Double?) -> String { v.map { $0.formatted(.number.precision(.fractionLength(0...places))) } ?? "–" }
        return HStack(alignment: .firstTextBaseline) {
            Text(name).font(.subheadline); Spacer()
            Text(f(x)).foregroundStyle(Glow.soft); Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Glow.soft)
            Text("\(f(y)) \(y == nil ? "" : unit)")
            Text(x != nil && y != nil ? (y! - x!).formatted(.number.precision(.fractionLength(0...places)).sign(strategy: .always(includingZero: false))) : "").foregroundStyle(Glow.violet).frame(width: 58, alignment: .trailing)
        }
        .font(.subheadline.monospacedDigit())
    }

    private func changeRow(_ c: BloodChange, _ notes: [BloodInsight.Note]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) { Text(c.new.name); BloodTag(status: c.new.status) }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 6) { Text(c.old.valueText).foregroundStyle(Glow.soft); Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Glow.soft); Text(c.new.valueText).fontWeight(.medium) }.monospacedDigit()
                    Text([c.percent.map { "\(Int($0.rounded()).formatted(.number.sign(strategy: .always(includingZero: false))))%" }, c.new.unit].compactMap { $0 }.joined(separator: "  ")).font(.footnote).foregroundStyle(Glow.soft)
                }
            }
            RangeBar(now: c.new, before: c.old, numbers: true)
            ForEach(notes, id: \.text) { n in
                Label { Text(n.text).font(.footnote).foregroundStyle(Glow.text.opacity(0.85)) } icon: { Image(systemName: n.fits ? "link" : "questionmark.circle").font(.footnote).foregroundStyle(n.fits ? Glow.teal : Glow.amber) }
                    .padding(11).frame(maxWidth: .infinity, alignment: .leading).background((n.fits ? Glow.teal : Glow.amber).opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func testRow(_ t: BloodTest) -> some View {
        Button { editing = t } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label(t.day)).font(.body.weight(.medium))
                    Text("\(t.results.count) results, \(t.outside) outside range" + (context(t).kg.map { ", \($0.formatted(.number.precision(.fractionLength(0...1)))) kg" } ?? "")).font(.footnote).foregroundStyle(Glow.soft)
                    if let n = bloods.note(t.day)?.text, !n.isEmpty { Text(n).font(.footnote).foregroundStyle(Glow.soft).multilineTextAlignment(.leading) }
                }
                Spacer(); Image(systemName: "pencil").foregroundStyle(Glow.teal)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Plain text for a doctor. Carries no name or date of birth.
    private func summary(_ old: BloodTest, _ new: BloodTest) -> String {
        let a = context(old), b = context(new)
        func f(_ v: Double?, _ u: String) -> String { v.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) \(u)" } ?? "not recorded" }
        var out = ["Blood tests: \(label(old.day)) to \(label(new.day))", "",
                   "Weight: \(f(a.kg, "kg")) to \(f(b.kg, "kg"))", "Calories a day, 4 weeks before: \(f(a.food?.kcal, "kcal")) to \(f(b.food?.kcal, "kcal"))",
                   "Protein a day: \(f(a.food?.protein, "g")) to \(f(b.food?.protein, "g"))", "Training a week: \(f(a.sessions, "sessions")) to \(f(b.sessions, "sessions"))"]
        for t in [old, new] { if let n = bloods.note(t.day)?.text, !n.isEmpty { out.append("Note, \(label(t.day)): \(n)") } }
        for kind in BloodChange.Kind.allCases {
            let list = BloodInsight.changes(old, new).filter { $0.kind == kind }
            guard !list.isEmpty else { continue }
            out += ["", kind.title.uppercased()] + list.map { "\($0.new.name): \($0.old.valueText) to \($0.new.valueText) \($0.new.unit)" + ($0.new.rangeText.map { " (range \($0))" } ?? "") }
        }
        return out.joined(separator: "\n")
    }
}

private struct EditBloodTest: View {
    let test: BloodTest
    let found: Double?
    @ObservedObject var bloods: BloodStore
    @State private var kg: Double?
    @State private var text = ""
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Weight (kg)") { TextField(found.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "Not recorded", value: $kg, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    TextField("Notes, such as cutting, ill, fasted, medication", text: $text, axis: .vertical).lineLimit(2...5)
                } footer: { Text(found == nil ? "Apple Health has no weigh-in near this date, so add what you remember." : "Leave the weight empty to use the one from Apple Health.") }
                .listRowBackground(Glow.card)
                Section { Button("Delete this test", role: .destructive) { confirm = true } }.listRowBackground(Glow.card)
            }
            .scrollContentBackground(.hidden).background(GlowBackground(tint: Glow.violet)).foregroundStyle(Glow.text)
            .navigationTitle(test.day.formatted(date: .abbreviated, time: .omitted)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { bloods.setNote(.init(day: test.day, kg: kg, text: text.trimmingCharacters(in: .whitespacesAndNewlines))); dismiss() }.disabled(kg.map { $0 < 30 || $0 > 400 } ?? false) }
            }
            .confirmationDialog("Delete all \(test.results.count) results from this test?", isPresented: $confirm, titleVisibility: .visible) { Button("Delete", role: .destructive) { bloods.deleteTest(test.day); dismiss() } }
            .onAppear { let n = bloods.note(test.day); kg = n?.kg; text = n?.text ?? "" }
        }
    }
}
