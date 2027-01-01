import SwiftUI

/// Which part of the body a marker tells you about, and what it is in a sentence.
enum BloodGroup: String, CaseIterable, Identifiable {
    case hormones = "Hormones", liver = "Liver", kidney = "Kidneys", heart = "Cholesterol", sugar = "Blood sugar", thyroid = "Thyroid"
    case iron = "Iron", blood = "Blood cells", vitamins = "Vitamins", inflammation = "Inflammation", other = "Other"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .hormones: "bolt.fill"; case .liver: "cross.vial"; case .kidney: "drop.halffull"; case .heart: "heart"; case .sugar: "cube"; case .thyroid: "thermometer.medium"
        case .iron: "circle.hexagongrid.fill"; case .blood: "drop.fill"; case .vitamins: "sun.max"; case .inflammation: "flame"; case .other: "testtube.2"
        }
    }
    /// Checked in order. A phrase is looked for anywhere; a single word must match whole, so "alt" can't match "salt".
    private static let table: [(String, BloodGroup, String)] = [
        ("a1c", .sugar, "Your average blood sugar over the last two to three months."), ("hba1c", .sugar, "Your average blood sugar over the last two to three months."), ("glucose", .sugar, "Sugar in your blood at that moment."), ("insulin", .sugar, "The hormone that moves sugar out of your blood."),
        ("free androgen", .hormones, "An estimate of how much testosterone is free to act."), ("free testosterone", .hormones, "Testosterone not bound to proteins, so free to act."), ("testosterone", .hormones, "Main male sex hormone. Supports muscle, mood and libido."),
        ("shbg", .hormones, "The protein that carries testosterone and oestradiol."), ("lh", .hormones, "The brain’s signal to make testosterone or trigger ovulation."), ("luteinising", .hormones, "The brain’s signal to make testosterone or trigger ovulation."),
        ("fsh", .hormones, "The brain’s signal for sperm or egg production."), ("follicle", .hormones, "The brain’s signal for sperm or egg production."), ("oestradiol", .hormones, "The main form of oestrogen. Everyone makes some."), ("estradiol", .hormones, "The main form of oestrogen. Everyone makes some."),
        ("prolactin", .hormones, "A pituitary hormone. Stress, sleep and some medicines can raise it."), ("cortisol", .hormones, "A stress hormone. Highest in the morning, so timing matters."), ("dhea", .hormones, "An adrenal hormone the body turns into others."), ("progesterone", .hormones, "A hormone that rises after ovulation."),
        ("tsh", .thyroid, "The brain’s signal to your thyroid."), ("free t3", .thyroid, "The active thyroid hormone, which sets your metabolic pace."), ("ft3", .thyroid, "The active thyroid hormone, which sets your metabolic pace."), ("thyroxine", .thyroid, "The main hormone your thyroid releases."), ("free t4", .thyroid, "The main hormone your thyroid releases."), ("ft4", .thyroid, "The main hormone your thyroid releases."), ("tpo", .thyroid, "Antibodies that can affect the thyroid."), ("thyroglobulin", .thyroid, "Antibodies that can affect the thyroid."),
        ("triglycerides", .heart, "Fat carried in your blood. Higher after eating."), ("ratio", .heart, "Total cholesterol compared with HDL."), ("non hdl", .heart, "All the cholesterol that can build up in arteries."), ("hdl", .heart, "Helps clear cholesterol. Often called good cholesterol."), ("ldl", .heart, "Can build up in arteries. Often called bad cholesterol."), ("cholesterol", .heart, "All the cholesterol in your blood added together."),
        ("ferritin", .iron, "Your stored iron. Inflammation can raise it."), ("transferrin", .iron, "How much of your iron transport is in use."), ("uibc", .iron, "Spare room for carrying iron."), ("tibc", .iron, "Total room for carrying iron."), ("iron", .iron, "Iron in your blood at that moment. It changes through the day."),
        ("crp", .inflammation, "A general sign of inflammation. Illness and hard training can raise it."), ("esr", .inflammation, "A general sign of inflammation."),
        ("alt", .liver, "A liver enzyme. Hard lifting can raise it too."), ("alanine", .liver, "A liver enzyme. Hard lifting can raise it too."), ("ast", .liver, "An enzyme found in liver and muscle."), ("aspartate", .liver, "An enzyme found in liver and muscle."), ("alp", .liver, "An enzyme from liver and bone."), ("alkaline", .liver, "An enzyme from liver and bone."), ("ggt", .liver, "A liver enzyme. Alcohol can raise it."), ("gamma", .liver, "A liver enzyme. Alcohol can raise it."), ("bilirubin", .liver, "Left over when old red blood cells break down."), ("albumin", .liver, "The main protein in blood, made by the liver."), ("globulin", .liver, "Blood proteins, including antibodies."), ("total protein", .liver, "Albumin and globulin together."),
        ("creatinine", .kidney, "Waste from muscle. More muscle can mean a higher number."), ("egfr", .kidney, "An estimate of how well your kidneys filter."), ("gfr", .kidney, "An estimate of how well your kidneys filter."), ("urea", .kidney, "Waste from protein. A high-protein diet can raise it."), ("uric", .kidney, "Waste that can cause gout when high."), ("urate", .kidney, "Waste that can cause gout when high."),
        ("b12", .vitamins, "Needed for nerves and red blood cells."), ("folate", .vitamins, "Needed to make new cells."), ("vitamin", .vitamins, "A vitamin level in your blood."), ("magnesium", .vitamins, "A mineral used by muscles and nerves."),
        ("haemoglobin", .blood, "Carries oxygen around your body."), ("hemoglobin", .blood, "Carries oxygen around your body."), ("red cell", .blood, "The cells that carry oxygen."), ("rbc", .blood, "The cells that carry oxygen."), ("hct", .blood, "How much of your blood is red cells."), ("haematocrit", .blood, "How much of your blood is red cells."),
        ("mcv", .blood, "The average size of your red cells."), ("mch", .blood, "Haemoglobin in an average red cell."), ("mchc", .blood, "How concentrated haemoglobin is in red cells."), ("rdw", .blood, "How much your red cells vary in size."), ("platelets", .blood, "Help your blood to clot."), ("mpv", .blood, "The average size of your platelets."),
        ("white cell", .blood, "Cells that fight infection."), ("wbc", .blood, "Cells that fight infection."), ("neutrophils", .blood, "White cells that fight bacteria."), ("lymphocytes", .blood, "White cells that fight viruses."), ("monocytes", .blood, "White cells that clear up damage."), ("eosinophils", .blood, "White cells involved in allergies."), ("basophils", .blood, "White cells involved in allergies."),
    ]
    static func find(_ raw: String) -> (group: BloodGroup, about: String?) {
        let words = raw.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let text = " " + words.joined(separator: " ") + " "
        for (k, g, about) in table where text.contains(" " + k + " ") || (k.count > 4 && !k.contains(" ") && words.contains { $0.hasPrefix(k) }) || (k == "dhea" && text.contains(" dhea")) { return (g, about) }
        return (.other, nil)
    }
}

enum BloodRange {
    /// The stretch of numbers to draw: the lab's range in the middle, widened to fit every result.
    static func scale(low: Double?, high: Double?, values: [Double]) -> ClosedRange<Double>? {
        var a: Double, b: Double
        switch (low, high) {
        case let (l?, h?) where h > l: a = max(0, l - (h - l) * 0.5); b = h + (h - l) * 0.5
        case let (nil, h?) where h > 0: a = 0; b = h * 1.5
        case let (l?, nil) where l > 0: a = 0; b = l * 2.5
        default: return nil
        }
        let pad = (b - a) * 0.06
        if let lo = values.min(), lo < a { a = lo - pad }
        if let hi = values.max(), hi > b { b = hi + pad }
        return a...b
    }
    /// In range, but within a tenth of the range from either limit.
    static func nearEdge(_ r: BloodResult) -> Bool {
        guard r.status == .inRange, r.qualifier.isEmpty else { return false }
        if let l = r.low, let h = r.high, h > l { return min(r.value - l, h - r.value) <= (h - l) * 0.1 }
        if let h = r.high { return r.value >= h * 0.9 }
        if let l = r.low { return r.value <= l * 1.1 }
        return false
    }
}

/// The lab's range as a green stretch, with a dot for the result and a hollow one for the test before.
struct RangeBar: View {
    let now: BloodResult
    var before: BloodResult? = nil
    var numbers = false
    private var color: Color { now.status == .inRange ? (BloodRange.nearEdge(now) ? Glow.blue : Glow.teal) : Glow.amber }
    var body: some View {
        if let s = BloodRange.scale(low: now.low, high: now.high, values: [now.value] + (before.map { [$0.value] } ?? [])) {
            let span = s.upperBound - s.lowerBound
            VStack(spacing: 4) {
                GeometryReader { g in
                    let x = { (v: Double) in g.size.width * (v - s.lowerBound) / span }
                    let lo = x(now.low ?? s.lowerBound), hi = x(now.high ?? s.upperBound), dot = min(g.size.width - 7, max(7, x(now.value)))
                    Capsule().fill(Color.white.opacity(0.09)).frame(height: 6).position(x: g.size.width / 2, y: 8)
                    Capsule().fill(Glow.teal.opacity(0.38)).frame(width: max(4, hi - lo), height: 6).position(x: (lo + hi) / 2, y: 8)
                    if let before {
                        let old = min(g.size.width - 6, max(6, x(before.value)))
                        Capsule().fill(color.opacity(0.55)).frame(width: abs(dot - old), height: 2).position(x: (dot + old) / 2, y: 8)
                        Circle().strokeBorder(Glow.soft, lineWidth: 2).background(Circle().fill(Glow.hex(0x0d1c2b))).frame(width: 11, height: 11).position(x: old, y: 8)
                    }
                    Circle().fill(color).overlay(Circle().strokeBorder(Glow.hex(0x0d1c2b), lineWidth: 2)).frame(width: 15, height: 15).position(x: dot, y: 8)
                }
                .frame(height: 16)
                if numbers, let t = now.rangeText { Text("Lab range \(t) \(now.unit)").font(.caption.monospacedDigit()).foregroundStyle(Glow.soft).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .accessibilityHidden(true)
        }
    }
}

/// One marker: its name, result, and where that sits in the lab's range.
struct BloodRow: View {
    let results: [BloodResult]
    var body: some View {
        let r = results[0], old = results.dropFirst().first
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(r.name).multilineTextAlignment(.leading); Spacer()
                Text(r.valueText).font(.body.weight(.semibold).monospacedDigit()) + Text(" \(r.unit)").font(.footnote).foregroundStyle(Glow.soft)
            }
            RangeBar(now: r, before: old)
            HStack {
                if BloodRange.nearEdge(r) { Label("In range, close to the limit", systemImage: "checkmark").font(.caption).foregroundStyle(Glow.blue) } else { BloodTag(status: r.status) }
                Spacer()
                if let old { Text("was \(old.valueText)").font(.caption.monospacedDigit()).foregroundStyle(Glow.soft) }
            }
        }
        .contentShape(Rectangle())
    }
}

/// Every marker: what's outside first, then the rest by part of the body.
struct BloodList: View {
    let markers: [(name: String, results: [BloodResult])]
    let onPick: (BloodResult) -> Void
    @State private var open: Set<String> = ["outside"]
    private func outside(_ r: BloodResult) -> Bool { [.low, .high].contains(r.status) }
    var body: some View {
        let out = markers.filter { outside($0.results[0]) }
        HStack(spacing: 10) {
            tally(out.count, "outside range", Glow.amber)
            tally(markers.filter { BloodRange.nearEdge($0.results[0]) }.count, "close to limit", Glow.blue)
            tally(markers.filter { $0.results[0].status == .inRange && !BloodRange.nearEdge($0.results[0]) }.count, "well in range", Glow.teal)
        }
        if !out.isEmpty { section("outside", "Outside the lab’s range", "exclamationmark.circle", out) }
        ForEach(BloodGroup.allCases) { g in
            let list = markers.filter { BloodGroup.find($0.name).group == g }
            if !list.isEmpty { section(g.rawValue, g.rawValue, g.icon, list) }
        }
    }
    private func tally(_ n: Int, _ t: String, _ c: Color) -> some View {
        VStack(spacing: 2) { Text("\(n)").font(Glow.number(28)).foregroundStyle(c); Text(t).font(.caption).foregroundStyle(Glow.soft).lineLimit(1).minimumScaleFactor(0.8) }
            .frame(maxWidth: .infinity).padding(.vertical, 10).background(c.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityElement(children: .combine)
    }
    private func section(_ id: String, _ title: String, _ icon: String, _ list: [(name: String, results: [BloodResult])]) -> some View {
        let shown = open.contains(id), bad = list.filter { outside($0.results[0]) }.count
        return VStack(alignment: .leading, spacing: 16) {
            Button { withAnimation(.spring(response: 0.4)) { if shown { open.remove(id) } else { open.insert(id) } } } label: {
                HStack {
                    Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).labelStyle(TintedLabel(color: id == "outside" ? Glow.amber : Glow.teal)); Spacer()
                    Text(id == "outside" ? "\(list.count)" : bad > 0 ? "\(bad) of \(list.count) outside" : list.count == 1 ? "In range" : "All \(list.count) in range").font(.footnote).foregroundStyle(bad > 0 ? Glow.amber : Glow.soft)
                    Image(systemName: "chevron.down").font(.caption).foregroundStyle(Glow.soft).rotationEffect(.degrees(shown ? 180 : 0))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if shown { ForEach(list, id: \.results[0].id) { m in Button { onPick(m.results[0]) } label: { BloodRow(results: m.results) }.buttonStyle(.plain) } }
            Divider().overlay(Glow.line)
        }
    }
}
