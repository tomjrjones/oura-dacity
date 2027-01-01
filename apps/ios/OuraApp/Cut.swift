import Foundation

/// The sums behind the cut. Everything here is an estimate from the person's own numbers.
struct CutStats: Equatable {
    enum Pace { case gaining, slow, onTrack, fast }
    /// Trend weight today, from a straight line through recent weigh-ins.
    var trendKg: Double?
    /// Positive means losing.
    var lossPerWeek: Double?
    var lossPct: Double?
    var pace: Pace?
    var averageIntake: Double?
    /// What it takes to hold weight, worked back from real intake and real weight change.
    var maintenance: Double?

    static let kcalPerKg = 7700.0
    /// Below this a day was probably only partly logged, and would drag the average down.
    static let fullDayKcal = 800.0
    static let window = 28

    init(weights: [WeighIn], food: [Date: DayFood], today: Date, calendar: Calendar = .current) {
        let day0 = calendar.startOfDay(for: today)
        func x(_ d: Date) -> Double { d.timeIntervalSince(day0) / 86400 }
        let recent = weights.filter { x($0.day) > -Double(Self.window) && x($0.day) <= 1 }
        let logged = food.filter { x($0.key) > -Double(Self.window) && $0.key < day0 && $0.value.kcal >= Self.fullDayKcal }
        if logged.count >= 5 { averageIntake = logged.values.map(\.kcal).reduce(0, +) / Double(logged.count) }
        guard recent.count >= 4, let first = recent.first, let last = recent.last, x(last.day) - x(first.day) >= 7 else {
            trendKg = recent.last?.kg
            return
        }
        let n = Double(recent.count)
        let mx = recent.map { x($0.day) }.reduce(0, +) / n, my = recent.map(\.kg).reduce(0, +) / n
        let sxx = recent.map { pow(x($0.day) - mx, 2) }.reduce(0, +)
        let slope = recent.map { (x($0.day) - mx) * ($0.kg - my) }.reduce(0, +) / sxx
        let trend = my + slope * (x(last.day) - mx)
        trendKg = trend
        let loss = -slope * 7
        lossPerWeek = loss
        let pct = loss / trend * 100
        lossPct = pct
        pace = pct < -0.1 ? .gaining : pct < 0.5 ? .slow : pct <= 1 ? .onTrack : .fast
        if let intake = averageIntake, x(last.day) - x(first.day) >= 13 {
            maintenance = intake - slope * Self.kcalPerKg
        }
    }

    /// Several nights of raised resting heart rate and lowered HRV while losing weight.
    static func recoveryWarning(_ s: Summary, losing: Bool) -> Bool {
        guard losing else { return false }
        let n = Recovery.usable(s).map(\.night)
        guard n.count >= 8 else { return false }
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
        let now = n.prefix(3), before = n.dropFirst(3).prefix(14)
        return mean(now.compactMap(\.hrv_ms)) < mean(before.compactMap(\.hrv_ms)) * 0.9
            && mean(now.compactMap(\.rhr)) > mean(before.compactMap(\.rhr)) + 2
    }
}
