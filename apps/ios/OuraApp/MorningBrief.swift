import Foundation
import SwiftUI
import UserNotifications

enum WeightGoal: String, CaseIterable, Identifiable {
    case cut, maintain, gain, recomp
    var id: String { rawValue }
    var title: String { switch self { case .cut: "Lose fat"; case .maintain: "Maintain"; case .gain: "Build muscle"; case .recomp: "Lose fat and get stronger" } }
    var losing: Bool { self == .cut || self == .recomp }
    /// Share of bodyweight to lose a week. Slower when strength matters as much.
    var weeklyLoss: Double { self == .recomp ? 0.005 : 0.0075 }
}

/// What today looks like, from last night and the last few weeks. All estimates.
struct MorningBrief: Equatable {
    var headline: String
    var sleep: String?
    var training: String
    var kcal: Int?
    var kcalNote: String?
    var protein: Int?
    var warning: String?

    /// Resting burn, Mifflin–St Jeor. The food target never goes below it.
    static func restingBurn(_ p: Profile) -> Double? {
        guard let kg = p.weight_kg, let m = p.height_m, let age = p.age else { return nil }
        let base = 10 * kg + 625 * m - 5 * age
        return base + (p.sex == "M" ? 5 : p.sex == "F" ? -161 : -78)
    }

    static func make(_ s: Summary, today: String, cut: CutStats, goal: WeightGoal, hasProfile: Bool) -> MorningBrief {
        let night = s.night(forDay: today), recovery = Recovery.estimate(s, today: today)
        let have = min(Recovery.usable(s).count, Recovery.nightsNeeded)
        var b = MorningBrief(headline: recovery?.call ?? (night == nil ? "No sleep data yet" : "Still learning your normal"),
                             training: "Train by feel. Advice starts after \(Recovery.nightsNeeded + 1) nights, and you have \(have).")
        if let h = night?.in_bed_h {
            b.sleep = TodayView.hours(h) + " in bed" + (night?.sleep_score.map { ", sleep score \(Int($0.score))" } ?? "")
        }
        if let r = recovery {
            let why = r.reason.prefix(1).uppercased() + r.reason.dropFirst()
            b.training = (r.score >= 80 ? "Good day for a hard session. " : r.score >= 60 ? "Train as planned, without chasing records. " : "Keep it light, or rest. ") + why + "."
        }

        let strained = CutStats.recoveryWarning(s, losing: (cut.lossPerWeek ?? 0) > 0)
        let nights = Recovery.usable(s).map(\.night)
        let past = nights.dropFirst().prefix(14)
        let temps = past.compactMap(\.skin_temp), rates = past.compactMap(\.rhr)
        if night != nil, temps.count >= 5, rates.count >= 5, let t = nights.first?.skin_temp, let r = nights.first?.rhr,
           t - temps.reduce(0, +) / Double(temps.count) > 0.5, r - rates.reduce(0, +) / Double(rates.count) > 3 {
            b.warning = "Skin temperature and resting heart rate are both up. That can happen when you’re coming down with something, so take it easy."
        } else if strained {
            b.warning = "Your recovery has dipped while you’ve been losing weight, so today’s target is set to maintenance."
        }

        guard hasProfile, let profile = s.profile else { return b }
        let kg = cut.trendKg ?? profile.weight_kg
        b.protein = kg.map { Int(($0 * 2 / 5).rounded() * 5) }
        // Real intake against real weight change beats any formula; the ring's own
        // figure fills in until there is enough of it.
        let burns = s.activity_daily.filter { $0.key < today }.sorted { $0.key > $1.key }.prefix(7).compactMap(\.value.total_kcal)
        let ringBurn = burns.count >= 3 ? burns.reduce(0, +) / Double(burns.count) : nil
        if let hold = cut.maintenance ?? ringBurn, let kg {
            let losing = goal.losing && !strained
            // Three quarters of a percent a week and never more than a fifth of what is burned,
            // or half a percent and fifteen percent when getting stronger as well.
            let deficit = losing ? min(kg * goal.weeklyLoss * CutStats.kcalPerKg / 7, hold * (goal == .recomp ? 0.15 : 0.2)) : 0
            // A small surplus is enough to build on. More mostly adds fat.
            let extra = goal == .gain ? min(kg * 0.0025 * CutStats.kcalPerKg / 7, hold * 0.1) : 0
            let target = max(hold - deficit + extra, min(hold, restingBurn(profile) ?? 0))
            b.kcal = Int((target / 10).rounded() * 10)
            b.kcalNote = cut.maintenance != nil ? "from your real maintenance" : "from your ring’s burn so far"
        }
        return b
    }
}

/// A daily nudge to open the app. It can't carry the numbers, because the night is only
/// known once the ring has synced.
enum MorningReminder {
    private static let id = "morning-brief"
    static func set(on: Bool, minutes: Int) async -> Bool {
        let centre = UNUserNotificationCenter.current()
        centre.removePendingNotificationRequests(withIdentifiers: [id])
        guard on else { return true }
        guard (try? await centre.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Your morning brief"
        content.body = "Open Oura-dacity to sync last night and see today’s plan."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: minutes / 60, minute: minutes % 60), repeats: true)
        do { try await centre.add(.init(identifier: id, content: content, trigger: trigger)); return true } catch { return false }
    }
}

struct ReminderRow: View {
    @AppStorage("brief.reminder") private var on = false
    @AppStorage("brief.minutes") private var minutes = 450
    @State private var refused = false
    private var time: Binding<Date> {
        Binding(get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minutes) * 60) },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes = (c.hour ?? 7) * 60 + (c.minute ?? 30); apply() })
    }
    private func apply() {
        Task { if await !MorningReminder.set(on: on, minutes: minutes) { on = false; refused = true } }
    }
    var body: some View {
        Toggle("Remind me each morning", isOn: Binding(get: { on }, set: { on = $0; refused = false; apply() }))
        if on { DatePicker("Time", selection: time, displayedComponents: .hourAndMinute) }
        if refused { Text("Allow notifications for Oura-dacity in the Settings app first.").font(.footnote).foregroundStyle(Glow.amber) }
    }
}

struct MorningBriefCard: View {
    let brief: MorningBrief
    let onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Morning brief", systemImage: "sun.horizon.fill").font(.subheadline.weight(.medium)).labelStyle(TintedLabel(color: Glow.amber)).foregroundStyle(Glow.soft)
                    Text(brief.headline).font(.title3.weight(.semibold)).foregroundStyle(Glow.text)
                }
                Spacer()
                Button(action: onClose) { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Glow.soft).frame(width: 44, height: 44).background(Color.white.opacity(0.07), in: Circle()) }
                    .buttonStyle(PressStyle()).accessibilityLabel("Done with today’s brief")
            }
            if let w = brief.warning { line("exclamationmark.triangle.fill", Glow.coral, w) }
            if let sleep = brief.sleep { line("moon.fill", Glow.violet, sleep) }
            line("dumbbell.fill", Glow.blue, brief.training)
            if brief.kcal != nil || brief.protein != nil {
                HStack(alignment: .top) {
                    if let k = brief.kcal { target("Eat about", Double(k), "kcal", brief.kcalNote) }
                    if let p = brief.protein { target("Protein", Double(p), "g", "2 g per kg") }
                }
            } else {
                line("fork.knife", Glow.teal, "Food targets appear once the app knows your details and has a few days of data.")
            }
        }
        .glowCard()
    }
    private func line(_ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(color).frame(width: 20)
            Text(text).font(.subheadline).foregroundStyle(Glow.text).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func target(_ t: String, _ v: Double, _ unit: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.footnote).foregroundStyle(Glow.soft)
            HStack(alignment: .firstTextBaseline, spacing: 4) { CountUp(v, size: 32); Text(unit).font(.footnote).foregroundStyle(Glow.soft) }.foregroundStyle(Glow.text)
            if let note { Text(note).font(.caption).foregroundStyle(Glow.soft) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DetectedCard: View {
    let d: DetectedWorkout
    let onSave: (WorkoutKind) -> Void
    let onDismiss: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "figure.run").font(.system(size: 20)).foregroundStyle(Glow.coral).frame(width: 50, height: 50).background(Glow.coral.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Did you train?").font(.headline.weight(.medium)).foregroundStyle(Glow.text)
                    Text("\(Calendar.current.isDateInToday(d.start) ? "Today" : d.start.formatted(.dateTime.weekday(.wide))), \(d.start.formatted(date: .omitted, time: .shortened)) to \(d.end.formatted(date: .omitted, time: .shortened)). Around \(d.average) bpm.")
                        .font(.subheadline).foregroundStyle(Glow.soft)
                }
            }
            HStack(spacing: 10) {
                Menu {
                    ForEach(WorkoutKind.allCases) { k in Button { onSave(k) } label: { Label(k.title, systemImage: k.icon) } }
                } label: {
                    Text("Save as…").font(.subheadline.weight(.semibold)).foregroundStyle(Glow.hex(0x0b0f18)).frame(maxWidth: .infinity, minHeight: 46).background(Glow.brand, in: Capsule())
                }
                Button(action: onDismiss) { Text("Not a workout").font(.subheadline.weight(.semibold)).foregroundStyle(Glow.text).frame(maxWidth: .infinity, minHeight: 46).background(Color.white.opacity(0.08), in: Capsule()) }
                    .buttonStyle(PressStyle())
            }
        }
        .glowCard()
    }
}
