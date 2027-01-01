import ActivityKit
import SwiftUI
import WidgetKit

struct DayEntry: TimelineEntry { let date: Date; let s: WidgetSnapshot }

struct DayProvider: TimelineProvider {
    private static let sample = WidgetSnapshot(day: Date(), recovery: 82, call: "Good to push today", kcalTarget: 2100, eaten: 1210, moved: 340, moveGoal: 500, sessions: 2, weekly: 4,
                                               sleepHours: 7.4, sleepScore: 84, bpm: 62, bpmAt: Date().addingTimeInterval(-540), weighed: .done, logged: .part, trained: .todo)
    private static let empty = WidgetSnapshot(day: .distantPast, moveGoal: 500, sessions: 0, weekly: 4)
    func placeholder(in context: Context) -> DayEntry { .init(date: Date(), s: Self.sample) }
    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        completion(.init(date: Date(), s: context.isPreview ? Self.sample : (WidgetSnapshot.load() ?? Self.empty).on(Date())))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        let now = Date(), s = WidgetSnapshot.load() ?? Self.empty
        // A second entry clears the day's numbers at midnight, even if the app never runs.
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        completion(.init(entries: [.init(date: now, s: s.on(now)), .init(date: midnight, s: s.on(midnight))], policy: .atEnd))
    }
}

struct DayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let s: WidgetSnapshot
    var body: some View {
        switch family {
        case .accessoryCircular: LockCircle(s: s)
        case .accessoryRectangular: LockLines(s: s)
        case .systemMedium: MediumWidget(s: s)
        case .systemLarge: LargeWidget(s: s)
        default: SmallWidget(s: s)
        }
    }
}
struct HeartWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let s: WidgetSnapshot
    var body: some View {
        switch family {
        case .accessoryCircular: LockHeartCircle(s: s)
        case .accessoryInline: Label(s.bpm.map { "\($0) bpm" } ?? "No heart rate yet", systemImage: "heart.fill")
        default: LockHeart(s: s)
        }
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "day", provider: DayProvider()) { e in DayWidgetView(s: e.s).containerBackground(for: .widget) { WidgetSky() } }
            .configurationDisplayName("Today").description("Recovery, eat, move, sleep and train, with today’s checks.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}
struct HeartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "heart", provider: DayProvider()) { e in HeartWidgetView(s: e.s).containerBackground(for: .widget) { Color.clear } }
            .configurationDisplayName("Heart rate").description("Your last reading, with your eat, move, sleep and train progress.")
            .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}
struct ChecksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "checks", provider: DayProvider()) { e in LockChecks(s: e.s).containerBackground(for: .widget) { Color.clear } }
            .configurationDisplayName("Today’s checks").description("Weighed in, meals logged, been to the gym.")
            .supportedFamilies([.accessoryRectangular])
    }
}
struct WorkoutLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivity.self) { c in
            WorkoutLockView(a: c.attributes, c: c.state, stale: c.isStale).activityBackgroundTint(Color(red: 0.03, green: 0.07, blue: 0.12)).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { WorkoutLockView(a: c.attributes, c: c.state, stale: c.isStale) }
            } compactLeading: { Image(systemName: c.attributes.icon) } compactTrailing: { Text(c.state.bpm.map { "\($0)" } ?? "–").monospacedDigit() } minimal: { Image(systemName: "heart.fill") }
        }
    }
}

@main
struct OuraWidgets: WidgetBundle {
    var body: some Widget { TodayWidget(); HeartWidget(); ChecksWidget(); WorkoutLive() }
}
