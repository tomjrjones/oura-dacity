import CoreMotion
import SwiftUI
import UserNotifications

/// What Today last worked out, kept so a background wake can use it.
struct CoachContext: Codable, Equatable {
    var day: Date; var moved: Double?; var moveGoal: Double; var recovery: Int?; var kcal: Int?; var protein: Int?; var weekly: Int
    /// Minutes after midnight, from recent nights. Nil until there are three.
    var wake: Int? = nil
    var call: String? = nil
    var sleepHours: Double? = nil
    var sleepScore: Int? = nil
}

/// Plans reminders ahead. Each time the app wakes with newer numbers the whole plan is rewritten,
/// so something already done (a walk, a meal, a session) takes its reminder away.
enum Reminders {
    enum Kind: String, CaseIterable, Identifiable {
        case stand, water, breakfast, lunch, dinner, meals, weigh, gym, goals, walk, muscle, stress, ill, bed
        var id: String { rawValue }
        var key: String { "remind." + rawValue }
        var title: String {
            switch self { case .stand: "Stand up and move"; case .water: "Drink water"; case .breakfast: "Breakfast"; case .lunch: "Lunch"; case .dinner: "Dinner"; case .stress: "Stress check"; case .ill: "Body check"; case .walk: "Ask about walks"; case .muscle: "Muscle guard"; case .meals: "Finish my food log"; case .gym: "Get to the gym"; case .goals: "Move and protein goals"; case .weigh: "Morning weigh-in"; case .bed: "Bedtime" }
        }
        var detail: String {
            switch self {
            case .stand: "After an hour without steps, 9 am to 9 pm"
            case .meals: "At 8:30 pm, if the day looks short"
            case .water: "Spread through the day"
            case .breakfast, .lunch, .dinner: "Eat, then log it"
            case .muscle: "If your lifts slip while you’re losing weight"
            case .walk: "When it looks like you’ve been for one"
            case .ill: "If several overnight readings shift together"
            case .stress: "When your heart rate has stayed up while you’re sitting still"
            case .gym: "After a couple of days off, or when your weekly goal is slipping"
            case .goals: "Early evening, if you’re well short"
            case .weigh: "Soon after you wake, as often as you chose in your goals"
            case .bed: "Before the bedtime that gives you 8 hours"
            }
        }
        var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    }
    struct Plan: Equatable { let id: String; let at: Date; let title: String; let body: String }

    // MARK: Rules

    static func stand(lastMoved: Date, now: Date, calendar: Calendar = .current) -> [Plan] {
        var out: [Plan] = []
        var at = lastMoved.addingTimeInterval(3600)
        while at <= now { at += 3600 }
        let seen = lastMoved.formatted(date: .omitted, time: .shortened)
        for i in 0..<3 {
            let t = at.addingTimeInterval(Double(i) * 3600)
            guard calendar.isDate(t, inSameDayAs: now), (9..<21).contains(calendar.component(.hour, from: t)) else { continue }
            out.append(.init(id: "stand.\(i)", at: t, title: "Time to stand up", body: "Your phone hasn’t counted any real steps since \(seen). Two minutes on your feet will do."))
        }
        return out
    }

    static let mealTimes: [Kind: Int] = [.breakfast: 480, .lunch: 765, .dinner: 1110]
    static func minutes(_ k: Kind) -> Int { UserDefaults.standard.object(forKey: k.key + ".at") as? Int ?? mealTimes[k] ?? 720 }

    /// `today` is nil when Apple Health couldn't be read, which is not the same as nothing eaten.
    /// Days ahead are planned without knowing, then rewritten once food has been logged.
    static func meals(today: DayFood?, target: Int?, times: [Kind: Int] = mealTimes, now: Date, calendar: Calendar = .current) -> [Plan] {
        var out: [Plan] = []
        let had = today?.kcal ?? 0, goal = Double(target ?? 2000)
        let list: [(Kind, String, Double, String)] = [(.breakfast, "Breakfast time", 1, "Start with some protein, then log it."),
                                                      (.lunch, "Lunch time", goal * 0.5, "Eat, then log it while you remember."),
                                                      (.dinner, "Dinner time", goal * 0.85, "")]
        for d in 0..<3 {
            for (k, title, enough, text) in list where d > 0 || had < enough {
                guard let t = time(d, times[k] ?? 720, now, calendar) else { continue }
                let left = Int(((goal - had) / 10).rounded() * 10)
                let body = k != .dinner ? text : d == 0 && had > 0 && left > 0 && target != nil ? "You had about \(left) kcal left at your last check. Log it when you’re done." : "Finish the day on target, then log it."
                out.append(.init(id: "\(k.rawValue).\(d)", at: t, title: title, body: body))
            }
        }
        if had < goal * 0.6, let t = time(0, 20 * 60 + 30, now, calendar) {
            out.append(.init(id: "meals.0", at: t, title: "Is your food log up to date?", body: had < 1 ? "Nothing is logged for today yet." : "\(Int(had)) kcal logged so far. Add anything you’ve missed."))
        }
        return out
    }

    /// Evenly spread from an hour after waking until 8 pm.
    static func water(count: Int, wake: Int?, now: Date, calendar: Calendar = .current) -> [Plan] {
        guard count > 0 else { return [] }
        let first: Int = min(12 * 60, max(7 * 60, (wake ?? 420) + 60))
        let gap: Double = count > 1 ? Double(20 * 60 - first) / Double(count - 1) : 0
        let text = ["Top yourself up.", "Have a glass now.", "Keep it going."]
        var out: [Plan] = []
        for d in 0..<3 {
            for i in 0..<count {
                let at: Int = first + Int(Double(i) * gap)
                guard let t = time(d, at, now, calendar) else { continue }
                let body: String = i == 0 ? "Start the day with a big glass." : text[i % 3]
                out.append(Plan(id: "water.\(d).\(i)", at: t, title: "Drink some water", body: body))
            }
        }
        return out
    }

    /// Spreads the chosen number of weigh-ins over the week, always starting on Monday.
    static func weighDay(_ date: Date, perWeek: Int, calendar: Calendar = .current) -> Bool {
        (calendar.component(.weekday, from: date) + 5) % 7 * perWeek % 7 < perWeek
    }

    static func gym(sessions: [Date], last: Date?, weekly: Int, recoveryToday: Int?, habit: GymHabit? = nil, now: Date, calendar: Calendar = .current) -> [Plan] {
        // Once your days are known, other days are only used when none of them is coming up.
        let days = (0..<4).filter { n in calendar.date(byAdding: .day, value: n, to: now).map { habit?.days[calendar.component(.weekday, from: $0)] != nil } ?? false }
        if let habit, !days.isEmpty, days.count < 4 {
            return gymPlan(days, sessions, last, weekly, recoveryToday, habit, now, calendar)
        }
        return gymPlan(Array(0..<4), sessions, last, weekly, recoveryToday, habit, now, calendar)
    }
    private static func gymPlan(_ days: [Int], _ sessions: [Date], _ last: Date?, _ weekly: Int, _ recoveryToday: Int?, _ habit: GymHabit?, _ now: Date, _ calendar: Calendar) -> [Plan] {
        for ahead in days {
            guard let d = calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: now)),
                  case let usual = habit?.days[calendar.component(.weekday, from: d)], case let m = max(0, usual.map { $0 - 60 } ?? 990),
                  let t = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: d), t > now,
                  let week = calendar.dateInterval(of: .weekOfYear, for: t) else { continue }
            if ahead == 0, (recoveryToday ?? 100) < 60 || sessions.contains(where: { calendar.isDate($0, inSameDayAs: now) }) { continue }
            let toGo = weekly - sessions.filter { week.contains($0) }.count
            let daysLeft = (calendar.dateComponents([.day], from: d, to: week.end).day ?? 0)
            let off = last.map { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: d).day ?? 0 }
            guard toGo > 0 else { continue }
            if let usual, let at = calendar.date(bySettingHour: usual / 60, minute: usual % 60, second: 0, of: d) {
                return [.init(id: "gym.0", at: t, title: "Gym day", body: "You usually train around \(at.formatted(date: .omitted, time: .shortened)) on \(at.formatted(.dateTime.weekday(.wide)))s. \(toGo) to go this week.")]
            }
            if let off, off >= (weekly >= 4 ? 2 : 3) {
                return [.init(id: "gym.0", at: t, title: "\(off) days since the gym", body: "\(toGo) to go for your \(weekly) this week. Today’s a good day for one.")]
            }
            if toGo >= daysLeft {
                return [.init(id: "gym.0", at: t, title: "Gym today?", body: "\(toGo) session\(toGo == 1 ? "" : "s") to go and \(daysLeft) day\(daysLeft == 1 ? "" : "s") left this week.")]
            }
        }
        return []
    }

    static func goals(_ c: CoachContext?, protein: Double?, asOf: String, now: Date, calendar: Calendar = .current) -> [Plan] {
        guard let c, calendar.isDate(c.day, inSameDayAs: now) else { return [] }
        var out: [Plan] = []
        func at(_ h: Int, _ m: Int) -> Date? { calendar.date(bySettingHour: h, minute: m, second: 0, of: now).flatMap { $0 > now ? $0 : nil } }
        // Never push someone to move on a day the app is telling them to rest.
        if let t = at(17, 30), let moved = c.moved, moved < c.moveGoal * 0.75, (c.recovery ?? 100) >= 60 {
            out.append(.init(id: "goal.move", at: t, title: "Time for a walk?", body: "You’d burned \(Int(moved)) of \(Int(c.moveGoal)) kcal moving at your last sync. Twenty minutes would help."))
        }
        if let t = at(19, 0), let protein, let goal = c.protein, Double(goal) - protein >= 30 {
            out.append(.init(id: "goal.protein", at: t, title: "Protein check", body: "You had \(goal - Int(protein)) g to go at \(asOf)."))
        }
        return out
    }

    /// The usual waking time, taken from the middle of recent nights so one lie-in doesn't move it.
    static func usualWake(_ wakes: [Date], calendar: Calendar = .current) -> Int? {
        let m = wakes.suffix(14).map { calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }.sorted()
        return m.count >= 3 ? m[m.count / 2] : nil
    }

    private static func time(_ day: Int, _ minutes: Int, _ now: Date, _ calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now))
            .flatMap { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0) }.flatMap { $0 > now ? $0 : nil }
    }

    static func weigh(doneToday: Bool, wake: Int?, perWeek: Int = 7, now: Date, calendar: Calendar = .current) -> [Plan] {
        let m = min(12 * 60, max(5 * 60, (wake ?? 435) + 15))
        return (doneToday ? [1, 2] : [0, 1, 2]).compactMap { d in
            time(d, m, now, calendar).flatMap { weighDay($0, perWeek: perWeek, calendar: calendar) ? $0 : nil }.map { .init(id: "weigh.\(d)", at: $0, title: "Morning weigh-in", body: "Hop on the scales before breakfast. Same time, same scales keeps your trend honest.") }
        }
    }

    /// Eight hours asleep plus half an hour in bed awake, kept between 9 pm and midnight.
    static func bedtime(wake: Int?, issues: [SleepIssue] = []) -> Int { min(24 * 60, max(21 * 60, (wake ?? 420) + 24 * 60 - 510 - (issues.contains(.short) ? 30 : 0))) }

    static func bed(wake: Int?, issues: [SleepIssue] = [], now: Date, calendar: Calendar = .current) -> [Plan] {
        let bed = bedtime(wake: wake, issues: issues)
        let lead = issues.contains(.falling) ? 75 : 45
        let label = calendar.date(byAdding: .minute, value: bed, to: calendar.startOfDay(for: now))?.formatted(date: .omitted, time: .shortened) ?? ""
        return [0, 1, 2].compactMap { d in
            time(d, bed - lead, now, calendar).map { .init(id: "bed.\(d)", at: $0, title: "Start winding down", body: "In bed by \(label) gives you a full 8 hours. Check your ring has enough charge for the night.") }
        }
    }

    // MARK: Applying

    private static let contextFile = "coach-context"
    private static let pedometer = CMPedometer()

    @MainActor static func update(_ c: CoachContext) async {
        LocalStore.save(c, contextFile)
        await refresh()
    }

    /// The last ten minutes in which the phone counted a real walk, looking back three hours.
    private static func lastMoved(now: Date) async -> Date? {
        guard CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() == .authorized else { return nil }
        for i in 0..<18 {
            let end = now.addingTimeInterval(Double(-i) * 600)
            let steps: Int? = await withCheckedContinuation { done in
                pedometer.queryPedometerData(from: end.addingTimeInterval(-600), to: end) { d, _ in done.resume(returning: d?.numberOfSteps.intValue) }
            }
            guard let steps else { return nil }
            if steps >= 40 { return end }
        }
        return now.addingTimeInterval(-3 * 3600)
    }

    @MainActor static func refresh(now: Date = Date()) async {
        guard !DemoData.active else { return }
        let centre = UNUserNotificationCenter.current()
        guard await centre.notificationSettings().authorizationStatus == .authorized else { return }
        let health = HealthReader.shared, recorder = WorkoutRecorder.shared
        let c = LocalStore.load(CoachContext.self, contextFile)
        let readable = health.connected && health.readable
        let eaten = health.food[Calendar.current.startOfDay(for: now)]

        var plans: [Plan] = []
        var replaced: [Kind] = []
        func put(_ k: Kind, _ make: () -> [Plan]) { replaced.append(k); if k.isOn { plans += make() } }
        func food(_ f: DayFood?) {
            let all = meals(today: f, target: c?.kcal, times: [.breakfast: minutes(.breakfast), .lunch: minutes(.lunch), .dinner: minutes(.dinner)], now: now)
            for k in [Kind.breakfast, .lunch, .dinner, .meals] { put(k) { all.filter { $0.id.hasPrefix(k.rawValue + ".") } } }
        }
        let perWeek = UserDefaults.standard.object(forKey: "goal.weighs") as? Int ?? 7

        if recorder.active != nil { put(.stand) { [] } }
        else if let moved = await lastMoved(now: now) { put(.stand) { stand(lastMoved: moved, now: now) } }
        else { put(.stand) { [] } }
        put(.bed) { bed(wake: c?.wake, issues: GoalStore.shared.goals.sleep, now: now) }
        put(.water) { water(count: UserDefaults.standard.object(forKey: "remind.water.count") as? Int ?? 5, wake: c?.wake, now: now) }
        // While the phone is locked Apple Health can't be read, so those plans are left as they were.
        if readable {
            food(eaten)
            let sessions = GymHabit.sessions()
            put(.gym) { gym(sessions: Coach.sessions(recorder.history, health.workouts, now: now), last: sessions.max(), weekly: c?.weekly ?? 4,
                            recoveryToday: c.flatMap { Calendar.current.isDate($0.day, inSameDayAs: now) ? $0.recovery : nil }, habit: GymHabit.find(sessions, now: now), now: now) }
            put(.weigh) { weigh(doneToday: health.weights.last.map { Calendar.current.isDate($0.day, inSameDayAs: now) } ?? false, wake: c?.wake, perWeek: perWeek, now: now) }
            put(.goals) { goals(c, protein: eaten?.protein ?? 0, asOf: now.formatted(date: .omitted, time: .shortened), now: now) }
        } else if !health.connected {
            food(nil); put(.gym) { [] }
            put(.weigh) { weigh(doneToday: false, wake: c?.wake, perWeek: perWeek, now: now) }
            put(.goals) { goals(c, protein: nil, asOf: "", now: now) }
        }
        let prefixes = replaced.map { k -> String in switch k { case .stand: "stand."; case .gym: "gym."; case .goals: "goal."; default: k.rawValue + "." } } + ["nudge.", "meal."]
        let old = await centre.pendingNotificationRequests().map(\.identifier).filter { id in prefixes.contains { id.hasPrefix($0) } }
        centre.removePendingNotificationRequests(withIdentifiers: old)
        for p in plans {
            let n = UNMutableNotificationContent(); n.title = p.title; n.body = p.body; n.sound = .default
            n.threadIdentifier = String(p.id.prefix { $0 != "." })
            try? await centre.add(.init(identifier: p.id, content: n, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, p.at.timeIntervalSince(now)), repeats: false)))
        }
        dlog("reminders", "planned \(plans.map(\.id).joined(separator: ","))")
    }

    static func muscleNudge(_ g: MuscleGuard) async -> Bool {
        guard Kind.muscle.isOn, let worst = g.lifts.first else { return false }
        let n = UNMutableNotificationContent(); n.title = "Your lifts are slipping"; n.sound = .default; n.threadIdentifier = "muscle"
        n.body = "\(worst.name) is down \(Int(abs(worst.change).rounded()))% while you’ve been losing weight. " + (g.reasons.first ?? "Open the app to see what might help.")
        return (try? await UNUserNotificationCenter.current().add(.init(identifier: "muscle.now", content: n, trigger: nil))) != nil
    }

    static func bodyNudge(_ c: BodyCheck) async -> Bool {
        guard Kind.ill.isOn else { return false }
        let n = UNMutableNotificationContent(); n.title = "Take it easy today"; n.sound = .default; n.threadIdentifier = "ill"
        n.body = c.signals.joined(separator: ". ") + ". That can show up before you feel ill."
        return (try? await UNUserNotificationCenter.current().add(.init(identifier: "ill.now", content: n, trigger: nil))) != nil
    }

    /// Sent straight away, because it's about right now.
    static func stressNudge() async -> Bool {
        guard Kind.stress.isOn, (9..<21).contains(Calendar.current.component(.hour, from: Date())) else { return false }
        let n = UNMutableNotificationContent(); n.title = "Take five minutes"; n.sound = .default; n.threadIdentifier = "stress"
        n.body = "Your heart rate has been above your normal while sitting still. Step away, breathe slowly or have some water."
        return (try? await UNUserNotificationCenter.current().add(.init(identifier: "stress.now", content: n, trigger: nil))) != nil
    }

    /// Asks for what the reminders need. False when notifications are refused.
    @MainActor static func turnOn() async -> Bool {
        guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return false }
        if CMPedometer.isStepCountingAvailable() {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                pedometer.queryPedometerData(from: Date().addingTimeInterval(-60), to: Date()) { _, _ in done.resume() }
            }
        }
        // Asks only about what's new: steps, used to wake the app when you walk.
        await HealthReader.shared.connect()
        await refresh()
        return true
    }
}

struct RemindersSection: View {
    @State private var status: UNAuthorizationStatus = .notDetermined
    var body: some View {
        Section {
            if status == .authorized {
                ForEach(Reminders.Kind.allCases) { KindRow(kind: $0) }
                if CMPedometer.authorizationStatus() == .denied {
                    Text("Stand-up reminders need Motion & Fitness, in the Settings app under Oura-dacity.").font(.footnote).foregroundStyle(Glow.amber)
                }
            } else if status == .denied {
                Text("Notifications are off for Oura-dacity. Turn them on in the Settings app.").font(.subheadline).foregroundStyle(Glow.amber)
            } else {
                Button("Turn on reminders") { Task { _ = await Reminders.turnOn(); await check() } }.foregroundStyle(Glow.teal)
            }
        } header: { Text("Reminders") } footer: {
            Text("iOS decides when the app can check for new steps and meals, so a reminder can sometimes arrive just after you’ve done it.")
        }
        .task { await check() }
    }
    private func check() async { status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
}

private struct MealTime: View {
    let kind: Reminders.Kind
    @AppStorage private var at: Int
    init(kind: Reminders.Kind) { self.kind = kind; _at = AppStorage(wrappedValue: Reminders.mealTimes[kind] ?? 720, kind.key + ".at") }
    var body: some View {
        DatePicker("\(kind.title) time", selection: Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(at) * 60) },
            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); at = (c.hour ?? 12) * 60 + (c.minute ?? 0); Task { await Reminders.refresh() } }), displayedComponents: .hourAndMinute)
    }
}
private struct WaterCount: View {
    @AppStorage("remind.water.count") private var n = 5
    var body: some View { Stepper("\(n) a day", value: $n, in: 1...8).onChange(of: n) { _, _ in Task { await Reminders.refresh() } } }
}

private struct KindRow: View {
    let kind: Reminders.Kind
    @AppStorage private var on: Bool
    init(kind: Reminders.Kind) { self.kind = kind; _on = AppStorage(wrappedValue: true, kind.key) }
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                Text(kind.detail).font(.footnote).foregroundStyle(Glow.soft)
            }
        }
        .onChange(of: on) { _, _ in Task { await Reminders.refresh() } }
        if on, Reminders.mealTimes[kind] != nil { MealTime(kind: kind) }
        if on, kind == .water { WaterCount() }
    }
}

/// Shown on Today until the question has been answered.
struct ReminderPrompt: View {
    @Binding var ask: Bool
    static func needed() async -> Bool {
        #if DEBUG
        if DemoData.active { return CommandLine.arguments.contains("-demoRemind") }
        #endif
        guard !UserDefaults.standard.bool(forKey: "remind.prompt.done") else { return false }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
    }
    private func finish() { UserDefaults.standard.set(true, forKey: "remind.prompt.done"); withAnimation { ask = false } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "bell.badge.fill").font(.system(size: 20)).foregroundStyle(Glow.violet).frame(width: 44, height: 44).background(Glow.violet.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("Want a nudge?").font(.headline.weight(.medium)).foregroundStyle(Glow.text)
                    Text("Get reminded to eat, drink, stand up, weigh in, train and get to bed. They stop once you’ve done the thing. Choose which ones in your details.").font(.subheadline).foregroundStyle(Glow.soft)
                }
            }
            PillButton(title: "Turn on reminders", icon: "bell.fill") { Task { _ = await Reminders.turnOn(); finish() } }
            Button("Not now", action: finish).font(.subheadline).foregroundStyle(Glow.soft).frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.plain)
        }
        .glowCard()
    }
}
