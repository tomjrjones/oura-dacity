import Foundation

/// Made-up data for checking screens in the simulator (`-demo`, `-demoFirstDay`).
/// Never compiled into the app that goes on the phone.
enum DemoData {
    #if DEBUG
    static var active: Bool { CommandLine.arguments.contains { $0.hasPrefix("-demo") } }

    static func summary(today: String) -> Summary {
        var s = Summary()
        var d = Device(); d.serial = "DEMO"; d.firmware = "3.4.0"; d.battery_pct = 82; d.raw_events = 48210
        s.device = d
        guard !CommandLine.arguments.contains("-demoFirstDay") else { d.raw_events = 80; s.device = d; return s }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        let base = f.date(from: today)!
        for i in 0..<12 {
            let day = f.string(from: Calendar.current.date(byAdding: .day, value: -i, to: base)!)
            var n = NightRow()
            n.wake_ymd = day; n.ymd = day; n.date = String(day.suffix(5)); n.start = "23:12"; n.end = "06:54"
            n.in_bed_h = 7.7 - Double(i % 3) * 0.4
            n.hrv_ms = i == 0 ? 41 : 50 + Double(i % 4); n.rhr = i == 0 ? 56 : 52 + Double(i % 3)
            n.skin_temp = 35.1; n.spo2_mean = 97
            n.deep_pct = 18; n.light_pct = 52; n.rem_pct = 22; n.wake_pct = 8
            n.sleep_score = SleepScore(score: i == 0 ? 74 : 82, components: [.init(key: "duration", score: 88, weight: 0.4), .init(key: "efficiency", score: 91, weight: 0.3), .init(key: "physiology", score: 52, weight: 0.3)])
            n.breath_rate = 14.2
            if i == 0, CommandLine.arguments.contains("-demoIll") { n.breath_rate = 16.1; n.skin_temp = 36.1; n.rhr = 62 }
            let t0 = Int64(Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: -i, to: base)!).timeIntervalSince1970) - 2880
            n.start_unix = t0; n.end_unix = t0 + 27720; n.in_bed_h = i == 0 ? 7.7 : n.in_bed_h
            n.stages = (0..<924).map(demoStage)
            n.series_t = NightTimedSeries(hr: (0..<92).map { demoPulse($0, from: t0) })
            s.nights.append(n)
            var met = [Double](repeating: 0, count: 96)
            for slot in 31..<80 { met[slot] = Double(slot % 7) / 2 }
            s.activity_profile[day] = met
            s.activity_daily[day] = DailyStat(active_kcal: 412, total_kcal: 1874, steps: 7320, distance_m: 5200)
        }
        var nap = NightRow(); nap.wake_ymd = today; nap.ymd = today; nap.start = "13:10"; nap.end = "13:45"; nap.in_bed_h = 0.58
        nap.start_unix = Int64(Calendar.current.startOfDay(for: base).timeIntervalSince1970) + 47400; nap.end_unix = nap.start_unix! + 2100
        s.nights.append(nap)
        s.profile = Profile(sex: "O", age: 30, height_m: 1.75, weight_kg: 77, ring_size: 10)
        s.vitals.hrv = Trend(series: [52, 50, 53, 51, 41], latest: 41, baseline: 51.5, delta_pct: -20)
        s.vitals.rhr = Trend(series: [53, 52, 54, 53, 56], latest: 56, baseline: 53, delta_pct: 5.7)
        return s
    }

    private static func demoStage(_ e: Int) -> Int {
        if e < 24 || (420..<432).contains(e) || e > 912 { return 4 }
        let p = e % 180, c = e / 180
        if p < 40 { return 2 }
        if p < 95 - c * 14 { return 1 }
        return p < 150 - c * 8 ? 2 : 3
    }
    private static func demoPulse(_ k: Int, from t0: Int64) -> [Double] {
        let x = Double(k)
        let bpm: Double = 60 - 8 * sin(x / 29) + 2 * sin(x * 1.3)
        return [Double(t0) + x * 300, bpm]
    }
    private static func demoSlot(_ d: Int, _ k: Int, _ day0: Double) -> WorkoutDetector.Slot {
        let x = Double(k), start: Double = day0 - Double(d) * 86400 + x * 300
        var bpm: Double = 66 + 4 * sin(x / 9)
        bpm += Double((k * 7 + d) % 5)
        if d == 0, (170..<190).contains(k) { bpm += 17 }
        return .init(start: start, bpm: bpm, met: (130..<138).contains(k) ? 2 : 0.2)
    }
    static var slots: [WorkoutDetector.Slot] {
        let day0 = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        var out: [WorkoutDetector.Slot] = []
        for d in 0..<6 { for k in 96..<264 { out.append(demoSlot(d, k, day0)) } }
        return out
    }
    static var tags: [String: [DayTag]] {
        let t = TagStore.ymd(Date())
        return Dictionary(uniqueKeysWithValues: [(1, [DayTag.alcohol]), (4, [.alcohol, .meal]), (8, [.alcohol]), (11, [.meal])].map { (TagStore.shift(t, by: -$0.0), $0.1) })
    }

    static var workouts: [RecordedWorkout] {
        let start = Calendar.current.date(byAdding: .hour, value: -20, to: Date())!
        var w = RecordedWorkout(kind: .strength, start: start)
        w.end = start.addingTimeInterval(3100)
        w.samples = stride(from: 0, to: 3100, by: 5).compactMap { t in
            (900..<1080).contains(t) ? nil : PulseSample(t: start.timeIntervalSince1970 + Double(t), bpm: 118 + Int(26 * sin(Double(t) / 130)) + t % 4)
        }
        return [w]
    }
    static var activeWorkout: RecordedWorkout {
        let start = Date().addingTimeInterval(-1460)
        var w = RecordedWorkout(kind: .strength, start: start)
        w.samples = stride(from: 0, to: 1460, by: 5).map { PulseSample(t: start.timeIntervalSince1970 + Double($0), bpm: 120 + Int(20 * sin(Double($0) / 90))) }
        return w
    }
    private static func day(_ i: Int) -> Date { Calendar.current.date(byAdding: .day, value: -i, to: Calendar.current.startOfDay(for: Date()))! }
    static var food: [Date: DayFood] {
        Dictionary(uniqueKeysWithValues: (0..<28).map { (day($0), $0 == 0 ? DayFood(kcal: 1240, protein: 96, carbs: 118, fat: 38) : DayFood(kcal: 2050 + Double($0 % 5) * 40, protein: 150, carbs: 200, fat: 60)) })
    }
    static var weights: [WeighIn] { (0..<60).reversed().map { WeighIn(day: day($0), kg: 77 + Double($0) * 0.07 + (($0 * 7) % 5 == 0 ? 0.3 : -0.1)) } }
    static var lifts: [LiftEntry] {
        [("Squat", 400, 120, 1, 88), ("Squat", 210, 130, 1, 84), ("Squat", 20, 137.5, 1, 78), ("Bench press", 390, 85, 1, 88), ("Bench press", 30, 92.5, 1, 78),
         ("Deadlift", 410, 150, 1, 88), ("Deadlift", 260, 155, 2, 85), ("Deadlift", 120, 165, 1, 81), ("Deadlift", 12, 170, 1, 78)]
            .map { LiftEntry(lift: $0.0, date: day($0.1), kg: Double($0.2), reps: $0.3, bodyKg: Double($0.4)) }
    }
    static var goals: UserGoals {
        let done = CommandLine.arguments.contains("-demoReached")
        return .init(targetKg: done ? 85 : 74, startKg: 88, lifts: ["Deadlift": done ? 170 : 180], sleep: [.falling])
    }
    static var healthWorkouts: [HealthWorkout] {
        [3, 5, 10, 12, 17, 19, 24, 26].map { HealthWorkout(id: UUID(), name: "Strength", source: "Gravitus", start: day($0).addingTimeInterval(64000), end: day($0).addingTimeInterval(67300), kcal: nil) }
    }
    static var bloods: [BloodResult] {
        func r(_ ago: Int, _ n: String, _ v: Double, _ u: String, _ lo: Double?, _ hi: Double?) -> BloodResult { .init(date: day(ago), name: n, value: v, unit: u, low: lo, high: hi) }
        return [r(20, "Ferritin", 24, "ug/L", 30, 400), r(300, "Ferritin", 41, "ug/L", 30, 400), r(20, "HbA1c", 34, "mmol/mol", nil, 42), r(300, "Hb A1c (mmol/mol)", 39, "mMol/Mol", nil, 42),
                r(20, "Triglycerides", 1.1, "mmol/L", nil, 2.3), r(300, "Triglycerides", 2.6, "mmol/L", nil, 2.3), r(20, "Vitamin D", 62, "nmol/L", 50, 200), r(300, "Vitamin D", 60, "nmol/L", 50, 200)]
    }
    static var bloodNotes: [BloodNote] { [BloodNote(day: day(300), kg: nil, text: "Before starting the cut")] }
    static var history: HealthHistory {
        .init(weights: (0..<400).map { WeighIn(day: day($0), kg: 77 + Double($0) * 0.03) },
              food: Dictionary(uniqueKeysWithValues: (1..<400).map { (day($0), $0 > 150 ? DayFood(kcal: 2900, protein: 110, carbs: 330, fat: 110) : DayFood(kcal: 2100, protein: 152, carbs: 200, fat: 62)) }),
              workouts: (0..<400).filter { $0 % ($0 > 150 ? 4 : 2) == 0 }.map { day($0) })
    }
    #else
    static let active = false
    static func summary(today: String) -> Summary { Summary() }
    #endif
}
