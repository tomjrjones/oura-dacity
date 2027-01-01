import CoreMotion
import SwiftUI
import UserNotifications

struct FoundWalk: Identifiable, Equatable {
    let start: Date
    let end: Date
    /// From the phone. Nil when only the ring noticed, because the phone was left behind.
    var steps: Int?
    var id: Double { start.timeIntervalSince1970 }
    var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
}

/// Notices walks nobody started in the app and asks about them afterwards. Nothing is
/// saved until the person says yes.
@MainActor
final class WalkFinder: ObservableObject {
    static let shared = WalkFinder()
    struct Stretch: Equatable { let start: Date; let end: Date }
    @Published private(set) var found: [FoundWalk] = []
    private static let dismissedKey = "walk.dismissed"
    private let motion = CMMotionActivityManager(), pedometer = CMPedometer()

    /// Joins walking up across short stops, which dogs are good at.
    nonisolated static func join(_ walking: [Stretch], gap: TimeInterval = 240, least: TimeInterval = 600) -> [Stretch] {
        var runs: [(start: Date, end: Date, moving: TimeInterval)] = []
        for w in walking.sorted(by: { $0.start < $1.start }) where w.end > w.start {
            let length = w.end.timeIntervalSince(w.start)
            if let last = runs.last, w.start.timeIntervalSince(last.end) <= gap {
                runs[runs.count - 1] = (last.start, max(last.end, w.end), last.moving + length)
            } else { runs.append((w.start, w.end, length)) }
        }
        return runs.filter { $0.end.timeIntervalSince($0.start) >= least && $0.moving >= 0.6 * $0.end.timeIntervalSince($0.start) }.map { Stretch(start: $0.start, end: $0.end) }
    }

    /// Steady movement the ring saw. Its movement comes in quarter hours, so this needs two in a row.
    nonisolated static func fromRing(_ slots: [WorkoutDetector.Slot]) -> [Stretch] {
        let size = WorkoutDetector.slotSeconds
        let moving = slots.filter { ($0.met ?? 0) >= 1.5 }.map { Stretch(start: Date(timeIntervalSince1970: $0.start), end: Date(timeIntervalSince1970: $0.start + size)) }
        return join(moving, gap: 1, least: 1800)
    }

    private func phoneWalks(from: Date, to: Date) async -> [FoundWalk] {
        guard CMMotionActivityManager.isActivityAvailable(), CMMotionActivityManager.authorizationStatus() == .authorized else { return [] }
        let all: [CMMotionActivity] = await withCheckedContinuation { done in
            motion.queryActivityStarting(from: from, to: to, to: .main) { a, _ in done.resume(returning: a ?? []) }
        }
        var walking: [Stretch] = []
        for (i, a) in all.enumerated() where a.walking && !a.automotive && !a.cycling {
            walking.append(.init(start: a.startDate, end: i + 1 < all.count ? all[i + 1].startDate : to))
        }
        var out: [FoundWalk] = []
        for w in Self.join(walking) {
            let steps: Int = await withCheckedContinuation { done in
                pedometer.queryPedometerData(from: w.start, to: w.end) { d, _ in done.resume(returning: d?.numberOfSteps.intValue ?? 0) }
            }
            // Pottering round the kitchen is walking too, but not fifty steps a minute of it.
            if Double(steps) >= 50 * w.end.timeIntervalSince(w.start) / 60 { out.append(.init(start: w.start, end: w.end, steps: steps)) }
        }
        return out
    }

    func check(now: Date = Date()) async {
        #if DEBUG
        if DemoData.active {
            if CommandLine.arguments.contains("-demoWalk"), found.isEmpty { found = [.init(start: now.addingTimeInterval(-3300), end: now.addingTimeInterval(-1200), steps: 3640)] }
            return
        }
        #endif
        let from = now.addingTimeInterval(-86400)
        let phone = await phoneWalks(from: from, to: now)
        let detector = WorkoutDetector.shared, recorder = WorkoutRecorder.shared
        let ring = Self.fromRing(detector.slots).filter { r in r.end > from && !phone.contains { $0.start < r.end && $0.end > r.start } }
            .map { FoundWalk(start: $0.start, end: $0.end) }
        let dismissed = UserDefaults.standard.array(forKey: Self.dismissedKey) as? [Double] ?? []
        let taken: [(Date, Date)] = recorder.history.map { ($0.start, $0.end ?? now) } + HealthReader.shared.workouts.map { ($0.start, $0.end) }
            + detector.found.map { ($0.start, $0.end) } + dismissed.map { (Date(timeIntervalSince1970: $0), Date(timeIntervalSince1970: $0 + 1)) }
            + (recorder.active.map { [($0.start, now)] } ?? [])
        found = (phone + ring).filter { w in now.timeIntervalSince(w.end) > 300 && !taken.contains { $0.0 < w.end && $0.1 > w.start } }.sorted { $0.start > $1.start }
        await ask(now)
    }

    private func ask(_ now: Date) async {
        let d = UserDefaults.standard
        guard UIApplication.shared.applicationState != .active, Reminders.Kind.walk.isOn, (8..<22).contains(Calendar.current.component(.hour, from: now)),
              let w = found.first, now.timeIntervalSince(w.end) < 3 * 3600, w.start.timeIntervalSince1970 > d.double(forKey: "walk.asked") else { return }
        let n = UNMutableNotificationContent(); n.title = "Did you go for a walk?"; n.sound = .default; n.threadIdentifier = "walk"; n.categoryIdentifier = WalkReply.category
        n.body = "\(w.start.formatted(date: .omitted, time: .shortened)) to \(w.end.formatted(date: .omitted, time: .shortened))" + (w.steps.map { ", \($0.formatted()) steps." } ?? ".") + " Hold this to save it."
        n.userInfo = ["start": w.start.timeIntervalSince1970, "end": w.end.timeIntervalSince1970]
        if (try? await UNUserNotificationCenter.current().add(.init(identifier: "walk.ask", content: n, trigger: nil))) != nil { d.set(w.end.timeIntervalSince1970, forKey: "walk.asked") }
    }

    func save(start: Date, end: Date) {
        let recorder = WorkoutRecorder.shared
        if !recorder.history.contains(where: { $0.start < end && ($0.end ?? $0.start) > start }) {
            recorder.add(RecordedWorkout(kind: .walk, start: start, end: end, ringAverage: WorkoutDetector.shared.average(from: start, to: end)))
        }
        clear(start, end)
    }
    func dismiss(start: Date, end: Date) {
        let old = UserDefaults.standard.array(forKey: Self.dismissedKey) as? [Double] ?? []
        UserDefaults.standard.set(Array((old + [(start.timeIntervalSince1970 + end.timeIntervalSince1970) / 2]).suffix(100)), forKey: Self.dismissedKey)
        clear(start, end)
    }
    private func clear(_ start: Date, _ end: Date) {
        found.removeAll { $0.start < end && $0.end > start }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["walk.ask"])
    }
}

/// The Yes and No buttons on the notification itself.
final class WalkReply: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WalkReply(), category = "walk"
    static func register() {
        let c = UNUserNotificationCenter.current()
        c.delegate = shared
        c.setNotificationCategories([.init(identifier: category, actions: [.init(identifier: "yes", title: "Yes, save it"), .init(identifier: "no", title: "No")], intentIdentifiers: [])])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo, action = response.actionIdentifier
        guard let s = info["start"] as? Double, let e = info["end"] as? Double else { return }
        await MainActor.run {
            let start = Date(timeIntervalSince1970: s), end = Date(timeIntervalSince1970: e)
            if action == "yes" { WalkFinder.shared.save(start: start, end: end) } else if action == "no" { WalkFinder.shared.dismiss(start: start, end: end) }
        }
    }
}

struct WalkCard: View {
    let w: FoundWalk
    @ObservedObject private var finder = WalkFinder.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "figure.walk").font(.system(size: 20)).foregroundStyle(Glow.teal).frame(width: 50, height: 50).background(Glow.teal.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Did you go for a walk?").font(.headline.weight(.medium))
                    Text("\(Calendar.current.isDateInToday(w.start) ? "Today" : "Yesterday"), \(w.start.formatted(date: .omitted, time: .shortened)) to \(w.end.formatted(date: .omitted, time: .shortened))" + (w.steps.map { ". \($0.formatted()) steps." } ?? ". Your ring saw steady movement.")).font(.subheadline).foregroundStyle(Glow.soft)
                }
            }
            HStack(spacing: 10) {
                Button { withAnimation { finder.save(start: w.start, end: w.end) } } label: { Text("Yes, save it").foregroundStyle(Glow.hex(0x0b0f18)).frame(maxWidth: .infinity, minHeight: 46).background(Glow.brand, in: Capsule()) }
                Button { withAnimation { finder.dismiss(start: w.start, end: w.end) } } label: { Text("No").frame(maxWidth: .infinity, minHeight: 46).background(Color.white.opacity(0.08), in: Capsule()) }
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(PressStyle())
        }
        .foregroundStyle(Glow.text).glowCard()
    }
}
