import Foundation
import SwiftUI

/// What the app can honestly say about the ring right now.
enum RingLink: Equatable {
    case unpaired, idle, connected, searching, syncing, waitingForPulse, live, failed(String)
}

struct Beat: Identifiable, Equatable {
    let id: Int
    let at: Date
    let bpm: Int
    /// Seconds since the beat before, as the ring timed it.
    var gap: Double? = nil
}

/// Forwards live heart rate from Rust to the main actor.
final class LiveBridge: LiveListener, @unchecked Sendable {
    private let ready: @MainActor (RingStatus) -> Void
    private let beat: @MainActor (UInt16, UInt16) -> Void
    init(ready: @escaping @MainActor (RingStatus) -> Void, beat: @escaping @MainActor (UInt16, UInt16) -> Void) {
        self.ready = ready
        self.beat = beat
    }
    func onReady(status: RingStatus) { Task { @MainActor in self.ready(status) } }
    func onBeat(bpm: UInt16, ibiMs: UInt16) { Task { @MainActor in self.beat(bpm, ibiMs) } }
}

/// The measurements the app keeps switched on, by the ring's own feature number.
enum RingSensor: UInt8, CaseIterable, Identifiable {
    case heartRate = 0x02, bloodOxygen = 0x04, steps = 0x0b
    var id: UInt8 { rawValue }
    var title: String {
        switch self {
        case .heartRate: return "Heart rate"
        case .bloodOxygen: return "Blood oxygen"
        case .steps: return "Steps"
        }
    }
    var icon: String {
        switch self {
        case .heartRate: return "heart.fill"
        case .bloodOxygen: return "lungs.fill"
        case .steps: return "figure.walk"
        }
    }
}

/// The most recent steady live reading, so the screen is never blank between sessions.
struct LastPulse: Codable, Equatable {
    let bpm: Int
    let at: Date
    private static let key = "ring.last-pulse"
    static func load() -> LastPulse? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(LastPulse.self, from: $0) }
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Ring battery readings over time, for an honest "days left" from this ring's own drain.
enum BatteryLog {
    struct Entry: Codable, Equatable { let at: Date; let pct: Int }
    private static let key = "ring.battery-log"
    static func load() -> [Entry] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }
    static func record(_ pct: Int, at: Date = Date()) {
        var log = load()
        if let last = log.last, last.pct == pct, at.timeIntervalSince(last.at) < 3600 { return }
        log.append(Entry(at: at, pct: pct))
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(log.suffix(200))), forKey: key)
    }
    /// Days left at the drain since the last charge; nil until there is enough to go on.
    static func daysLeft(_ log: [Entry]) -> Double? {
        guard let last = log.last else { return nil }
        var start = log.count - 1
        while start > 0, log[start - 1].pct >= log[start].pct { start -= 1 }
        // The ring sits at its peak on the charger, so count from when it began to fall.
        while start + 1 < log.count, log[start + 1].pct == log[start].pct { start += 1 }
        let hours = last.at.timeIntervalSince(log[start].at) / 3600
        let drop = Double(log[start].pct - last.pct)
        guard hours >= 8, drop >= 4 else { return nil }
        return Double(last.pct) / (drop / hours) / 24
    }
}

/// Last sensor state the ring reported, kept so it can be shown between connections.
enum SensorStore {
    private static let key = "ring.sensor-modes"
    static func load() -> [UInt8: Bool] {
        let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Bool] ?? [:]
        return raw.reduce(into: [:]) { out, pair in if let id = UInt8(pair.key) { out[id] = pair.value } }
    }
    static func save(_ value: [UInt8: Bool]) {
        UserDefaults.standard.set(value.reduce(into: [String: Bool]()) { $0["\($1.key)"] = $1.value }, forKey: key)
    }
}

/// Turns single beats into a steady number. One missed or doubled beat halves or
/// doubles the instantaneous rate, so the median of recent beats is shown instead.
enum LiveRate {
    static let staleAfter: TimeInterval = 12
    static func smoothed(_ beats: [Beat], now: Date) -> Int? {
        let recent = beats.suffix(9).filter { now.timeIntervalSince($0.at) < staleAfter && (30...220).contains($0.bpm) }
        guard recent.count >= 3 else { return nil }
        let sorted = recent.map(\.bpm).sorted()
        return sorted[sorted.count / 2]
    }

    static func zone(_ bpm: Int, age: Double) -> (name: String, color: Color) {
        let share = Double(bpm) / (208 - 0.7 * age)   // Tanaka maximum heart rate
        switch share {
        case ..<0.5: return ("Resting", Glow.teal)
        case ..<0.6: return ("Warm-up", Glow.blue)
        case ..<0.7: return ("Easy", Glow.violet)
        case ..<0.8: return ("Steady", Glow.amber)
        case ..<0.9: return ("Hard", Glow.coral)
        default: return ("Maximum", Glow.coral)
        }
    }
}
