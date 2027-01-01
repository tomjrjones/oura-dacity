import Foundation
import UIKit

/// One place that turns today's numbers into what the reminders and widgets use,
/// whether the app is open or iOS has woken it in the background.
@MainActor
enum CoachFeed {
    static func publish(_ s: Summary, now: Date = Date()) async {
        guard !DemoData.active else { return }
        let c = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let today = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let d = UserDefaults.standard, health = HealthReader.shared
        let goal = d.string(forKey: "goal.weight").flatMap(WeightGoal.init) ?? .cut
        let cut = CutStats(weights: health.weights, food: health.food, today: now)
        let b = MorningBrief.make(s, today: today, cut: cut, goal: GoalMath.effective(goal, target: GoalStore.shared.goals.targetKg, cut), hasProfile: ProfileStore.exists)
        let recovery = Recovery.estimate(s, today: today)
        await Reminders.update(.init(day: now, moved: ProfileStore.exists ? s.activity_daily[today]?.active_kcal : nil,
                                     moveGoal: d.object(forKey: "goal.move") as? Double ?? 500, recovery: recovery?.score, kcal: b.kcal, protein: b.protein,
                                     weekly: d.object(forKey: "goal.sessions") as? Int ?? 4,
                                     wake: Reminders.usualWake(s.nights.compactMap(\.end_unix).sorted().map { Date(timeIntervalSince1970: Double($0)) }),
                                     call: recovery?.call, sleepHours: s.night(forDay: today)?.in_bed_h, sleepScore: (s.night(forDay: today)?.sleep_score?.score).map { Int($0.rounded()) }))
        updateWidget(now: now)
        if UIApplication.shared.applicationState != .active, (6..<21).contains(Calendar.current.component(.hour, from: now)), d.string(forKey: "ill.nudged") != today,
           let check = BodyCheck.make(s, today: today), check.alert, await Reminders.bodyNudge(check) { d.set(today, forKey: "ill.nudged") }
        if UIApplication.shared.applicationState != .active, health.readable, (9..<21).contains(Calendar.current.component(.hour, from: now)),
           now.timeIntervalSince1970 - max(d.double(forKey: "muscle.nudged"), d.double(forKey: "muscle.seen")) > 7 * 86400 {
            let g = MuscleGuard.current(s, now: now)
            if g.state == .slipping, await Reminders.muscleNudge(g) { d.set(now.timeIntervalSince1970, forKey: "muscle.nudged") }
        }
    }

    /// Food and training can change without the ring, so this runs after every Apple Health read too.
    static func updateWidget(now: Date = Date()) {
        guard !DemoData.active else { return }
        let c = LocalStore.load(CoachContext.self, "coach-context"), health = HealthReader.shared
        let fresh = c.map { Calendar.current.isDate($0.day, inSameDayAs: now) } ?? false
        // A locked phone can't read Apple Health: leave the last good numbers alone.
        guard !health.connected || health.readable else { return }
        let cal = Calendar.current, pulse = RingSync.shared.lastPulse, eaten = health.food[cal.startOfDay(for: now)]?.kcal ?? 0, weekly = c?.weekly ?? 4
        let week = Coach.sessions(WorkoutRecorder.shared.history, health.workouts, now: now), weighs = UserDefaults.standard.object(forKey: "goal.weighs") as? Int ?? 7
        WidgetSnapshot(day: now, recovery: fresh ? c?.recovery : nil, call: fresh ? c?.call : nil, kcalTarget: c?.kcal,
                       eaten: health.connected ? Int(health.food[Calendar.current.startOfDay(for: now)]?.kcal ?? 0) : nil,
                       moved: fresh ? c?.moved.map { Int($0) } : nil, moveGoal: Int(c?.moveGoal ?? 500),
                       sessions: week.count, weekly: weekly, sleepHours: fresh ? c?.sleepHours : nil, sleepScore: fresh ? c?.sleepScore : nil,
                       bpm: pulse?.bpm, bpmAt: pulse?.at,
                       weighed: !health.connected ? nil : health.weights.last.map { cal.isDate($0.day, inSameDayAs: now) } ?? false ? .done : Reminders.weighDay(now, perWeek: weighs) ? .todo : .notDue,
                       logged: !health.connected ? nil : eaten >= Double(c?.kcal ?? 2000) * 0.6 ? .done : eaten > 0 ? .part : .todo,
                       trained: week.contains { cal.isDate($0, inSameDayAs: now) } ? .done : week.count >= weekly ? .notDue : .todo, nextGym: GymHabit.upcoming(now: now)).save()
    }

    /// New ring data is no use to a widget until it has been turned into today's numbers.
    static func recompute() async {
        await WorkGate.shared.acquire()
        let s: Summary = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: Core.base()) }
        }
        await WorkGate.shared.release()
        guard s.error == nil else { return }
        await RingSync.shared.adoptStoredReading()
        await publish(s)
        await WorkoutDetector.shared.scan(s, recorded: WorkoutRecorder.shared.history, health: HealthReader.shared.workouts)
        await WalkFinder.shared.check()
        await checkStress(s)
    }

    /// Only speaks up about the last hour or so; older strain is for the Vitals page.
    static func checkStress(_ s: Summary) async {
        guard !DemoData.active, UIApplication.shared.applicationState != .active, let today = await DayStress.today(s) else { return }
        let d = UserDefaults.standard, now = Date()
        guard today.strainedNow(now), now.timeIntervalSince1970 - d.double(forKey: "stress.nudged") > 4 * 3600 else { return }
        if await Reminders.stressNudge() { d.set(now.timeIntervalSince1970, forKey: "stress.nudged") }
    }

    /// Called when Apple Health wakes the app for steps or food: a chance to fetch ring data as well.
    static func syncRingIfStale() async {
        let ring = RingSync.shared, app = UIApplication.shared
        guard app.applicationState != .active, WorkoutRecorder.shared.active == nil,
              ring.lastSuccessfulSyncAt.map({ Date().timeIntervalSince($0) > 2 * 3600 }) ?? true else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        id = app.beginBackgroundTask(withName: "ring-sync") {
            Task { @MainActor in
                RingSync.shared.pause()
                if id != .invalid { app.endBackgroundTask(id); id = .invalid }
            }
        }
        if await ring.syncInBackground() { await recompute() }
        if id != .invalid { app.endBackgroundTask(id); id = .invalid }
    }
}
