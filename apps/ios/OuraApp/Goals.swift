import SwiftUI

enum SleepIssue: String, Codable, CaseIterable, Identifiable {
    case falling, waking, short
    var id: String { rawValue }
    var title: String { switch self { case .falling: "Falling asleep"; case .waking: "Waking in the night"; case .short: "Not enough hours" } }
    var icon: String { switch self { case .falling: "moon.zzz"; case .waking: "eye"; case .short: "hourglass" } }
    var plan: String {
        switch self {
        case .falling: "Your wind-down reminder comes 30 minutes earlier. Dim the lights and put your phone down when it arrives."
        case .waking: "Tag alcohol, late caffeine and late meals, and the app will show whether your nights change after them."
        case .short: "Your bedtime is set 30 minutes earlier, for more time in bed."
        }
    }
}

struct UserGoals: Codable, Equatable {
    struct Hit: Codable, Equatable { let title: String; let date: Date }
    var targetKg: Double?
    var startKg: Double?
    var lifts: [String: Double] = [:]
    var sleep: [SleepIssue] = []
    var hits: [Hit] = []
}

enum GoalMath {
    /// Uses the trend, so one light morning can't finish a goal.
    static func reached(_ g: WeightGoal, target: Double?, _ c: CutStats) -> Bool {
        guard let target, let now = c.trendKg, c.lossPerWeek != nil else { return false }
        switch g { case .cut, .recomp: return now <= target; case .gain: return now >= target; case .maintain: return false }
    }
    /// Once the weight is reached, food goes to maintenance until something new is chosen.
    static func effective(_ g: WeightGoal, target: Double?, _ c: CutStats) -> WeightGoal { reached(g, target: target, c) ? .maintain : g }
    static func progress(start: Double?, target: Double?, now: Double?) -> Double? {
        guard let start, let target, let now, abs(target - start) >= 0.5 else { return nil }
        return min(1, max(0, (now - start) / (target - start)))
    }
    /// Weeks at a steady pace: three quarters of a percent down, or a quarter of a percent up.
    static func weeks(from now: Double, to target: Double, loss: Double = 0.0075) -> Int {
        guard now > 0, abs(now - target) >= 0.1 else { return 0 }
        return Int((abs(now - target) / (now * (target < now ? loss : 0.0025))).rounded(.up))
    }
    /// The bottom of the healthy weight range for a height. Targets never go under it.
    static func lowest(heightM: Double?) -> Double { max(40, (heightM.map { 18.5 * $0 * $0 } ?? 50).rounded(.up)) }
    static func nextLift(after kg: Double) -> Double { max(kg + 2.5, (kg * 1.025 / 2.5).rounded() * 2.5) }
    static func liftsReached(_ goals: [String: Double], _ all: [LiftEntry]) -> [(lift: String, goal: Double, best: Double)] {
        goals.compactMap { name, goal in
            let best = all.filter { $0.lift == name }.map(\.kg).max() ?? 0
            return best >= goal ? (name, goal, best) : nil
        }
        .sorted { $0.lift < $1.lift }
    }
    static func kg(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) + " kg" }
}

@MainActor
final class GoalStore: ObservableObject {
    static let shared = GoalStore()
    @Published var goals: UserGoals { didSet { if !DemoData.active { LocalStore.save(goals, "goals") } } }
    private init() {
        goals = LocalStore.load(UserGoals.self, "goals") ?? UserGoals()
        #if DEBUG
        if DemoData.active { goals = DemoData.goals }
        #endif
    }
    static var needsSetup: Bool { DemoData.active ? CommandLine.arguments.contains("-demoGoals") : !UserDefaults.standard.bool(forKey: "goal.setup") }
    func hit(_ title: String) { goals.hits.append(.init(title: title, date: Date())) }
}

/// Shown on Today when a goal has been met. It stays until the next step is chosen.
struct GoalReachedCard: View {
    let title: String, detail: String, main: String, other: String
    let onMain: () -> Void, onOther: () -> Void
    @State private var power = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 14) {
            Reactor(level: power, color: Glow.amber)
                .overlay { Image(systemName: "trophy.fill").font(.system(size: 42)).foregroundStyle(Glow.amber).scaleEffect(0.6 + 0.4 * power) }
                .frame(maxWidth: 170)
            Text(title).font(Glow.title(22)).multilineTextAlignment(.center)
            Text(detail).font(.subheadline).foregroundStyle(Glow.soft).multilineTextAlignment(.center)
            PillButton(title: main, action: onMain)
            Button(other, action: onOther).font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.plain)
        }
        .foregroundStyle(Glow.text).glowCard()
        .onAppear { withAnimation(reduceMotion ? nil : .spring(response: 1.2, dampingFraction: 0.7)) { power = 1 } }
        .sensoryFeedback(.success, trigger: power)
    }
}

struct GoalCards: View {
    let cut: CutStats
    let onEdit: () -> Void
    @ObservedObject private var store = GoalStore.shared
    @ObservedObject private var lifts = LiftStore.shared
    @AppStorage("goal.weight") private var goal = WeightGoal.cut
    var body: some View {
        if let t = store.goals.targetKg, GoalMath.reached(goal, target: t, cut) {
            GoalReachedCard(title: "You reached \(GoalMath.kg(t))",
                            detail: (store.goals.startKg.map { "That’s \(GoalMath.kg(abs($0 - t))) \(goal == .gain ? "gained" : "lost"). " } ?? "") + "Your food target has moved to maintenance, so you can hold it.",
                            main: "Hold this weight", other: "Set a new target",
                            onMain: { store.hit("Reached \(GoalMath.kg(t))"); withAnimation { goal = .maintain; store.goals.targetKg = nil } }, onOther: onEdit)
        }
        ForEach(GoalMath.liftsReached(store.goals.lifts, lifts.all), id: \.lift) { l in
            let next = GoalMath.nextLift(after: l.best)
            GoalReachedCard(title: "\(l.lift): \(GoalMath.kg(l.best))", detail: "You hit your \(GoalMath.kg(l.goal)) goal. Ready for the next one?",
                            main: "Aim for \(GoalMath.kg(next))", other: "Leave it there",
                            onMain: { store.hit("\(l.lift) \(GoalMath.kg(l.best))"); withAnimation { store.goals.lifts[l.lift] = next } },
                            onOther: { store.hit("\(l.lift) \(GoalMath.kg(l.best))"); withAnimation { store.goals.lifts[l.lift] = nil } })
        }
    }
}

/// Large minus and plus buttons around one number.
struct BigStepper: View {
    let label: String
    @Binding var value: Double
    var unit = ""
    var step = 1.0
    let range: ClosedRange<Double>
    var body: some View {
        HStack {
            button("minus", -step)
            VStack(spacing: 0) {
                Text(value.formatted(.number.precision(.fractionLength(0...1)))).font(Glow.number(48)).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.subheadline).foregroundStyle(Glow.soft) }
            }
            .frame(maxWidth: .infinity)
            button("plus", step)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue("\(value.formatted()) \(unit)")
        .accessibilityAdjustableAction { change($0 == .increment ? step : -step) }
    }
    private func change(_ d: Double) { withAnimation(.snappy(duration: 0.2)) { value = min(range.upperBound, max(range.lowerBound, value + d)) } }
    private func button(_ icon: String, _ d: Double) -> some View {
        Button { change(d) } label: { Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Glow.teal).frame(width: 58, height: 58).background(Glow.teal.opacity(0.12), in: Circle()).overlay(Circle().strokeBorder(Glow.teal.opacity(0.4))) }
            .buttonStyle(PressStyle()).buttonRepeatBehavior(.enabled)
    }
}

/// A few questions, one at a time. Used on first opening and again from the profile.
struct GoalBuilder: View {
    enum Step: Int, CaseIterable { case goal, target, training, strength, sleep, reminders, about, plan }
    let profile: Profile?
    let onDone: () -> Void
    @State private var step: Step
    @State private var goal = WeightGoal.cut
    @State private var target = 75.0
    @State private var weekly = 4.0
    @State private var lifts: [String: Double] = [:]
    @State private var sleep: Set<SleepIssue> = []
    @State private var weighs = 7.0
    @State private var water = 5.0
    @State private var about: EditableProfile
    @State private var loaded = false
    @State private var problem: String?
    @State private var saving = false
    @ObservedObject private var health = HealthReader.shared
    @ObservedObject private var store = GoalStore.shared
    @ObservedObject private var liftStore = LiftStore.shared
    @Environment(\.dismiss) private var dismiss

    init(profile: Profile?, onDone: @escaping () -> Void) {
        self.profile = profile; self.onDone = onDone
        _about = State(initialValue: EditableProfile(profile))
        var first = Step.goal
        if let i = CommandLine.arguments.firstIndex(of: "-demoGoals"), i + 1 < CommandLine.arguments.count, let n = Int(CommandLine.arguments[i + 1]), let s = Step(rawValue: n) { first = s }
        _step = State(initialValue: first)
    }

    private var steps: [Step] { Step.allCases.filter { ($0 != .target || goal != .maintain) && ($0 != .about || !ProfileStore.exists) } }
    private var current: Double { health.weights.last?.kg ?? (ProfileStore.exists ? profile?.weight_kg : nil) ?? about.weightKg }
    private var floorKg: Double { GoalMath.lowest(heightM: ProfileStore.exists ? profile?.height_m : nil) }
    private var targetRange: ClosedRange<Double> { goal.losing ? min(floorKg, current - 0.5)...max(current - 0.5, floorKg) : (current + 0.5)...(current + 60) }
    private func best(_ l: String) -> Double? { liftStore.all.filter { $0.lift == l }.map(\.kg).max() }

    var body: some View {
        ZStack {
            GlowBackground(tint: step == .sleep ? Glow.violet : Glow.teal)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    if let i = steps.firstIndex(of: step), i > 0 { Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Back") }
                    HStack(spacing: 5) { ForEach(steps, id: \.self) { s in Capsule().fill(s.rawValue <= step.rawValue ? Glow.teal : Color.white.opacity(0.14)).frame(height: 4) } }.accessibilityHidden(true)
                    Button(GoalStore.needsSetup ? "Skip" : "Cancel") { UserDefaults.standard.set(true, forKey: "goal.setup"); dismiss() }.frame(minHeight: 44)
                }
                .foregroundStyle(Glow.teal).buttonStyle(.plain).padding(.horizontal, 18).padding(.top, 6)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { page }.padding(.horizontal, 20).padding(.vertical, 24).frame(maxWidth: .infinity, alignment: .leading).id(step)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                }
                .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
                if let problem { Text(problem).font(.footnote).foregroundStyle(Glow.amber).padding(.horizontal, 20) }
                PillButton(title: step == .plan ? "Start" : "Next") { step == .plan ? finish() : move(1) }.disabled(saving).padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .foregroundStyle(Glow.text).onAppear(perform: load)
    }

    private func title(_ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(t).font(Glow.title(28)).fixedSize(horizontal: false, vertical: true); Text(d).font(.body).foregroundStyle(Glow.soft).fixedSize(horizontal: false, vertical: true) }.padding(.bottom, 8)
    }
    private func option(_ t: String, _ d: String, _ icon: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { tap() } } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).foregroundStyle(on ? Glow.teal : Glow.soft).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) { Text(t).font(.headline); if !d.isEmpty { Text(d).font(.subheadline).foregroundStyle(Glow.soft).multilineTextAlignment(.leading) } }
                Spacer(); Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Glow.teal : Glow.soft)
            }
            .padding(18).frame(maxWidth: .infinity, minHeight: 72).background(on ? Glow.teal.opacity(0.12) : Glow.card, in: HudShape()).overlay(HudShape().strokeBorder(on ? Glow.teal : Glow.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .goal:
            title("What are you working towards?", "This sets your daily food target.")
            option("Lose fat and get stronger", "A smaller cut with high protein", "bolt.fill", on: goal == .recomp) { goal = .recomp }
            option("Lose fat", "The quicker way down", "arrow.down.right", on: goal == .cut) { goal = .cut }
            option("Stay where I am", "Eat what you burn", "equal", on: goal == .maintain) { goal = .maintain }
            option("Build muscle", "Eat a little over what you burn", "arrow.up.right", on: goal == .gain) { goal = .gain }
        case .target:
            title("What’s your goal weight?", "You’re \(GoalMath.kg(current)) now.")
            BigStepper(label: "Goal weight", value: $target, unit: "kg", step: 0.5, range: targetRange).glowCard()
            let w = GoalMath.weeks(from: current, to: target, loss: goal.weeklyLoss)
            Text("About \(w) week\(w == 1 ? "" : "s") at a steady pace. Going slower helps you keep your strength.").font(.subheadline).foregroundStyle(Glow.soft)
        case .training:
            title("How often do you want to train?", "You’ll get a nudge when a week starts to slip.")
            BigStepper(label: "Sessions a week", value: $weekly, unit: weekly == 1 ? "session a week" : "sessions a week", range: 1...7).glowCard()
        case .strength:
            title("Any strength goals?", goal == .recomp ? "Pick the lifts you want to push while the fat comes off." : "Pick the lifts you care about. You can skip this.")
            ForEach(names, id: \.self) { n in
                VStack(spacing: 14) {
                    Toggle(isOn: Binding(get: { lifts[n] != nil }, set: { on in withAnimation(.snappy) { lifts[n] = on ? GoalMath.nextLift(after: best(n) ?? 57.5) : nil } })) {
                        VStack(alignment: .leading, spacing: 2) { Text(n).font(.headline); Text(best(n).map { "Best \(GoalMath.kg($0))" } ?? "No PB added yet").font(.subheadline).foregroundStyle(Glow.soft) }
                    }
                    .tint(Glow.teal)
                    if lifts[n] != nil { BigStepper(label: "\(n) goal", value: Binding(get: { lifts[n] ?? 0 }, set: { lifts[n] = $0 }), unit: "kg goal", step: 2.5, range: (best(n).map { $0 + 0.5 } ?? 20)...500) }
                }
                .glowCard()
            }
        case .sleep:
            title("Do you struggle with sleep?", "Choose any that fit, or none.")
            ForEach(SleepIssue.allCases) { i in option(i.title, "", i.icon, on: sleep.contains(i)) { if sleep.contains(i) { sleep.remove(i) } else { sleep.insert(i) } } }
        case .reminders:
            title("How should I keep you on track?", "Reminders show on your lock screen. You can switch any of them off in your profile.")
            VStack(spacing: 12) { Text("Weigh-ins a week").font(.headline); BigStepper(label: "Weigh-ins a week", value: $weighs, range: 1...7) }.glowCard()
            VStack(spacing: 12) { Text("Water reminders a day").font(.headline); BigStepper(label: "Water reminders a day", value: $water, range: 0...8) }.glowCard()
            Text("You’ll also get breakfast, lunch, dinner, stand-up, gym and bedtime reminders.").font(.subheadline).foregroundStyle(Glow.soft)
        case .about:
            title("A bit about you", "Used for calories and heart rate zones. It stays on this iPhone.")
            Button { importProfile() } label: { Label("Fill in from Apple Health", systemImage: "heart.text.square").font(.headline).foregroundStyle(Glow.teal).frame(minHeight: 44) }.buttonStyle(.plain)
            Picker("Biological sex", selection: $about.sex) { Text("Male").tag("M"); Text("Female").tag("F"); Text("Other").tag("O") }.pickerStyle(.segmented)
            VStack(spacing: 12) { Text("Age").font(.headline); BigStepper(label: "Age", value: $about.age, unit: "years", range: 16...100) }.glowCard()
            VStack(spacing: 12) { Text("Height").font(.headline); BigStepper(label: "Height", value: $about.heightCm, unit: "cm", range: 120...220) }.glowCard()
            VStack(spacing: 12) { Text("Weight").font(.headline); BigStepper(label: "Weight", value: $about.weightKg, unit: "kg", step: 0.5, range: 40...300) }.glowCard()
        case .plan:
            title("Here’s your plan", "Change it any time from your profile.")
            VStack(alignment: .leading, spacing: 16) {
                line("target", goal == .maintain ? "Hold your weight" : goal == .recomp ? "Get stronger while cutting to \(GoalMath.kg(target))" : "\(goal.title) to \(GoalMath.kg(target))")
                if goal == .recomp { line("fork.knife", "High protein, about \(Int((current * 2 / 5).rounded() * 5)) g a day") }
                line("dumbbell.fill", "Train \(Int(weekly)) time\(weekly == 1 ? "" : "s") a week")
                ForEach(lifts.sorted { $0.key < $1.key }, id: \.key) { line("trophy.fill", "\($0.key) \(GoalMath.kg($0.value))") }
                line("scalemass", "Weigh in \(weighs == 7 ? "every day" : "\(Int(weighs)) time\(weighs == 1 ? "" : "s") a week")")
                if water > 0 { line("drop.fill", "\(Int(water)) water reminder\(water == 1 ? "" : "s") a day") }
            }
            .glowCard()
            ForEach(SleepIssue.allCases.filter(sleep.contains)) { i in
                VStack(alignment: .leading, spacing: 6) { Label(i.title, systemImage: i.icon).font(.headline).labelStyle(TintedLabel(color: Glow.violet)); Text(i.plan).font(.subheadline).foregroundStyle(Glow.soft) }.glowCard()
            }
            Text("Tap Start and allow notifications, so the reminders can reach you.").font(.subheadline).foregroundStyle(Glow.soft)
        }
    }
    private var names: [String] { let n = liftStore.names; return n + ["Deadlift", "Bench Press", "Squat"].filter { d in !n.contains { $0.caseInsensitiveCompare(d) == .orderedSame } } }
    private func line(_ icon: String, _ t: String) -> some View { HStack(spacing: 14) { Image(systemName: icon).foregroundStyle(Glow.amber).frame(width: 26); Text(t).font(.body.weight(.medium)) } }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let d = UserDefaults.standard, g = store.goals
        goal = d.string(forKey: "goal.weight").flatMap(WeightGoal.init) ?? .recomp
        weekly = Double(d.object(forKey: "goal.sessions") as? Int ?? 4)
        weighs = Double(d.object(forKey: "goal.weighs") as? Int ?? 7); water = Double(d.object(forKey: "remind.water.count") as? Int ?? 5)
        lifts = g.lifts; sleep = Set(g.sleep)
        target = g.targetKg ?? suggested
    }
    private var suggested: Double { ((goal == .gain ? current * 1.03 : current * 0.95) * 2).rounded() / 2 }
    private func move(_ n: Int) {
        guard let i = steps.firstIndex(of: step), steps.indices.contains(i + n) else { return }
        let next = steps[i + n]
        if next == .target, n > 0 {
            // A target on the wrong side of today's weight belongs to the last goal.
            if goal.losing ? target >= current : target <= current { target = suggested }
            target = min(targetRange.upperBound, max(targetRange.lowerBound, target))
        }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { step = next }
    }
    private func importProfile() {
        HealthProfileImporter.load { r in
            switch r {
            case .success(let h):
                if let v = h.sex { about.sex = v }
                if let v = h.age, v > 0 { about.age = v }
                if let v = h.heightCm { about.heightCm = v.rounded() }
                if let v = h.weightKg { about.weightKg = (v * 2).rounded() / 2 }
                problem = nil
            case .failure(let e): problem = e.localizedDescription
            }
        }
    }
    private func finish() {
        if !ProfileStore.exists { do { try ProfileStore.save(about) } catch { problem = "Could not save: \(error.localizedDescription)"; return } }
        saving = true
        let d = UserDefaults.standard, old = d.string(forKey: "goal.weight")
        d.set(goal.rawValue, forKey: "goal.weight"); d.set(Int(weekly), forKey: "goal.sessions"); d.set(Int(weighs), forKey: "goal.weighs"); d.set(Int(water), forKey: "remind.water.count")
        d.set(true, forKey: "goal.setup"); d.set(true, forKey: "remind.prompt.done")
        var g = store.goals
        let t = goal == .maintain ? nil : target
        if g.targetKg != t || old != goal.rawValue { g.startKg = t == nil ? nil : current }
        g.targetKg = t; g.lifts = lifts; g.sleep = SleepIssue.allCases.filter(sleep.contains)
        store.goals = g
        Task { _ = await Reminders.turnOn(); onDone(); dismiss() }
    }
}

/// The goals block at the top of the profile.
struct GoalsSection: View {
    let profile: Profile?
    let onSaved: () -> Void
    @State private var editing = false
    @ObservedObject private var store = GoalStore.shared
    @AppStorage("goal.weight") private var goal = WeightGoal.cut
    @AppStorage("goal.sessions") private var weekly = 4
    @AppStorage("goal.weighs") private var weighs = 7
    var body: some View {
        Section {
            LabeledContent("Aim", value: goal.title + (store.goals.targetKg.map { ", \(GoalMath.kg($0))" } ?? ""))
            LabeledContent("Training", value: "\(weekly) a week")
            Stepper("Weigh-ins: \(weighs) a week", value: $weighs, in: 1...7).onChange(of: weighs) { _, _ in Task { await Reminders.refresh() } }
            ForEach(store.goals.lifts.sorted { $0.key < $1.key }, id: \.key) { LabeledContent($0.key, value: GoalMath.kg($0.value)) }
            if !store.goals.sleep.isEmpty { LabeledContent("Sleep", value: store.goals.sleep.map(\.title).joined(separator: ", ")) }
            ForEach(store.goals.hits.suffix(5).reversed(), id: \.date) { h in
                Label { HStack { Text(h.title); Spacer(); Text(h.date.formatted(.dateTime.day().month(.abbreviated))).foregroundStyle(Glow.soft) } } icon: { Image(systemName: "trophy.fill").foregroundStyle(Glow.amber) }
            }
            Button("Change my goals") { editing = true }.foregroundStyle(Glow.teal)
        } header: { Text("Your goals") }
        .fullScreenCover(isPresented: $editing) { GoalBuilder(profile: profile, onDone: onSaved) }
    }
}
