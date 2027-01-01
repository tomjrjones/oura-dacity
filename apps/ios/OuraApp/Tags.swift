import SwiftUI

enum DayTag: String, Codable, CaseIterable, Identifiable {
    case alcohol, caffeine, meal, refeed, stress, ill, travel
    var id: String { rawValue }
    var title: String {
        switch self {
        case .alcohol: "Alcohol"; case .caffeine: "Late caffeine"; case .meal: "Late meal"; case .refeed: "Refeed day"
        case .stress: "Stressful day"; case .ill: "Feeling ill"; case .travel: "Travel"
        }
    }
    var icon: String {
        switch self {
        case .alcohol: "wineglass"; case .caffeine: "cup.and.saucer"; case .meal: "fork.knife"; case .refeed: "flame"
        case .stress: "bolt"; case .ill: "facemask"; case .travel: "airplane"
        }
    }
}

/// How nights after a tag differed from nights after ordinary days.
struct TagEffect: Identifiable, Equatable {
    static let needed = 3, ordinary = 5
    let tag: DayTag; let nights: Int
    var hrvPct: Int?, rhr: Int?, score: Int?
    var id: String { tag.rawValue }
    var ready: Bool { hrvPct != nil }

    static func all(_ log: [String: [DayTag]], _ s: Summary) -> [TagEffect] {
        // Before the first tag, an empty day only means nobody was logging yet.
        guard let first = log.filter({ !$0.value.isEmpty }).keys.min() else { return [] }
        let nights = Recovery.usable(s).map { (tags: log[TagStore.shift($0.day, by: -1)] ?? [], eve: TagStore.shift($0.day, by: -1), n: $0.night) }.filter { $0.eve >= first }
        let plain = nights.filter { $0.tags.isEmpty }.map(\.n)
        func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
        return DayTag.allCases.compactMap { tag in
            // A night of illness would swamp whatever else was logged that day.
            let with = nights.filter { $0.tags.contains(tag) && (tag == .ill || !$0.tags.contains(.ill)) }.map(\.n)
            guard log.values.contains(where: { $0.contains(tag) }) else { return nil }
            var e = TagEffect(tag: tag, nights: with.count)
            guard with.count >= needed, plain.count >= ordinary else { return e }
            if let a = mean(with.compactMap(\.hrv_ms)), let b = mean(plain.compactMap(\.hrv_ms)), b > 0 { e.hrvPct = Int(((a - b) / b * 100).rounded()) }
            if let a = mean(with.compactMap(\.rhr)), let b = mean(plain.compactMap(\.rhr)) { e.rhr = Int((a - b).rounded()) }
            if let a = mean(with.compactMap { $0.sleep_score?.score }), let b = mean(plain.compactMap { $0.sleep_score?.score }) { e.score = Int((a - b).rounded()) }
            return e
        }
    }
}

@MainActor
final class TagStore: ObservableObject {
    static let shared = TagStore()
    @Published private(set) var log: [String: [DayTag]]
    private init() {
        log = LocalStore.load([String: [DayTag]].self, "tags") ?? [:]
        #if DEBUG
        if DemoData.active { log = DemoData.tags }
        #endif
    }
    nonisolated static func ymd(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    nonisolated static func shift(_ day: String, by n: Int) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        guard p.count == 3, let d = c.date(from: DateComponents(year: p[0], month: p[1], day: p[2])), let e = c.date(byAdding: .day, value: n, to: d) else { return day }
        return ymd(e, calendar: c)
    }
    /// A drink at 1am belongs to the evening before.
    nonisolated static func current(_ now: Date = Date()) -> String { ymd(now.addingTimeInterval(-4 * 3600)) }
    func tags(_ day: String) -> [DayTag] { log[day] ?? [] }
    func toggle(_ t: DayTag, on day: String) {
        var v = log[day] ?? []
        if let i = v.firstIndex(of: t) { v.remove(at: i) } else { v.append(t) }
        log[day] = v.isEmpty ? nil : v
        if !DemoData.active { LocalStore.save(log, "tags") }
    }
}

struct TagChips: View {
    @ObservedObject var store: TagStore
    let day: String
    var wrap = false
    var body: some View {
        if wrap { LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) { chips } }
        else { ScrollView(.horizontal) { HStack(spacing: 8) { chips } }.scrollIndicators(.hidden) }
    }
    private var chips: some View {
        ForEach(DayTag.allCases) { t in
            let on = store.tags(day).contains(t)
            Button { withAnimation(.spring(response: 0.3)) { store.toggle(t, on: day) } } label: {
                Label(t.title, systemImage: on ? "checkmark" : t.icon).font(.subheadline.weight(.medium)).foregroundStyle(on ? Glow.hex(0x0b0f18) : Glow.text)
                    .padding(.horizontal, 14).frame(minHeight: 44).frame(maxWidth: wrap ? .infinity : nil)
                    .background(on ? AnyShapeStyle(Glow.brand) : AnyShapeStyle(Color.white.opacity(0.07)), in: Capsule())
            }
            .buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

struct TagCard: View {
    let s: Summary
    @ObservedObject private var store = TagStore.shared
    @State private var open = CommandLine.arguments.contains("-demoTags")
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Anything today?").font(.headline.weight(.medium)); Spacer()
                Button("What they do") { open = true }.font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minHeight: 44).buttonStyle(.plain)
            }
            TagChips(store: store, day: TagStore.current())
        }
        .foregroundStyle(Glow.text).glowCard()
        .sheet(isPresented: $open) { TagEffectsView(s: s, store: store) }
    }
}

struct TagEffectsView: View {
    let s: Summary
    @ObservedObject var store: TagStore
    @State private var day = TagStore.current()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageTitle("What affects you")
                    let list = TagEffect.all(store.log, s)
                    if list.isEmpty { Text("Tap a tag on the days it applies. After three nights with a tag and five without any, you’ll see what it does to your sleep and recovery.").foregroundStyle(Glow.soft).glowCard() }
                    ForEach(list) { e in card(e) }
                    if !list.isEmpty { Text("Compared with nights after days with no tags. This shows what goes together for you, not proof of the cause.").font(.footnote).foregroundStyle(Glow.soft).padding(.horizontal, 4) }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Add to another day").font(.headline.weight(.medium))
                        HStack {
                            Button { day = TagStore.shift(day, by: -1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Day before")
                            Spacer(); Text(DayTitle.text(day)).font(.subheadline.weight(.medium)); Spacer()
                            Button { day = TagStore.shift(day, by: 1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.disabled(day >= TagStore.current()).accessibilityLabel("Day after")
                        }
                        .foregroundStyle(Glow.teal)
                        TagChips(store: store, day: day, wrap: true)
                    }
                    .glowCard()
                }
                .foregroundStyle(Glow.text).padding(.horizontal, 18).padding(.bottom, 40)
            }
            .scrollIndicators(.hidden).background(GlowBackground(tint: Glow.violet)).toolbarBackground(.hidden, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Glow.teal) } }
        }
    }
    private func card(_ e: TagEffect) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(e.tag.title, systemImage: e.tag.icon).font(.headline.weight(.medium)).labelStyle(TintedLabel(color: Glow.amber)); Spacer()
                Text("\(e.nights) night\(e.nights == 1 ? "" : "s")").font(.footnote).foregroundStyle(Glow.soft)
            }
            if e.ready {
                HStack(alignment: .top) { part("HRV", e.hrvPct, "%", good: 1); part("Resting HR", e.rhr, " bpm", good: -1); part("Sleep score", e.score, "", good: 1) }
            } else {
                Text(e.nights < TagEffect.needed ? "Needs \(TagEffect.needed - e.nights) more night\(TagEffect.needed - e.nights == 1 ? "" : "s") with this tag." : "Needs more nights after days with no tags.").font(.subheadline).foregroundStyle(Glow.soft)
            }
        }
        .glowCard()
    }
    private func part(_ name: String, _ v: Int?, _ unit: String, good: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v.map { ($0 > 0 ? "+" : "") + "\($0)\(unit)" } ?? "–").font(Glow.number(23, .regular))
            Text(name).font(.footnote).foregroundStyle(Glow.soft)
            if let v, v != 0 { Label(v * good > 0 ? "Better" : "Worse", systemImage: v > 0 ? "arrow.up" : "arrow.down").font(.caption).foregroundStyle(v * good > 0 ? Glow.teal : Glow.amber) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

enum DayTitle {
    static func text(_ ymd: String, now: Date = Date()) -> String {
        if ymd == TagStore.ymd(now) { return "Today" }
        if ymd == TagStore.shift(TagStore.ymd(now), by: -1) { return "Yesterday" }
        let p = ymd.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) else { return ymd }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
