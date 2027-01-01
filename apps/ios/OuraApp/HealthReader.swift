import Foundation
import HealthKit

struct DayFood: Equatable { var kcal = 0.0; var protein = 0.0; var carbs = 0.0; var fat = 0.0 }
struct WeighIn: Equatable, Identifiable { let day: Date; let kg: Double; var id: Date { day } }
struct HealthWorkout: Identifiable, Equatable {
    let id: UUID; let name: String; let source: String; let start: Date; let end: Date; let kcal: Double?
}

/// Reads what other apps put in Apple Health: food, weight and workouts. Read only.
@MainActor
final class HealthReader: ObservableObject {
    static let shared = HealthReader()
    @Published private(set) var connected = UserDefaults.standard.bool(forKey: "health.read.on") || DemoData.active
    @Published private(set) var food: [Date: DayFood] = [:]
    @Published private(set) var weights: [WeighIn] = []
    /// Two years of weigh-ins, to set old lifts against what you weighed then.
    @Published private(set) var weightHistory: [WeighIn] = []
    @Published private(set) var bodyFat: Double?
    @Published private(set) var workouts: [HealthWorkout] = []
    @Published private(set) var sources: [String: String] = [:]
    @Published private(set) var message: String?
    /// False when the last read failed, as it does while the phone is locked.
    private(set) var readable = false
    private var observing = false
    private let store = HKHealthStore()
    private let gram = HKUnit.gram()

    private static let quantities: [HKQuantityTypeIdentifier] =
        [.dietaryEnergyConsumed, .dietaryProtein, .dietaryCarbohydrates, .dietaryFatTotal, .bodyMass, .bodyFatPercentage, .stepCount]

    func connect() async {
        guard HKHealthStore.isHealthDataAvailable() else { message = "Apple Health isn’t available on this device."; return }
        var types: Set<HKObjectType> = [HKObjectType.workoutType()]
        for q in Self.quantities { types.insert(HKQuantityType(q)) }
        do {
            try await store.requestAuthorization(toShare: [], read: types)
            connected = true
            UserDefaults.standard.set(true, forKey: "health.read.on")
            observe()
            await refresh()
        } catch { message = "Apple Health couldn’t be opened: \(error.localizedDescription)" }
    }

    func refresh() async {
        #if DEBUG
        if DemoData.active {
            food = DemoData.food; weights = DemoData.weights; weightHistory = weights; workouts = DemoData.healthWorkouts; bodyFat = 17.8
            sources = ["food": "MyNetDiary", "weight": "RENPHO Health", "workouts": "Gravitus"]
            return
        }
        #endif
        guard connected, HKHealthStore.isHealthDataAvailable() else { return }
        async let kcal = daily(.dietaryEnergyConsumed, .kilocalorie())
        async let protein = daily(.dietaryProtein, gram)
        async let carbs = daily(.dietaryCarbohydrates, gram)
        async let fat = daily(.dietaryFatTotal, gram)
        async let mass = daily(.bodyMass, .gramUnit(with: .kilo), average: true, days: 730)
        async let fatPct = daily(.bodyFatPercentage, .percent(), average: true)
        async let found = loadWorkouts()
        let (k, p, c, f) = await (kcal, protein, carbs, fat)
        let m = await mass, pct = await fatPct, w = await found
        // Keep what was there rather than replace it with nothing.
        guard let k, let p, let c, let f, let m, let pct, let w else { readable = false; return }
        readable = true
        var out: [Date: DayFood] = [:]
        for (d, v) in k.values { out[d, default: DayFood()].kcal = v }
        for (d, v) in p.values { out[d, default: DayFood()].protein = v }
        for (d, v) in c.values { out[d, default: DayFood()].carbs = v }
        for (d, v) in f.values { out[d, default: DayFood()].fat = v }
        food = out
        weightHistory = m.values.map { WeighIn(day: $0.key, kg: $0.value) }.sorted { $0.day < $1.day }
        let recent = Calendar.current.date(byAdding: .day, value: -90, to: Calendar.current.startOfDay(for: Date()))!
        weights = weightHistory.filter { $0.day >= recent }
        if let kg = weights.last?.kg { ProfileStore.follow(weighIn: kg) }
        bodyFat = pct.values.max { $0.key < $1.key }.map { $0.value * 100 }
        workouts = w
        defer { CoachFeed.updateWidget() }
        sources = ["food": k.source, "weight": m.source, "workouts": workouts.first?.source].compactMapValues { $0 }
    }

    private func daily(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, average: Bool = false, days: Int = 90) async -> (values: [Date: Double], source: String?)? {
        let cal = Calendar.current
        let anchor = cal.startOfDay(for: Date())
        let from = cal.date(byAdding: .day, value: -days, to: anchor)!
        let options: HKStatisticsOptions = [average ? .discreteAverage : .cumulativeSum, .separateBySource]
        return await withCheckedContinuation { done in
            let q = HKStatisticsCollectionQuery(quantityType: HKQuantityType(id),
                                                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: from, end: nil),
                                                options: options, anchorDate: anchor, intervalComponents: DateComponents(day: 1))
            q.initialResultsHandler = { _, result, error in
                if let error, (error as? HKError)?.code != .errorNoData {
                    dlog("health", "\(id.rawValue): \(error.localizedDescription)")
                    done.resume(returning: nil); return
                }
                var values: [Date: Double] = [:]
                var source: String?
                result?.enumerateStatistics(from: from, to: Date()) { s, _ in
                    if let v = (average ? s.averageQuantity() : s.sumQuantity())?.doubleValue(for: unit), v > 0 {
                        values[s.startDate] = v
                        source = s.sources?.first?.name ?? source
                    }
                }
                done.resume(returning: (values, source))
            }
            store.execute(q)
        }
    }

    /// Wakes the app, at most hourly for steps, so reminders can be dropped once something is done.
    func observe() {
        guard connected, !observing, !DemoData.active, HKHealthStore.isHealthDataAvailable() else { return }
        observing = true
        for (type, often) in [(HKQuantityType(.stepCount), .hourly), (HKQuantityType(.dietaryEnergyConsumed), .immediate), (HKQuantityType(.bodyMass), .immediate), (HKObjectType.workoutType(), .immediate)] as [(HKSampleType, HKUpdateFrequency)] {
            store.execute(HKObserverQuery(sampleType: type, predicate: nil) { _, finished, error in
                guard error == nil else { finished(); return }
                Task { @MainActor in
                    await HealthReader.shared.refresh()
                    await Reminders.refresh()
                    await CoachFeed.syncRingIfStale()
                    await WalkFinder.shared.check()
                    finished()
                }
            })
            store.enableBackgroundDelivery(for: type, frequency: often) { ok, error in
                if !ok { dlog("health", "no background updates for \(type.identifier): \(error?.localizedDescription ?? "")") }
            }
        }
    }

    /// Everything around old blood tests, from five weeks before the first one.
    func history(since first: Date) async -> HealthHistory {
        #if DEBUG
        if DemoData.active { return DemoData.history }
        #endif
        let days = min(3650, max(90, Int(Date().timeIntervalSince(first) / 86400) + 40))
        let own = WorkoutRecorder.shared.history.filter { $0.end != nil }
        guard connected, HKHealthStore.isHealthDataAvailable() else { return .init(workouts: own.map(\.start)) }
        async let mass = daily(.bodyMass, .gramUnit(with: .kilo), average: true, days: days)
        async let kcal = daily(.dietaryEnergyConsumed, .kilocalorie(), days: days)
        async let protein = daily(.dietaryProtein, gram, days: days)
        async let carbs = daily(.dietaryCarbohydrates, gram, days: days)
        async let fat = daily(.dietaryFatTotal, gram, days: days)
        async let found = loadWorkouts(days: days, limit: HKObjectQueryNoLimit)
        let (m, k, p, c, f, w) = await (mass, kcal, protein, carbs, fat, found)
        var food: [Date: DayFood] = [:]
        for (d, v) in k?.values ?? [:] { food[d] = DayFood(kcal: v, protein: p?.values[d] ?? 0, carbs: c?.values[d] ?? 0, fat: f?.values[d] ?? 0) }
        let other = (w ?? []).filter { h in !own.contains { $0.start < h.end && ($0.end ?? $0.start) > h.start } }
        return .init(weights: (m?.values ?? [:]).map { WeighIn(day: $0.key, kg: $0.value) }.sorted { $0.day < $1.day }, food: food, workouts: own.map(\.start) + other.map(\.start))
    }

    private func loadWorkouts(days: Int = 90, limit: Int = 200) async -> [HealthWorkout]? {
        let from = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        return await withCheckedContinuation { done in
            let q = HKSampleQuery(sampleType: .workoutType(), predicate: HKQuery.predicateForSamples(withStart: from, end: nil),
                                  limit: limit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, _ in
                guard let samples else { done.resume(returning: nil); return }
                let own = Bundle.main.bundleIdentifier
                done.resume(returning: (samples as? [HKWorkout] ?? [])
                    .filter { $0.sourceRevision.source.bundleIdentifier != own }
                    .map { w in
                        HealthWorkout(id: w.uuid, name: Self.name(w.workoutActivityType), source: w.sourceRevision.source.name,
                                      start: w.startDate, end: w.endDate,
                                      kcal: w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()))
                    })
            }
            store.execute(q)
        }
    }

    nonisolated private static func name(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "Strength"
        case .running: return "Run"
        case .walking: return "Walk"
        case .cycling: return "Cycle"
        case .highIntensityIntervalTraining: return "HIIT"
        case .swimming: return "Swim"
        case .rowing: return "Row"
        case .yoga: return "Yoga"
        default: return "Workout"
        }
    }
}
