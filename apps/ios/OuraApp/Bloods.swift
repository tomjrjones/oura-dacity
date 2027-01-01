import Foundation

/// One blood result exactly as the lab reported it, with the lab's own range.
struct BloodResult: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var name: String
    var value: Double
    /// "<" or ">" when the lab only gave a limit, such as "<0.6".
    var qualifier = ""
    var unit: String
    var low: Double?
    var high: Double?

    enum Status { case low, inRange, high, noRange }
    var status: Status {
        guard low != nil || high != nil else { return .noRange }
        // "<5" against a low limit of 10 is low; against a low limit of 2 it can't be told.
        if let low, value < low { return qualifier == ">" ? .noRange : .low }
        if let high, value > high { return qualifier == "<" ? .noRange : .high }
        return .inRange
    }
    var valueText: String { qualifier + value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never)) }
    var rangeText: String? {
        func f(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...3)).grouping(.never)) }
        switch (low, high) {
        case let (l?, h?): return "\(f(l))–\(f(h))"
        case let (l?, nil): return "above \(f(l))"
        case let (nil, h?): return "below \(f(h))"
        default: return nil
        }
    }
}

/// Reads lab files: HL7 version 2 messages (ORU) and FHIR JSON. Only the results are
/// kept; names, dates of birth and hospital numbers in the file are never stored.
enum BloodImport {
    enum Failure: LocalizedError {
        case unrecognised, noResults
        var errorDescription: String? {
            switch self {
            case .unrecognised: return "There are no HL7 or FHIR lab results in that. If your lab sent a PDF, add the results by hand for now."
            case .noResults: return "The file was read, but it has no results with numbers in it."
            }
        }
    }

    static func read(_ data: Data) throws -> [BloodResult] {
        let found: [BloodResult]
        // Page source has its symbols written as codes, so "<" only appears in tags and both can be undone.
        if let page = String(data: data, encoding: .utf8), page.contains("MSH|"), page.contains("&lt;") || page.contains("&amp;") {
            let bare = page.replacingOccurrences(of: "<[^>]*>", with: "\n", options: .regularExpression)
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
            return try read(Data(bare.utf8))
        }
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            found = fhir(root)
        } else if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
                  let start = text.range(of: "MSH") {
            found = hl7(String(text[start.lowerBound...]))
        } else { throw Failure.unrecognised }
        guard !found.isEmpty else { throw Failure.noResults }
        return found
    }

    static func hl7(_ text: String) -> [BloodResult] {
        let segments = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 3 }
        guard let msh = segments.first, msh.hasPrefix("MSH"), msh.count > 8 else { return [] }
        let chars = Array(msh)
        let field = chars[3], comp = chars[4], rep = chars[5], esc = chars[6], sub = chars[7]
        func split(_ s: String, _ c: Character) -> [String] { s.split(separator: c, omittingEmptySubsequences: false).map(String.init) }
        func plain(_ s: String) -> String {
            var out = s
            for (code, c) in [("F", field), ("S", comp), ("R", rep), ("T", sub), ("E", esc)] {
                out = out.replacingOccurrences(of: "\(esc)\(code)\(esc)", with: String(c))
            }
            return out.trimmingCharacters(in: .whitespaces)
        }
        var out: [BloodResult] = []
        let mshFields = split(msh, field)
        let sent = mshFields.count > 6 ? date(mshFields[6]) : nil
        var taken = sent
        for segment in segments {
            let f = split(segment, field)
            func at(_ i: Int) -> String { i < f.count ? f[i] : "" }
            if f[0] == "OBR" {
                // Some labs put the report time in the "taken" field.
                // Blood can't be taken after the lab received it, so the earlier one wins.
                taken = [date(at(7)), date(at(14))].compactMap { $0 }.min() ?? sent
            }
            guard f[0] == "OBX", ["NM", "SN", "ST", "TX"].contains(at(2)) else { continue }
            // Cancelled or wrongly posted results must not be shown as real ones.
            guard !["X", "D", "W"].contains(at(11)) else { continue }
            let id = split(at(3), comp)
            let name = plain(id.count > 1 && !id[1].isEmpty ? id[1] : id[0])
            // SN splits "<0.6" into comparator and number.
            let raw = at(2) == "SN" ? split(at(5), comp).prefix(2).joined() : at(5)
            guard !name.isEmpty, let (q, v) = number(plain(split(raw, rep).first ?? "")),
                  let when = date(at(14)) ?? taken else { continue }
            let unit = split(at(6), comp).first.map(plain) ?? ""
            let (lo, hi) = range(plain(at(7)))
            out.append(BloodResult(date: when, name: name, value: v, qualifier: q, unit: unit, low: lo, high: hi))
        }
        return out
    }

    static func fhir(_ root: [String: Any]) -> [BloodResult] {
        var resources: [[String: Any]] = [root]
        for e in root["entry"] as? [[String: Any]] ?? [] { if let r = e["resource"] as? [String: Any] { resources.append(r) } }
        resources += resources.flatMap { $0["contained"] as? [[String: Any]] ?? [] }
        return resources.flatMap { r -> [BloodResult] in
            guard r["resourceType"] as? String == "Observation",
                  !["cancelled", "entered-in-error"].contains(r["status"] as? String ?? ""),
                  let when = iso((r["effectiveDateTime"] ?? r["issued"]) as? String) else { return [] }
            return ([r] + (r["component"] as? [[String: Any]] ?? [])).compactMap { o in
                guard let q = o["valueQuantity"] as? [String: Any], let v = (q["value"] as? NSNumber)?.doubleValue,
                      let code = o["code"] as? [String: Any],
                      let name = code["text"] as? String ?? (code["coding"] as? [[String: Any]])?.first?["display"] as? String else { return nil }
                let ref = (o["referenceRange"] as? [[String: Any]])?.first
                func limit(_ k: String) -> Double? { ((ref?[k] as? [String: Any])?["value"] as? NSNumber)?.doubleValue }
                return BloodResult(date: when, name: name, value: v,
                                   qualifier: (q["comparator"] as? String).map { String($0.prefix(1)) } ?? "",
                                   unit: (q["unit"] ?? q["code"]) as? String ?? "", low: limit("low"), high: limit("high"))
            }
        }
    }

    static func number(_ s: String) -> (String, Double)? {
        var t = s.trimmingCharacters(in: .whitespaces), q = ""
        if let c = t.first, c == "<" || c == ">" { q = String(c); t = String(t.dropFirst()).replacingOccurrences(of: "=", with: "") }
        guard let v = Double(t.trimmingCharacters(in: .whitespaces)), v.isFinite else { return nil }
        return (q, v)
    }

    /// "3.5 - 5.3", "<5.0", ">60", "3.5–5.3".
    static func range(_ s: String) -> (Double?, Double?) {
        if let (q, v) = number(s), !q.isEmpty { return q == "<" ? (nil, v) : (v, nil) }
        let parts = s.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: " to ", with: "-")
            .split(separator: "-", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 2, let a = parts[0], let b = parts[1] { return (a, b) }
        return (nil, nil)
    }

    private static func date(_ s: String) -> Date? {
        let digits = String(s.prefix { $0.isNumber })
        guard digits.count >= 8 else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = digits.count >= 12 ? "yyyyMMddHHmm" : "yyyyMMdd"
        return f.date(from: String(digits.prefix(digits.count >= 12 ? 12 : 8)))
    }
    private static func iso(_ s: String?) -> Date? {
        guard let s else { return nil }
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(s.prefix(10)))
    }
}

@MainActor
final class BloodStore: ObservableObject {
    static let shared = BloodStore()
    @Published private(set) var results: [BloodResult] = LocalStore.load([BloodResult].self, "bloods") ?? []
    private init() {
        #if DEBUG
        if DemoData.active { results = DemoData.bloods; notes = DemoData.bloodNotes }
        #endif
    }
    @Published private(set) var notes: [BloodNote] = LocalStore.load([BloodNote].self, "blood-notes") ?? []

    /// Everything taken on one day is one test. Newest first.
    var tests: [BloodTest] {
        Dictionary(grouping: results) { Calendar.current.startOfDay(for: $0.date) }.map { BloodTest(day: $0.key, results: $0.value) }.sorted { $0.day > $1.day }
    }
    func note(_ day: Date) -> BloodNote? { notes.first { Calendar.current.isDate($0.day, inSameDayAs: day) } }
    func setNote(_ n: BloodNote) {
        notes.removeAll { Calendar.current.isDate($0.day, inSameDayAs: n.day) }
        if n.kg != nil || !n.text.isEmpty { notes.append(n) }
        LocalStore.save(notes, "blood-notes")
    }
    func deleteTest(_ day: Date) {
        results.removeAll { Calendar.current.isDate($0.date, inSameDayAs: day) }
        LocalStore.save(results, "bloods"); setNote(.init(day: day, kg: nil, text: ""))
    }

    /// Newest first for each marker. Units are kept apart: mg/dL and mmol/L must never share a trend.
    var markers: [(name: String, results: [BloodResult])] {
        Dictionary(grouping: results, by: BloodMarker.key).values
            .map { $0.sorted { $0.date > $1.date } }.map { ($0[0].name, $0) }.sorted { $0.name < $1.name }
    }
    /// Returns how many were new, so importing the same file twice adds nothing.
    @discardableResult
    func add(_ new: [BloodResult]) -> Int {
        var count = 0
        for r in new {
            let same = { (o: BloodResult) in BloodMarker.key(o) == BloodMarker.key(r) }
            if results.contains(where: { same($0) && $0.value == r.value && $0.qualifier == r.qualifier && Calendar.current.isDate($0.date, inSameDayAs: r.date) }) { continue }
            // The same sample with a new value is the lab correcting itself.
            results.removeAll { same($0) && $0.date == r.date }
            results.append(r); count += 1
        }
        if count > 0 { LocalStore.save(results, "bloods") }
        return count
    }
    func delete(_ r: BloodResult) { results.removeAll { $0.id == r.id }; LocalStore.save(results, "bloods") }
}
