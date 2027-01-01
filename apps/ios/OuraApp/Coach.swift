import SwiftUI
import UserNotifications

/// The four things the app is for: eat to plan, move more, rest when needed, train.
struct Coach: Equatable {
    struct Goal: Equatable { var value: String; var unit: String; var fraction: Double; var note: String; var over = false }
    var eat: Goal, move: Goal, rest: Goal, train: Goal

    /// Sessions since the week began, counting one logged in two apps once.
    /// Walks count towards moving, not towards the gym.
    static func sessions(_ recorded: [RecordedWorkout], _ health: [HealthWorkout], now: Date, calendar: Calendar = .current) -> [Date] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        let own = recorded.filter { $0.end != nil && $0.kind != .walk && week.contains($0.start) }
        let other = health.filter { h in !h.name.localizedCaseInsensitiveContains("walk") && week.contains(h.start) && !own.contains { $0.start < h.end && ($0.end ?? $0.start) > h.start } }
        return (own.map(\.start) + other.map(\.start)).sorted()
    }

    static func make(eaten: DayFood?, connected: Bool, brief: MorningBrief, moved: Double?, moveGoal: Double,
                     recovery: Recovery?, nights: Int, sessions: Int, weekly: Int) -> Coach {
        let eat: Goal
        if !connected { eat = .init(value: "–", unit: "", fraction: 0, note: "Connect Apple Health") }
        else if let target = brief.kcal {
            let had = Int(eaten?.kcal ?? 0), left = target - had
            let protein = brief.protein.map { max(0, $0 - Int(eaten?.protein ?? 0)) } ?? 0
            eat = .init(value: abs(left).formatted(), unit: left >= 0 ? "kcal left" : "kcal over", fraction: Double(had) / Double(target),
                        note: protein > 0 ? "\(protein) g protein to go" : "Protein done", over: left < 0)
        } else { eat = .init(value: Int(eaten?.kcal ?? 0).formatted(), unit: "kcal eaten", fraction: 0, note: "Target after a few days") }

        let move: Goal = moved.map { m in
            let left = Int((moveGoal - m).rounded())
            return .init(value: "\(Int(m))", unit: "kcal", fraction: m / max(1, moveGoal), note: left > 0 ? "\(left) to your goal" : "Goal done")
        } ?? .init(value: "–", unit: "", fraction: 0, note: "Builds as you wear it")

        let rest: Goal = recovery.map { .init(value: "\($0.score)", unit: "recovery", fraction: Double($0.score) / 100, note: $0.call) }
            ?? .init(value: "\(nights)", unit: "of \(Recovery.nightsNeeded + 1) nights", fraction: Double(nights) / Double(Recovery.nightsNeeded + 1), note: "Learning your normal")

        let toGo = weekly - sessions
        let train = Goal(value: "\(sessions)", unit: "of \(weekly) this week", fraction: Double(sessions) / Double(max(1, weekly)),
                         note: toGo <= 0 ? "Week done" : (recovery?.score ?? 100) < 60 ? "Resting today is fine" : "\(toGo) to go")
        return Coach(eat: eat, move: move, rest: rest, train: train)
    }
}

struct CoachGrid: View {
    let coach: Coach
    let sleep: Coach.Goal
    let onEat: () -> Void, onMove: () -> Void, onSleep: () -> Void, onTrain: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                tile("Eat", "fork.knife", [Glow.teal, Glow.hex(0xa8f0ff)], coach.eat, onEat)
                tile("Move", "flame.fill", [Glow.amber, Glow.coral], coach.move, onMove)
            }
            HStack(spacing: 12) {
                tile("Sleep", "moon.fill", [Glow.violet, Glow.blue], sleep, onSleep)
                tile("Train", "dumbbell.fill", [Glow.blue, Glow.teal], coach.train, onTrain)
            }
        }
    }
    private func tile(_ title: String, _ icon: String, _ colors: [Color], _ g: Coach.Goal, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title).font(.headline.weight(.medium)).foregroundStyle(Glow.text)
                    Spacer()
                    GoalRing(fraction: g.fraction, colors: g.over ? [Glow.coral, Glow.coral] : colors, icon: icon)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(g.value).font(Glow.number(36)).foregroundStyle(Glow.text).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                    Text(g.unit.isEmpty ? " " : g.unit).font(.footnote).foregroundStyle(g.over ? Glow.coral : Glow.soft)
                }
                Text(g.note).font(.footnote.weight(.medium)).foregroundStyle(colors[0]).lineLimit(1).minimumScaleFactor(0.8)
            }
            .glowCard()
            .background(alignment: .topTrailing) {
                Circle().fill(colors[0].opacity(0.22)).frame(width: 90).blur(radius: 34).offset(x: 10, y: -10)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(title): \(g.value) \(g.unit). \(g.note)")
    }
}

private struct GoalRing: View {
    let fraction: Double; let colors: [Color]; let icon: String
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Circle().stroke(colors[0].opacity(0.17), lineWidth: 6)
            Circle().trim(from: 0, to: min(1, max(0, shown)))
                .stroke(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom), style: .init(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90)).shadow(color: colors[0].opacity(0.6), radius: 5)
            Image(systemName: fraction >= 1 ? "checkmark" : icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(colors[0])
        }
        .frame(width: 48, height: 48)
        .onAppear { withAnimation(reduceMotion ? nil : .spring(response: 1.1, dampingFraction: 0.75).delay(0.25)) { shown = fraction } }
        .onChange(of: fraction) { _, f in withAnimation(reduceMotion ? nil : .spring(response: 0.8)) { shown = f } }
    }
}

/// Seven days, filled in as you train.
struct TrainingWeek: View {
    let sessions: [Date]
    @Binding var goal: Int
    private var days: [Date] {
        let cal = Calendar.current
        guard let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week").font(.headline.weight(.medium))
                    Text(sessions.count >= goal ? "Goal done. Strong week." : "\(goal - sessions.count) more to reach your goal").font(.subheadline).foregroundStyle(Glow.soft)
                }
                Spacer()
                Stepper(value: $goal, in: 1...7) { Text("\(sessions.count) of \(goal)").font(Glow.number(22, .regular)).frame(maxWidth: .infinity, alignment: .trailing) }.frame(maxWidth: 190)
            }
            HStack {
                ForEach(days, id: \.self) { d in
                    let done = sessions.contains { Calendar.current.isDate($0, inSameDayAs: d) }, today = Calendar.current.isDateInToday(d)
                    VStack(spacing: 7) {
                        ZStack {
                            Circle().fill(done ? AnyShapeStyle(Glow.brand) : AnyShapeStyle(Color.white.opacity(0.06)))
                            if today && !done { Circle().strokeBorder(Glow.teal, lineWidth: 1.5) }
                            if done { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Glow.hex(0x0b0f18)) }
                        }
                        .frame(width: 34, height: 34)
                        Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption).foregroundStyle(today ? Glow.text : Glow.soft)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .foregroundStyle(Glow.text).glowCard()
    }
}
