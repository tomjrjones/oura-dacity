import SwiftUI

/// The weekdays and times you usually train, from the last six weeks.
struct GymHabit: Equatable {
    /// Weekday (1 is Sunday) to minutes after midnight.
    var days: [Int: Int]

    static func find(_ sessions: [Date], now: Date, calendar: Calendar = .current) -> GymHabit? {
        let past = sessions.filter { $0 <= now && $0 > now.addingTimeInterval(-42 * 86400) }.sorted()
        guard past.count >= 4, let first = past.first, now.timeIntervalSince(first) >= 14 * 86400 else { return nil }
        let weeks = min(6, max(2, (now.timeIntervalSince(first) / (7 * 86400)).rounded(.up)))
        var out: [Int: Int] = [:]
        for (weekday, list) in Dictionary(grouping: past, by: { calendar.component(.weekday, from: $0) }) {
            guard Double(Set(list.map { calendar.startOfDay(for: $0) }).count) / weeks >= 0.5 else { continue }
            let m = list.map { calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }.sorted()
            out[weekday] = m[m.count / 2]
        }
        return out.isEmpty ? nil : .init(days: out)
    }
    func next(after now: Date, sessions: [Date], calendar: Calendar = .current) -> Date? {
        for d in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: d, to: calendar.startOfDay(for: now)), let m = days[calendar.component(.weekday, from: day)],
                  let t = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day), t > now.addingTimeInterval(-7200),
                  !sessions.contains(where: { calendar.isDate($0, inSameDayAs: day) }) else { continue }
            return t
        }
        return nil
    }
    /// Every session from either source, without walks.
    @MainActor static func sessions() -> [Date] {
        let own = WorkoutRecorder.shared.history.filter { $0.end != nil && $0.kind != .walk }
        let other = HealthReader.shared.workouts.filter { h in !h.name.localizedCaseInsensitiveContains("walk") && !own.contains { $0.start < h.end && ($0.end ?? $0.start) > h.start } }
        return (own.map(\.start) + other.map(\.start)).sorted()
    }
    @MainActor static func upcoming(now: Date = Date()) -> Date? { let s = sessions(); return find(s, now: now)?.next(after: now, sessions: s) }
}

struct NextGymCard: View {
    let recovery: Int?
    @ObservedObject private var health = HealthReader.shared
    @ObservedObject private var recorder = WorkoutRecorder.shared
    var body: some View {
        let now = Date(), s = GymHabit.sessions(), habit = GymHabit.find(s, now: now)
        VStack(alignment: .leading, spacing: 10) {
            Label("Your next session", systemImage: "calendar").font(.headline.weight(.medium)).labelStyle(TintedLabel(color: Glow.blue))
            if let habit, let t = habit.next(after: now, sessions: s) {
                Text("\(DayTitle.text(TagStore.ymd(t), now: now) == "Today" ? "Today" : t.formatted(.dateTime.weekday(.wide))), around \(t.formatted(date: .omitted, time: .shortened))").font(Glow.title(20))
                HStack(spacing: 6) {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                        Text(Calendar.current.veryShortWeekdaySymbols[d - 1]).font(.footnote.weight(.semibold)).foregroundStyle(habit.days[d] != nil ? Glow.hex(0x0b0f18) : Glow.soft)
                            .frame(maxWidth: .infinity, minHeight: 32).background(habit.days[d] != nil ? AnyShapeStyle(Glow.brand) : AnyShapeStyle(Color.white.opacity(0.07)), in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("\(Calendar.current.weekdaySymbols[d - 1])\(habit.days[d] != nil ? ", usual gym day" : "")")
                    }
                }
                Text((recovery ?? 100) < 60 && Calendar.current.isDateInToday(t) ? "Your recovery is low today, so moving it a day is fine." : "From the days and times you’ve trained over the last six weeks.").font(.footnote).foregroundStyle(Glow.soft)
            } else { Text("After two weeks of workouts, this predicts your gym days and times your reminders around them.").font(.subheadline).foregroundStyle(Glow.soft) }
        }
        .foregroundStyle(Glow.text).glowCard()
    }
}
