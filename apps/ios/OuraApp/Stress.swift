import SwiftUI

/// Daytime strain: heart rate above your own daytime normal while you were sitting still.
/// The ring can't tell worry from coffee or a hot room, and the wording never claims it can.
struct DayStress: Equatable {
    enum Level: Int, CaseIterable { case calm, steady, raised, high }
    struct Point: Equatable { let start: Date; let level: Level }
    struct Baseline: Equatable { let middle: Double; let spread: Double }
    typealias Slot = WorkoutDetector.Slot

    var points: [Point] = []
    var raisedMinutes: Int { points.filter { $0.level.rawValue >= 2 }.count * 5 }
    var enough: Bool { points.count >= 12 }
    var title: String { !enough ? "Not enough quiet time yet" : raisedMinutes >= 120 ? "A demanding day" : raisedMinutes >= 45 ? "Some strain" : "Mostly calm" }

    /// Readings taken awake and sitting still, at least half an hour after moving about.
    static func still(_ slots: [Slot], skip: [DateInterval]) -> [Slot] {
        let skip = skip.map { ($0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970) }
        var moved = -Double.infinity, out: [Slot] = []
        for s in slots.sorted(by: { $0.start < $1.start }) {
            if let m = s.met, m >= 1 { moved = s.start + WorkoutDetector.slotSeconds }
            guard let m = s.met, m < 0.5, s.bpm != nil, s.start - moved >= 1800, !skip.contains(where: { $0.0 <= s.start && s.start < $0.1 }) else { continue }
            out.append(s)
        }
        return out
    }

    /// Half an hour or more of raised readings in the last ninety minutes, still going.
    func strainedNow(_ now: Date) -> Bool {
        let recent = points.filter { $0.start > now.addingTimeInterval(-5400) && $0.start <= now }, up = recent.filter { $0.level.rawValue >= 2 }
        return up.count >= 6 && (up.last.map { now.timeIntervalSince($0.start) <= 2700 } ?? false)
    }
    @MainActor static func today(_ s: Summary) async -> DayStress? {
        let detector = WorkoutDetector.shared, own = WorkoutRecorder.shared.history, other = HealthReader.shared.workouts
        if detector.slots.isEmpty { await detector.scan(s, recorded: own, health: other) }
        let slots = detector.slots, skip = skip(s, workouts: own.map { ($0.start, $0.end ?? Date()) } + other.map { ($0.start, $0.end) })
        return await Task.detached(priority: .utility) { () -> DayStress? in
            let still = DayStress.still(slots, skip: skip), now = Date()
            return DayStress.baseline(still, before: Calendar.current.startOfDay(for: now)).map { DayStress.make(still, day: now, base: $0) }
        }.value
    }

    static func baseline(_ still: [Slot], before: Date, calendar: Calendar = .current) -> Baseline? {
        let end = before.timeIntervalSince1970
        let past = still.filter { $0.start < end && $0.start >= end - 14 * 86400 }
        guard past.count >= 40, Set(past.map { calendar.startOfDay(for: Date(timeIntervalSince1970: $0.start)) }).count >= 3 else { return nil }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        let bpm = past.compactMap(\.bpm), mid = median(bpm)
        // Scaled so it reads like a standard deviation, and never so small that noise counts.
        return .init(middle: mid, spread: max(5, 1.48 * median(bpm.map { abs($0 - mid) })))
    }

    static func make(_ still: [Slot], day: Date, base: Baseline, calendar: Calendar = .current) -> DayStress {
        let a = calendar.startOfDay(for: day).timeIntervalSince1970, b = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))!.timeIntervalSince1970
        return .init(points: still.filter { $0.start >= a && $0.start < b }.compactMap { s in
            s.bpm.map { bpm in
                let z = (bpm - base.middle) / base.spread
                return Point(start: Date(timeIntervalSince1970: s.start), level: z < -0.5 ? .calm : z < 1 ? .steady : z < 2 ? .raised : .high)
            }
        })
    }

    /// Nights in bed, and workouts with the time a heart takes to settle afterwards.
    static func skip(_ s: Summary, workouts: [(Date, Date)]) -> [DateInterval] {
        s.nights.compactMap { n in
            guard let a = n.start_unix, let b = n.end_unix, b > a else { return nil }
            return DateInterval(start: Date(timeIntervalSince1970: Double(a) - 900), end: Date(timeIntervalSince1970: Double(b) + 900))
        } + workouts.filter { $0.1 > $0.0 }.map { DateInterval(start: $0.0, end: $0.1.addingTimeInterval(2700)) }
    }
}

struct StressCard: View {
    let s: Summary
    @ObservedObject private var detector = WorkoutDetector.shared
    @State private var today: DayStress?
    @State private var ready = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Daytime stress", systemImage: "brain.head.profile").font(.headline.weight(.medium)).labelStyle(TintedLabel(color: Glow.amber))
            if let today {
                HStack(alignment: .firstTextBaseline) {
                    Text(today.title).font(.title3.weight(.semibold)); Spacer()
                    if today.enough { Text(SleepNight.text(Double(today.raisedMinutes)) + " raised").font(.subheadline.monospacedDigit()).foregroundStyle(Glow.soft) }
                }
                strip(today)
                Text("Your heart rate compared with your daytime normal, counting only times you were sitting still. Caffeine, heat and illness raise it too.").font(.footnote).foregroundStyle(Glow.soft)
            } else {
                Text(ready ? "Learning your daytime normal. It needs about three days of wearing the ring." : "Working it out").font(.subheadline).foregroundStyle(Glow.soft)
            }
        }
        .foregroundStyle(Glow.text).glowCard()
        .task(id: "\(detector.slots.count)|\(s.nights.count)") {
            today = await DayStress.today(s)
            ready = true
        }
    }

    private func strip(_ d: DayStress) -> some View {
        let day = Calendar.current.startOfDay(for: Date())
        return VStack(spacing: 5) {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(Glow.line))
                let w = size.width / 288
                for p in d.points {
                    let x = p.start.timeIntervalSince(day) / 300 * w, h = size.height * (Double(p.level.rawValue) + 1) / 4
                    ctx.fill(Path(CGRect(x: x, y: size.height - h, width: max(1, w * 0.85), height: h)), with: .color([Glow.blue, Glow.teal, Glow.amber, Glow.coral][p.level.rawValue]))
                }
            }
            .frame(height: 54)
            HStack { Text("00:00"); Spacer(); Text("06:00"); Spacer(); Text("12:00"); Spacer(); Text("18:00"); Spacer(); Text("24:00") }.font(.caption2.monospacedDigit()).foregroundStyle(Glow.soft)
            HStack(spacing: 14) {
                ForEach(Array(zip(["Calm", "Normal", "Raised", "High"], [Glow.blue, Glow.teal, Glow.amber, Glow.coral])), id: \.0) { n, c in
                    HStack(spacing: 5) { Circle().fill(c).frame(width: 7, height: 7); Text(n) }
                }
                Spacer()
            }
            .font(.caption).foregroundStyle(Glow.soft).padding(.top, 3)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(d.raisedMinutes) minutes raised so far today")
    }
}
