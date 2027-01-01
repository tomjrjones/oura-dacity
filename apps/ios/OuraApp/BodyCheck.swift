import SwiftUI

/// Looks for several overnight readings shifting together, which can happen before you feel ill.
/// It can't diagnose anything: alcohol, heat, a hard session or a bad night look much the same.
struct BodyCheck: Equatable {
    static let needed = 5
    var signals: [String] = []
    var alert = false
    /// Nil until there are enough nights to know what's normal, or when last night is missing.
    static func make(_ s: Summary, today: String) -> BodyCheck? {
        let nights = Recovery.usable(s)
        guard let last = nights.first, last.day == today else { return nil }
        let past = nights.dropFirst().prefix(14).map(\.night), n = last.night
        func normal(_ k: KeyPath<NightRow, Double?>) -> Double? {
            let v = past.compactMap { $0[keyPath: k] }
            return v.count >= needed ? v.reduce(0, +) / Double(v.count) : nil
        }
        guard let rhr = normal(\.rhr) else { return nil }
        var c = BodyCheck()
        func f(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }
        var hot = false, fast = false
        if let b = normal(\.skin_temp), let v = n.skin_temp, v - b > 0.5 { hot = true; c.signals.append("Skin temperature up \(f(v - b)) °C") }
        if let v = n.rhr, v - rhr > 3 { fast = true; c.signals.append("Resting heart rate up \(f(v - rhr)) bpm") }
        if let b = normal(\.hrv_ms), b > 0, let v = n.hrv_ms, v < b * 0.85 { c.signals.append("HRV down \(f((1 - v / b) * 100))%") }
        if let b = normal(\.breath_rate), let v = n.breath_rate, v - b > 1 { c.signals.append("Breathing faster by \(f(v - b)) a minute") }
        if let b = normal(\.spo2_mean), let v = n.spo2_mean, b - v > 2 { c.signals.append("Blood oxygen down \(f(b - v))%") }
        c.alert = (hot && fast) || c.signals.count >= 3
        return c
    }
}

struct BodyAlertCard: View {
    let check: BodyCheck
    let today: String
    let onDone: () -> Void
    @ObservedObject private var tags = TagStore.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Your body may be fighting something", systemImage: "thermometer.medium").font(.headline).labelStyle(TintedLabel(color: Glow.amber))
            ForEach(check.signals, id: \.self) { Label($0, systemImage: "circle.fill").font(.subheadline).labelStyle(BulletLabel()) }
            Text(tags.tags(TagStore.shift(today, by: -1)).contains(.alcohol) ? "You logged alcohol yesterday, which can do this too. Take it easy and see how tomorrow looks."
                 : "This can show up before you feel ill. Alcohol, heat or a very hard session can look the same, so go by how you feel.").font(.subheadline).foregroundStyle(Glow.soft)
            HStack(spacing: 10) {
                choice("I feel ill") { if !tags.tags(today).contains(.ill) { tags.toggle(.ill, on: today) }; onDone() }
                choice("I feel fine", onDone)
            }
        }
        .foregroundStyle(Glow.text).glowCard()
    }
    private func choice(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46).background(Color.white.opacity(0.08), in: Capsule()) }.buttonStyle(PressStyle())
    }
}
private struct BulletLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 10) { configuration.icon.font(.system(size: 6)).foregroundStyle(Glow.amber); configuration.title } }
}

/// The quiet version on Vitals, so "nothing unusual" is visible too.
struct BodyCheckRow: View {
    let check: BodyCheck?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Body check", systemImage: "thermometer.medium").font(.headline.weight(.medium)).labelStyle(TintedLabel(color: check?.alert == true ? Glow.amber : Glow.teal))
            Text(check.map { $0.alert ? "Several readings shifted together" : $0.signals.isEmpty ? "Nothing unusual last night" : $0.signals.joined(separator: ", ") } ?? "Needs last night and five nights before it").font(.subheadline)
            Text("Compares last night’s temperature, heart rate, HRV, breathing and oxygen with your normal. It’s a nudge to listen to your body, not a diagnosis.").font(.footnote).foregroundStyle(Glow.soft)
        }
        .foregroundStyle(Glow.text).glowCard()
    }
}
