import Foundation

/// Labs name the same test differently. This gives each marker one identity so tests line up.
enum BloodMarker {
    private static let aliases: [String: String] = {
        let sets: [(String, [String])] = [
            ("hba1c", ["hb a1c", "haemoglobin a1c", "hemoglobin a1c", "glycated haemoglobin"]), ("crp", ["hs crp", "c reactive protein", "crp hs", "high sensitivity crp", "high sensitivity c reactive protein"]),
            ("oestradiol", ["17 beta oestradiol", "estradiol", "e2"]), ("alt", ["alanine transferase", "alanine aminotransferase"]), ("ast", ["aspartate transferase", "aspartate aminotransferase"]),
            ("alp", ["alkaline phosphatase"]), ("ggt", ["gamma gt", "gamma glutamyl transferase", "gamma glutamyltransferase"]), ("lh", ["luteinising hormone", "luteinizing hormone"]),
            ("fsh", ["follicle stimulating hormone"]), ("shbg", ["sex hormone binding globulin"]), ("free t4", ["free thyroxine", "ft4"]), ("free t3", ["free triiodothyronine", "ft3"]),
            ("tsh", ["thyroid stimulating hormone"]), ("vitamin d", ["25 oh vitamin d", "25 hydroxy vitamin d", "vitamin d 25 oh", "25 hydroxyvitamin d"]), ("haemoglobin", ["hemoglobin", "hb"]),
            ("haematocrit", ["hct", "hematocrit"]), ("hdl", ["hdl cholesterol"]), ("ldl", ["ldl cholesterol"]), ("cholesterol", ["total cholesterol", "cholesterol total"]),
            ("testosterone", ["total testosterone", "testosterone total"]), ("free testosterone", ["calculated free testosterone", "free testosterone calculated", "testosterone free"]),
            ("transferrin saturation", ["transferrin sat", "iron saturation"]), ("red cells", ["red cell count", "red blood cells", "red blood cell count", "rbc"]),
            ("white cells", ["white cell count", "white blood cells", "white blood cell count", "wbc"]), ("uric acid", ["urate"]), ("active b12", ["holotranscobalamin"]), ("triglycerides", ["triglyceride"]),
        ]
        var out: [String: String] = [:]
        for (k, names) in sets { for n in names { out[n] = k } }
        return out
    }()

    static func name(_ raw: String) -> String {
        let bare = raw.lowercased().replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
        let words = bare.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty && !["serum", "plasma", "level", "levels"].contains($0) }
        let n = words.isEmpty ? raw.lowercased() : words.joined(separator: " ")
        return aliases[n] ?? n
    }
    /// Spelling differences only. Different measures, such as mg/dL and mmol/L, stay apart.
    static func unit(_ raw: String) -> String {
        var u = raw.lowercased().replacingOccurrences(of: "µ", with: "u").replacingOccurrences(of: "μ", with: "u")
        u.removeAll { " ^*".contains($0) }
        if u.hasPrefix("x10") { u.removeFirst() }
        return u.replacingOccurrences(of: "iu/", with: "u/").replacingOccurrences(of: "ng/ml", with: "ug/l")
    }
    static func key(_ r: BloodResult) -> String { name(r.name) + "|" + unit(r.unit) }
}

struct BloodTest: Identifiable, Equatable {
    let day: Date; let results: [BloodResult]
    var id: Date { day }
    var outside: Int { results.filter { [.low, .high].contains($0.status) }.count }
}
/// What the person remembers about a test, for the years before the scales were connected.
struct BloodNote: Codable, Equatable { var day: Date; var kg: Double?; var text: String }

struct HealthHistory: Equatable { var weights: [WeighIn] = []; var food: [Date: DayFood] = [:]; var workouts: [Date] = [] }

/// Life around one blood test: weight that week, and the four weeks before it.
struct TestContext: Equatable {
    var kg: Double?, kgTyped = false
    var food: DayFood?, foodDays = 0
    var sessions: Double?
    static let window = 28

    init(day: Date, history h: HealthHistory, note: BloodNote?) {
        func gap(_ d: Date) -> Double { d.timeIntervalSince(day) / 86400 }
        if let typed = note?.kg { kg = typed; kgTyped = true }
        else {
            let week = h.weights.filter { abs(gap($0.day)) <= 7 }.map(\.kg)
            kg = week.isEmpty ? h.weights.filter { abs(gap($0.day)) <= 30 }.min { abs(gap($0.day)) < abs(gap($1.day)) }?.kg : week.reduce(0, +) / Double(week.count)
        }
        let before = { (d: Date) in gap(d) < 0 && gap(d) >= -Double(Self.window) }
        let logged = h.food.filter { before($0.key) && $0.value.kcal >= CutStats.fullDayKcal }.map(\.value)
        foodDays = logged.count
        if logged.count >= 7 {
            func mean(_ k: KeyPath<DayFood, Double>) -> Double { logged.map { $0[keyPath: k] }.reduce(0, +) / Double(logged.count) }
            food = DayFood(kcal: mean(\.kcal), protein: mean(\.protein), carbs: mean(\.carbs), fat: mean(\.fat))
        }
        // No sessions only means none if something was already recording them.
        if let first = h.workouts.min(), gap(first) < -Double(Self.window) + 7 {
            sessions = Double(h.workouts.filter(before).count) / Double(Self.window) * 7
        }
    }
}

struct BloodChange: Identifiable, Equatable {
    enum Kind: Int, CaseIterable {
        case nowOutside, stillOutside, nowInside, moved, steady
        var title: String {
            switch self { case .nowOutside: "Newly outside the range"; case .stillOutside: "Still outside the range"; case .nowInside: "Back in range"; case .moved: "Changed, within range"; case .steady: "Little change" }
        }
    }
    let old: BloodResult, new: BloodResult
    var id: String { BloodMarker.key(new) }
    /// Nil when a lab only gave a limit, such as "<0.3".
    var percent: Double? { old.qualifier.isEmpty && new.qualifier.isEmpty && old.value != 0 ? (new.value - old.value) / abs(old.value) * 100 : nil }
    /// +1 up, -1 down, 0 within the 10% that the same person can vary by from day to day.
    var direction: Int { percent.map { abs($0) < 10 ? 0 : $0 > 0 ? 1 : -1 } ?? 0 }
    var kind: Kind {
        let was = [.low, .high].contains(old.status), now = [.low, .high].contains(new.status)
        if now { return was ? .stillOutside : .nowOutside }
        if was && new.status == .inRange { return .nowInside }
        return direction == 0 ? .steady : .moved
    }
}

/// Points out where a change in a marker lines up with a change in weight, food or training,
/// using effects that are well described in adults. It never says one caused the other.
enum BloodInsight {
    struct Note: Equatable { let fits: Bool; let text: String }
    enum Factor { case weight, calories, protein, training }

    /// `sign` is +1 when the marker tends to follow the factor and -1 when it tends to go the other way.
    private static let links: [String: [(Factor, Int, String)]] = [
        "testosterone": [(.weight, -1, "In men carrying extra fat, losing it tends to raise testosterone")],
        "free testosterone": [(.weight, -1, "In men carrying extra fat, losing it tends to raise testosterone")],
        "shbg": [(.weight, -1, "SHBG tends to rise as fat comes off")],
        "hba1c": [(.weight, 1, "Average blood sugar tends to follow weight")],
        "triglycerides": [(.weight, 1, "Triglycerides tend to follow weight")],
        "ldl": [(.weight, 1, "LDL tends to follow weight")], "cholesterol": [(.weight, 1, "Cholesterol tends to follow weight")],
        "alt": [(.weight, 1, "ALT often follows fat stored in the liver"), (.training, 1, "Hard lifting in the days before a test can raise ALT")],
        "ast": [(.training, 1, "Hard lifting in the days before a test can raise AST")],
        "crp": [(.weight, 1, "CRP tends to follow body fat"), (.training, 1, "A hard session or an infection shortly before a test can raise CRP")],
        "uric acid": [(.weight, 1, "Uric acid tends to follow weight")],
        "free t3": [(.calories, 1, "Free T3 tends to drop when you eat well under what you burn")],
        "urea": [(.protein, 1, "Urea tends to follow how much protein you eat")],
    ]

    static func change(_ f: Factor, _ a: TestContext, _ b: TestContext) -> (dir: Int, text: String)? {
        func make(_ x: Double?, _ y: Double?, _ least: (Double) -> Double, _ text: (Double) -> String) -> (Int, String)? {
            guard let x, let y, abs(y - x) >= least(x) else { return nil }
            return (y > x ? 1 : -1, text(abs(y - x)) + (y > x ? " more" : " less"))
        }
        switch f {
        case .weight: return make(a.kg, b.kg, { $0 * 0.03 }) { "You weighed \($0.formatted(.number.precision(.fractionLength(0...1)))) kg" }
        case .calories: return make(a.food?.kcal, b.food?.kcal, { _ in 250 }) { "You ate about \(Int($0)) kcal a day" }
        case .protein: return make(a.food?.protein, b.food?.protein, { _ in 20 }) { "You ate about \(Int($0)) g of protein a day" }
        case .training: return make(a.sessions, b.sessions, { _ in 1 }) { "You trained about \($0.formatted(.number.precision(.fractionLength(0...1)))) times a week" }
        }
    }

    static func notes(_ c: BloodChange, from a: TestContext, to b: TestContext, test: [BloodResult], male: Bool) -> [Note] {
        let key = BloodMarker.name(c.new.name)
        let sexHormone = ["testosterone", "free testosterone"].contains(key)
        if sexHormone {
            guard male else { return [] }
            func low(_ k: String) -> Bool { test.contains { BloodMarker.name($0.name) == k && $0.status == .low } }
            if c.new.status != .low, low("lh"), low("fsh") {
                return [.init(fits: false, text: "LH and FSH were both below range at this test. Weight loss doesn’t usually do that, so it’s unlikely to be the main reason for this level. Worth going through with a doctor.")]
            }
        }
        guard c.direction != 0 else { return [] }
        return (links[key] ?? []).compactMap { f, sign, why in
            guard let moved = change(f, a, b) else { return nil }
            if moved.dir * sign == c.direction { return .init(fits: true, text: "\(moved.text). \(why), so this could be part of it.") }
            // Only weight is steady enough over months for a mismatch to mean something.
            return f == .weight ? .init(fits: false, text: "\(moved.text). \(why), so this moved the other way from what weight alone would suggest.") : nil
        }
    }

    static func changes(_ old: BloodTest, _ new: BloodTest) -> [BloodChange] {
        let before = Dictionary(old.results.map { (BloodMarker.key($0), $0) }, uniquingKeysWith: { a, _ in a })
        return new.results.compactMap { r in before[BloodMarker.key(r)].map { BloodChange(old: $0, new: r) } }
            .sorted { ($0.kind.rawValue, -abs($0.percent ?? 1000)) < ($1.kind.rawValue, -abs($1.percent ?? 1000)) }
    }
}
