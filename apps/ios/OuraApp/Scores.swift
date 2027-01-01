import Foundation

/// Our own recovery estimate. Not Oura's score and not meant to match it: last night's
/// HRV, resting heart rate, sleep and skin temperature against your own recent nights.
struct Recovery {
    let score: Int
    /// The factor that moved today's score the most, in plain words.
    let reason: String
    let call: String
    /// Last night against the same baseline the score uses, so every screen agrees.
    let hrvPct: Int
    let rhrDiff: Int

    static let nightsNeeded = 5

    /// Nights that count towards the baseline, newest first.
    static func usable(_ s: Summary) -> [(day: String, night: NightRow)] {
        var best: [String: NightRow] = [:]
        for n in s.nights {
            guard let day = s.wakeYmd(n), n.hrv_ms != nil, n.rhr != nil, (n.in_bed_h ?? 0) >= 3 else { continue }
            if (best[day]?.in_bed_h ?? 0) < (n.in_bed_h ?? 0) { best[day] = n }
        }
        return best.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    private static func stats(_ v: [Double]) -> (mean: Double, sd: Double) {
        let mean = v.reduce(0, +) / Double(v.count)
        let variance = v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(max(1, v.count - 1))
        return (mean, variance.squareRoot())
    }

    static func estimate(_ s: Summary, today: String) -> Recovery? {
        let nights = usable(s)
        guard let last = nights.first, last.day == today,
              let hrv = last.night.hrv_ms, let rhr = last.night.rhr else { return nil }
        let past = nights.dropFirst().prefix(14).map(\.night)
        guard past.count >= nightsNeeded else { return nil }

        let h = stats(past.compactMap(\.hrv_ms)), r = stats(past.compactMap(\.rhr))
        // Floors stop a run of near-identical nights turning noise into a big swing.
        func z(_ x: Double, _ m: Double, _ sd: Double, floor: Double) -> Double {
            max(-3, min(3, (x - m) / max(sd, floor)))
        }
        let hrvPct = Int(((hrv - h.mean) / h.mean * 100).rounded())
        let rhrDiff = Int((rhr - r.mean).rounded())
        var parts: [(points: Double, text: String)] = [
            (z(hrv, h.mean, h.sd, floor: h.mean * 0.08) * 8,
             "HRV is \(abs(hrvPct))% \(hrvPct < 0 ? "below" : "above") your normal"),
            (-z(rhr, r.mean, r.sd, floor: 2) * 6,
             "resting heart rate is \(abs(rhrDiff)) bpm \(rhrDiff > 0 ? "above" : "below") your normal"),
        ]
        if let sleep = last.night.sleep_score?.score {
            parts.append(((sleep - 75) * 0.3, sleep < 75 ? "you slept less well than ideal" : "you slept well"))
        }
        let temps = past.compactMap(\.skin_temp)
        if let t = last.night.skin_temp, temps.count >= nightsNeeded {
            let m = stats(temps).mean
            if t - m > 0.5 {
                parts.append((-min(15, (t - m) * 12), String(format: "skin temperature is %.1f° above your normal", t - m)))
            }
        }
        let score = Int(max(1, min(99, 75 + parts.map(\.points).reduce(0, +))).rounded())
        let call = score >= 80 ? "Good to push today" : score >= 60 ? "A steady day" : "Take it easier today"
        // Name the factor that points the same way as the advice.
        let wantsPositive = score >= 75
        let ranked = parts.sorted { abs($0.points) > abs($1.points) }
        let lead = ranked.first { ($0.points >= 0) == wantsPositive } ?? ranked[0]
        let reason = abs(lead.points) < 2 ? "everything is close to your normal" : lead.text
        return Recovery(score: score, reason: reason, call: call, hrvPct: hrvPct, rhrDiff: rhrDiff)
    }
}
