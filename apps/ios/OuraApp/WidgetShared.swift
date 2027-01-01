import ActivityKit
import SwiftUI
import WidgetKit

/// What the app hands to its widgets. Kept in a container only this app and its widget can open.
struct WidgetSnapshot: Codable, Equatable {
    var day: Date
    var recovery: Int?
    var call: String?
    var kcalTarget: Int?
    var eaten: Int?
    var moved: Int?
    var moveGoal: Int
    var sessions: Int
    var weekly: Int
    var sleepHours: Double? = nil
    var sleepScore: Int? = nil
    var bpm: Int? = nil
    var bpmAt: Date? = nil
    var weighed: Check? = nil
    var logged: Check? = nil
    var trained: Check? = nil
    var nextGym: Date? = nil

    enum Check: Int, Codable { case todo, part, done, notDue }

    static let group = "group.com.example.ouradacity", key = "snapshot"
    static func load() -> WidgetSnapshot? {
        UserDefaults(suiteName: group)?.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    func save() {
        guard self != Self.load(), let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.group)?.set(data, forKey: Self.key)
        WidgetCenter.shared.reloadAllTimelines()
    }
    /// Yesterday's numbers must never pass for today's. Goals and the week carry over.
    func on(_ date: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        guard !calendar.isDate(day, inSameDayAs: date) else { return self }
        var s = self
        s.day = date; s.recovery = nil; s.call = nil; s.moved = nil; s.eaten = eaten == nil ? nil : 0
        s.sleepHours = nil; s.sleepScore = nil; s.weighed = weighed == nil ? nil : .todo; s.logged = logged == nil ? nil : .todo; s.trained = trained == nil ? nil : .todo
        if let g = nextGym, g < calendar.startOfDay(for: date) { s.nextGym = nil }
        if !calendar.isDate(day, equalTo: date, toGranularity: .weekOfYear) { s.sessions = 0 }
        return s
    }
    /// The amount and its label: "890", "kcal left".
    var food: (String, String) {
        guard let eaten else { return ("–", "no food data") }
        guard let kcalTarget else { return (eaten.formatted(), "kcal eaten") }
        return (abs(kcalTarget - eaten).formatted(), eaten <= kcalTarget ? "kcal left" : "kcal over")
    }
    var moveShare: Double { Double(moved ?? 0) / Double(max(1, moveGoal)) }
    var sleepShare: Double { (sleepHours ?? 0) / 8 }
    var trainShare: Double { Double(sessions) / Double(max(1, weekly)) }
    var sleepText: String { sleepHours.map { let m = Int(($0 * 60).rounded()); return "\(m / 60)h \(m % 60)m" } ?? "–" }
    var foodShare: Double { kcalTarget.map { Double(eaten ?? 0) / Double(max(1, $0)) } ?? 0 }
}

private func rgb(_ v: UInt32) -> Color { Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255) }
private let teal = rgb(0x58e0ff), blue = rgb(0x4a9dff), amber = rgb(0xffc247), coral = rgb(0xff6f5c), violet = rgb(0xa99bff), soft = rgb(0xb4bdd0)

struct WidgetSky: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [rgb(0x0e2a40), rgb(0x08131f), rgb(0x04080e)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [teal.opacity(0.35), .clear], center: .init(x: 0.15, y: 0), startRadius: 0, endRadius: 190)
        }
    }
}

/// The app's reactor, drawn small: a ring of blocks that light up with progress.
struct CoreDial: View {
    let share: Double; let color: Color; var blocks = 20; var width: CGFloat = 6
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - width / 2, step = 360 / Double(blocks)
            let lit = Int((min(1, max(0, share)) * Double(blocks)).rounded())
            for i in 0..<blocks {
                var p = Path(); p.addArc(center: c, radius: r, startAngle: .degrees(Double(i) * step - 90 + step * 0.13), endAngle: .degrees(Double(i + 1) * step - 90 - step * 0.13), clockwise: false)
                ctx.stroke(p, with: .color(i < lit ? color : color.opacity(0.2)), lineWidth: width)
            }
        }
    }
}

private struct Corners: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                p.move(to: .init(x: g.size.width - 26, y: 0)); p.addLine(to: .init(x: g.size.width - 10, y: 0)); p.addLine(to: .init(x: g.size.width, y: 10)); p.addLine(to: .init(x: g.size.width, y: 26))
                p.move(to: .init(x: 0, y: g.size.height - 26)); p.addLine(to: .init(x: 0, y: g.size.height - 10)); p.addLine(to: .init(x: 10, y: g.size.height)); p.addLine(to: .init(x: 26, y: g.size.height))
            }
            .stroke(teal.opacity(0.8), lineWidth: 1.5)
        }
        .padding(-7).accessibilityHidden(true)
    }
}

/// The time it was read, which stays true however long the widget goes without an update.
private struct Ago: View {
    let at: Date?
    var body: some View { if let at { Text("at ") + (Calendar.current.isDateInToday(at) ? Text(at, style: .time) : Text(at, format: .dateTime.weekday(.abbreviated).hour().minute())) } else { Text("no reading yet") } }
}

private struct CheckMark: View {
    let title: String; let state: WidgetSnapshot.Check?; var size: CGFloat = 12
    private var icon: String { switch state { case .done: "checkmark.circle.fill"; case .part: "circle.lefthalf.filled"; case .notDue: "minus.circle"; default: "circle" } }
    private var color: Color { switch state { case .done: teal; case .part: amber; default: soft } }
    var body: some View {
        HStack(spacing: 4) { Image(systemName: icon).foregroundStyle(color); Text(title).lineLimit(1).minimumScaleFactor(0.75) }.font(.system(size: size, weight: .medium))
            .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(state == .done ? "done" : state == .part ? "partly done" : state == .notDue ? "not due today" : "not done yet")")
    }
}
private struct Checks: View {
    let s: WidgetSnapshot
    var body: some View { HStack { CheckMark(title: "Weight", state: s.weighed); Spacer(minLength: 2); CheckMark(title: "Meals", state: s.logged); Spacer(minLength: 2); CheckMark(title: "Gym", state: s.trained) } }
}
private struct Four: View {
    let s: WidgetSnapshot; var size: CGFloat = 48
    var body: some View {
        HStack(spacing: 6) {
            tile("Eat", "fork.knife", s.food.0, s.food.1, s.foodShare, s.foodShare > 1 ? coral : teal)
            tile("Move", "flame.fill", s.moved.map { "\($0)" } ?? "–", "of \(s.moveGoal)", s.moveShare, amber)
            tile("Sleep", "moon.fill", s.sleepText, s.sleepScore.map { "score \($0)" } ?? "asleep", s.sleepShare, violet)
            tile("Train", "dumbbell.fill", "\(s.sessions)", "of \(s.weekly)", s.trainShare, blue)
        }
    }
    private func tile(_ name: String, _ icon: String, _ value: String, _ label: String, _ share: Double, _ c: Color) -> some View {
        VStack(spacing: 3) {
            ZStack { CoreDial(share: share, color: c, blocks: 16, width: 5); Image(systemName: icon).font(.system(size: size * 0.3, weight: .medium)).foregroundStyle(c) }.frame(width: size, height: size)
            Text(value).font(.system(size: 14, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: 10)).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(value) \(label)")
    }
}
private struct Pulse: View {
    let s: WidgetSnapshot
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "heart.fill").foregroundStyle(coral)
            Text(s.bpm.map { "\($0)" } ?? "–").font(.system(size: 17, weight: .semibold)).monospacedDigit()
            Ago(at: s.bpmAt).font(.system(size: 10)).foregroundStyle(soft).lineLimit(1)
        }
        .font(.system(size: 13))
    }
}

struct SmallWidget: View {
    let s: WidgetSnapshot
    private var color: Color { (s.recovery ?? 100) < 60 ? amber : teal }
    private func icon(_ name: String, _ label: String, _ c: WidgetSnapshot.Check?) -> some View {
        let tint = c == .done ? teal : c == .part ? amber : soft.opacity(0.55)
        return Image(systemName: name).font(.system(size: 13, weight: .medium)).foregroundStyle(tint).frame(width: 27, height: 27).background(tint.opacity(0.16), in: Circle())
            .overlay(alignment: .topTrailing) { if c == .done { Image(systemName: "checkmark.circle.fill").font(.system(size: 10)).foregroundStyle(.white, teal).offset(x: 3, y: -2) } }
            .accessibilityLabel("\(label), \(c == .done ? "done" : c == .part ? "partly done" : c == .notDue ? "not due today" : "not done yet")")
    }
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                CoreDial(share: Double(s.recovery ?? 0) / 100, color: color, blocks: 24, width: 8)
                VStack(spacing: -1) { Text(s.recovery.map { "\($0)" } ?? "–").font(.system(size: 31, weight: .light)).monospacedDigit(); Text("Recovery").font(.system(size: 9.5)).foregroundStyle(soft) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) { icon("scalemass.fill", "Weight", s.weighed); icon("fork.knife", "Meals", s.logged); icon("dumbbell.fill", "Gym", s.trained) }
        }
        .overlay(Corners()).foregroundStyle(.white).privacySensitive()
    }
}

struct MediumWidget: View {
    let s: WidgetSnapshot
    var body: some View {
        VStack(spacing: 9) {
            HStack { Pulse(s: s); Spacer(); Text(s.recovery.map { "Recovery \($0)" } ?? "Oura-dacity").font(.system(size: 12, weight: .semibold).width(.expanded)).foregroundStyle((s.recovery ?? 100) < 60 ? amber : teal).lineLimit(1) }
            Four(s: s, size: 44)
            Checks(s: s)
        }
        .overlay(Corners()).foregroundStyle(.white).privacySensitive()
    }
}

struct LargeWidget: View {
    let s: WidgetSnapshot
    private var color: Color { (s.recovery ?? 100) < 60 ? amber : teal }
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    CoreDial(share: Double(s.recovery ?? 0) / 100, color: color, blocks: 30, width: 10)
                    VStack(spacing: 0) { Text(s.recovery.map { "\($0)" } ?? "–").font(.system(size: 40, weight: .light)).monospacedDigit(); Text("Recovery").font(.system(size: 11)).foregroundStyle(soft) }
                }
                .frame(width: 124, height: 124)
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.call ?? "Open to sync").font(.system(size: 17, weight: .semibold).width(.expanded)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Pulse(s: s)
                }
                Spacer(minLength: 0)
            }
            Four(s: s, size: 58)
            Divider().overlay(teal.opacity(0.3))
            Checks(s: s)
            if let g = s.nextGym { HStack(spacing: 6) { Image(systemName: "calendar").foregroundStyle(blue); Text("Next gym: ") + Text(g, format: .dateTime.weekday(.wide).hour().minute()); Spacer() }.font(.system(size: 12, weight: .medium)) }
        }
        .overlay(Corners()).foregroundStyle(.white).privacySensitive()
    }
}

struct LockCircle: View {
    let s: WidgetSnapshot
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            CoreDial(share: Double(s.recovery ?? 0) / 100, color: .white, blocks: 16, width: 6).padding(2)
            VStack(spacing: -2) { Text(s.recovery.map { "\($0)" } ?? "–").font(.system(size: 21, weight: .semibold)).monospacedDigit(); Image(systemName: "bolt.fill").font(.system(size: 9)) }
        }
        .privacySensitive().accessibilityElement(children: .ignore).accessibilityLabel("Recovery \(s.recovery.map { "\($0)" } ?? "not available")")
    }
}
struct LockHeartCircle: View {
    let s: WidgetSnapshot
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            CoreDial(share: Double(s.bpm ?? 0) / 190, color: .white, blocks: 16, width: 6).padding(2)
            VStack(spacing: -2) { Image(systemName: "heart.fill").font(.system(size: 10)); Text(s.bpm.map { "\($0)" } ?? "–").font(.system(size: 21, weight: .semibold)).monospacedDigit() }
        }
        .privacySensitive().accessibilityElement(children: .ignore).accessibilityLabel("Last heart rate \(s.bpm.map { "\($0)" } ?? "not available")")
    }
}
/// Heart rate on top, the four scores underneath.
struct LockHeart: View {
    let s: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) { Image(systemName: "heart.fill"); Text(s.bpm.map { "\($0) bpm" } ?? "– bpm").monospacedDigit(); Ago(at: s.bpmAt).font(.caption2).opacity(0.75).lineLimit(1) }.font(.system(size: 16, weight: .semibold))
            HStack(spacing: 0) { dial("fork.knife", s.foodShare, "Eat"); Spacer(minLength: 2); dial("flame.fill", s.moveShare, "Move"); Spacer(minLength: 2); dial("moon.fill", s.sleepShare, "Sleep"); Spacer(minLength: 2); dial("dumbbell.fill", s.trainShare, "Train") }
        }
        .frame(maxWidth: .infinity, alignment: .leading).privacySensitive()
    }
    private func dial(_ icon: String, _ share: Double, _ name: String) -> some View {
        ZStack { CoreDial(share: share, color: .white, blocks: 12, width: 4); Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }.frame(width: 36, height: 36)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(name) \(Int((min(1, max(0, share)) * 100).rounded())) percent")
    }
}
struct LockChecks: View {
    let s: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 2) { row("Weighed in", s.weighed); row("Meals logged", s.logged); row("Been to the gym", s.trained) }.font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading).privacySensitive()
    }
    private func row(_ t: String, _ c: WidgetSnapshot.Check?) -> some View {
        Label(c == .notDue ? (t == "Weighed in" ? "No weigh-in today" : "No gym needed") : t, systemImage: c == .done ? "checkmark.circle.fill" : c == .part ? "circle.lefthalf.filled" : c == .notDue ? "minus.circle" : "circle").opacity(c == .notDue ? 0.6 : 1).lineLimit(1)
    }
}
struct LockLines: View {
    let s: WidgetSnapshot
    var body: some View {
        HStack(spacing: 10) {
            ZStack { CoreDial(share: Double(s.recovery ?? 0) / 100, color: .white, blocks: 16, width: 5); Text(s.recovery.map { "\($0)" } ?? "–").font(.system(size: 19, weight: .semibold)).monospacedDigit() }.frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recovery").font(.system(size: 14, weight: .semibold))
                Label("\(s.food.0) \(s.food.1)", systemImage: "fork.knife")
                Label("\(s.moved.map { "\($0)" } ?? "–") of \(s.moveGoal)", systemImage: "flame.fill")
            }
            .font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .privacySensitive()
    }
}

/// The running workout on the lock screen.
struct WorkoutActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable { var bpm: Int?; var average: Int? }
    var title: String; var icon: String; var start: Date
}
struct WorkoutLockView: View {
    let a: WorkoutActivity; let c: WorkoutActivity.ContentState; let stale: Bool
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: a.icon).font(.system(size: 20, weight: .medium)).foregroundStyle(amber).frame(width: 46, height: 46).background(amber.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) { Text(a.title).font(.system(size: 15, weight: .semibold).width(.expanded)); Text(a.start, style: .timer).font(.system(size: 26, weight: .light)).monospacedDigit() }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) { Image(systemName: "heart.fill").foregroundStyle(coral); Text(stale ? "–" : c.bpm.map { "\($0)" } ?? "–").font(.system(size: 34, weight: .light)).monospacedDigit() }
                Text(stale ? "No signal" : c.average.map { "average \($0)" } ?? "bpm").font(.system(size: 12)).foregroundStyle(soft)
            }
        }
        .foregroundStyle(.white).padding(16)
    }
}
