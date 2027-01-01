import Foundation

/// A stretch that looks like training: heart rate well up while the ring also saw movement.
struct DetectedWorkout: Identifiable, Equatable {
    let start: Date
    let end: Date
    let average: Int
    let peak: Int
    var id: Double { start.timeIntervalSince1970 }
}

/// Suggests workouts that were never started in the app. Always a suggestion: nothing is
/// saved until the person says so.
@MainActor
final class WorkoutDetector: ObservableObject {
    static let shared = WorkoutDetector()
    /// Five minutes of the day. `met` is movement above rest, nil where the ring has none.
    struct Slot: Equatable { let start: Double; let bpm: Double?; let met: Double? }
    nonisolated static let slotSeconds = 300.0

    @Published private(set) var found: [DetectedWorkout] = []
    @Published private(set) var slots: [Slot] = []
    private static let dismissedKey = "detector.dismissed"

    nonisolated static func detect(_ slots: [Slot], resting: Double, maxHR: Double) -> [DetectedWorkout] {
        // Thirty percent of the way from resting to maximum is the usual line for
        // moderate exercise; the floor keeps a stressful meeting from counting.
        let line = max(resting + 0.3 * (maxHR - resting), resting + 30)
        var out: [DetectedWorkout] = []
        var run: [Slot] = []
        func close() {
            defer { run = [] }
            guard let first = run.first, let last = run.last else { return }
            let bpm = run.compactMap(\.bpm), met = run.compactMap(\.met)
            let length = last.start + slotSeconds - first.start
            guard length >= 900, bpm.count >= 3, !met.isEmpty,
                  met.reduce(0, +) / Double(met.count) >= 0.8 else { return }
            out.append(.init(start: Date(timeIntervalSince1970: first.start), end: Date(timeIntervalSince1970: last.start + slotSeconds),
                             average: Int((bpm.reduce(0, +) / Double(bpm.count)).rounded()), peak: Int((bpm.max() ?? 0).rounded())))
        }
        for s in slots.sorted(by: { $0.start < $1.start }) {
            guard let bpm = s.bpm, bpm >= line else { continue }
            // Up to ten minutes without a raised reading: rest between sets, or a lost signal.
            if let last = run.last, s.start - last.start > slotSeconds + 600 { close() }
            run.append(s)
        }
        close()
        return out
    }

    func scan(_ s: Summary, recorded: [RecordedWorkout], health: [HealthWorkout]) async {
        #if DEBUG
        if DemoData.active {
            if slots.isEmpty { slots = DemoData.slots }
            if CommandLine.arguments.contains("-demoDetected") {
                let t = Calendar.current.startOfDay(for: Date()).addingTimeInterval(7 * 3600 + 1800)
                found = [.init(start: t, end: t.addingTimeInterval(3000), average: 124, peak: 151)]
            }
            return
        }
        #endif
        guard WorkCoordinator.shared.available else { return }
        let profile = s.activity_profile, tz = HourlyHR.tzOffset
        let loaded = await Task.detached(priority: .utility) { Self.load(tz: tz, movement: profile) }.value
        if slots != loaded { slots = loaded }
        guard let age = s.profile?.age, ProfileStore.exists else { return }
        let resting = s.vitals.rhr.baseline ?? s.vitals.rhr.latest ?? 60
        let dismissed = UserDefaults.standard.array(forKey: Self.dismissedKey) as? [Double] ?? []
        let taken = recorded.map { ($0.start, $0.end ?? Date()) } + health.map { ($0.start, $0.end) }
            + dismissed.map { (Date(timeIntervalSince1970: $0), Date(timeIntervalSince1970: $0 + 1)) }
        let now = Date()
        found = Self.detect(loaded, resting: resting, maxHR: WorkoutStats.maxHR(age: age))
            .filter { d in
                now.timeIntervalSince(d.end) > 600 && now.timeIntervalSince(d.end) < 2 * 86400
                    && !taken.contains { $0.0 < d.end && $0.1 > d.start }
            }
            .reversed()
    }

    nonisolated private static func load(tz: Int64, movement: [String: [Double]]) -> [Slot] {
        let json = hrBinsJson(dbPath: DB.readPath(), tzOffset: tz, days: 90, minutes: 5)
        guard let root = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return [] }
        if let e = root["error"] as? String { dlog("detector", e) }
        return (root["bins"] as? [[String: Any]] ?? []).compactMap { b in
            guard let unix = (b["unix"] as? NSNumber)?.doubleValue else { return nil }
            let hour = (b["hour"] as? NSNumber)?.intValue ?? 0, minute = (b["minute"] as? NSNumber)?.intValue ?? 0
            let day = movement[b["ymd"] as? String ?? ""] ?? [], i = hour * 4 + minute / 15
            return Slot(start: unix, bpm: (b["median"] as? NSNumber)?.doubleValue, met: i < day.count ? day[i] : nil)
        }
    }

    /// Ring heart rate during a workout logged in another app, if there was enough of it.
    func average(from: Date, to: Date) -> Int? {
        let b = slots.filter { $0.start + Self.slotSeconds / 2 >= from.timeIntervalSince1970 && $0.start + Self.slotSeconds / 2 <= to.timeIntervalSince1970 }.compactMap(\.bpm)
        return b.count >= 3 ? Int((b.reduce(0, +) / Double(b.count)).rounded()) : nil
    }

    func dismiss(_ d: DetectedWorkout) {
        let mid = d.start.timeIntervalSince1970 + d.end.timeIntervalSince(d.start) / 2
        let old = UserDefaults.standard.array(forKey: Self.dismissedKey) as? [Double] ?? []
        UserDefaults.standard.set(Array((old + [mid]).suffix(100)), forKey: Self.dismissedKey)
        found.removeAll { $0 == d }
    }

    func save(_ d: DetectedWorkout, as kind: WorkoutKind, to recorder: WorkoutRecorder) {
        recorder.add(RecordedWorkout(kind: kind, start: d.start, end: d.end, ringAverage: d.average, ringPeak: d.peak))
        found.removeAll { $0 == d }
    }
}
