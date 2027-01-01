import ActivityKit
import Foundation
import SwiftUI

struct PulseSample: Codable, Equatable { let t: Double; let bpm: Int }

enum WorkoutKind: String, Codable, CaseIterable, Identifiable {
    case strength, run, walk, cycle, hiit, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .strength: return "Strength"
        case .run: return "Run"
        case .walk: return "Walk"
        case .cycle: return "Cycle"
        case .hiit: return "HIIT"
        case .other: return "Other"
        }
    }
    var icon: String {
        switch self {
        case .strength: return "dumbbell.fill"
        case .run: return "figure.run"
        case .walk: return "figure.walk"
        case .cycle: return "figure.outdoor.cycle"
        case .hiit: return "bolt.heart.fill"
        case .other: return "figure.mixed.cardio"
        }
    }
}

struct RecordedWorkout: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: WorkoutKind
    var start: Date
    var end: Date?
    var samples: [PulseSample] = []
    /// From the ring's own five-minute readings, for workouts spotted afterwards.
    var ringAverage: Int?
    var ringPeak: Int?
}

struct PulseProfile { let sex: String; let age: Double; let weightKg: Double }

/// Heart rate figures for a workout. Gaps in the signal stay gaps: time without a
/// reading is never filled in, and `covered` says how much of the workout was seen.
struct WorkoutStats {
    static let maxGap = 15.0
    static let zoneNames = ["Warm-up", "Easy", "Steady", "Hard", "Maximum"]
    var average: Int?
    var peak: Int?
    var covered: Double = 0
    var zoneSeconds = [Double](repeating: 0, count: 5)
    var kcal: Double?

    static func maxHR(age: Double) -> Double { 208 - 0.7 * age }

    /// Keytel et al. 2005, energy from heart rate. Built for steady cardio, so it reads
    /// high for lifting. Returned per minute and never below zero.
    static func kcalPerMinute(_ bpm: Double, _ p: PulseProfile) -> Double {
        let male = (-55.0969 + 0.6309 * bpm + 0.1988 * p.weightKg + 0.2017 * p.age) / 4.184
        let female = (-20.4022 + 0.4472 * bpm - 0.1263 * p.weightKg + 0.074 * p.age) / 4.184
        return max(0, p.sex == "F" ? female : p.sex == "M" ? male : (male + female) / 2)
    }

    init(_ samples: [PulseSample], profile: PulseProfile?) {
        guard !samples.isEmpty else { return }
        peak = samples.map(\.bpm).max()
        var weighted = 0.0, energy = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dt = b.t - a.t
            guard dt > 0, dt <= Self.maxGap else { continue }
            covered += dt
            weighted += Double(a.bpm) * dt
            if let p = profile {
                energy += Self.kcalPerMinute(Double(a.bpm), p) * dt / 60
                let share = Double(a.bpm) / Self.maxHR(age: p.age)
                if share >= 0.5 { zoneSeconds[min(4, Int((share - 0.5) * 10 + 1e-9))] += dt }
            }
        }
        average = covered > 0 ? Int((weighted / covered).rounded())
            : Int((Double(samples.map(\.bpm).reduce(0, +)) / Double(samples.count)).rounded())
        if profile != nil, covered > 0 { kcal = energy }
    }
}

@MainActor
final class WorkoutRecorder: ObservableObject {
    static let shared = WorkoutRecorder()
    @Published private(set) var active: RecordedWorkout?
    @Published private(set) var history: [RecordedWorkout]
    private static let activeFile = "workout-active", historyFile = "workouts"
    private var lastSaved = Date.distantPast

    private init() {
        history = LocalStore.load([RecordedWorkout].self, Self.historyFile) ?? []
        active = LocalStore.load(RecordedWorkout.self, Self.activeFile)
        #if DEBUG
        if DemoData.active {
            history = DemoData.workouts
            active = CommandLine.arguments.contains("-demoWorkout") ? DemoData.activeWorkout : nil
        }
        #endif
    }

    /// Picks a workout back up if the app was closed in the middle of it.
    func resumeIfNeeded(_ ring: RingSync) {
        guard let w = active, !DemoData.active, !ring.workoutRunning else { return }
        // Left running overnight: close it at the last reading rather than logging 14 hours.
        if Date().timeIntervalSince(w.start) > 6 * 3600 {
            finish(at: w.samples.last.map { Date(timeIntervalSince1970: $0.t) } ?? w.start)
            return
        }
        attach(ring)
    }

    func start(_ kind: WorkoutKind, ring: RingSync) {
        guard active == nil else { return }
        active = RecordedWorkout(kind: kind, start: Date())
        save()
        attach(ring)
    }

    private func attach(_ ring: RingSync) {
        ring.onPulse = { [weak self] bpm, at in self?.add(bpm, at) }
        ring.setWorkoutRunning(true)
        showOnLockScreen()
    }

    private var shownAt = Date.distantPast
    private func showOnLockScreen() {
        guard let w = active, ActivityAuthorizationInfo().areActivitiesEnabled, Activity<WorkoutActivity>.activities.isEmpty else { return }
        let attributes = WorkoutActivity(title: w.kind.title, icon: w.kind.icon, start: w.start)
        let content = ActivityContent(state: WorkoutActivity.ContentState(bpm: nil, average: nil), staleDate: nil)
        do { _ = try Activity<WorkoutActivity>.request(attributes: attributes, content: content) } catch { dlog("workout", "lock screen: \(error)") }
    }
    private func updateLockScreen(_ bpm: Int, _ at: Date) {
        guard at.timeIntervalSince(shownAt) >= 5, let samples = active?.samples else { return }
        shownAt = at
        let average = samples.isEmpty ? nil : samples.map(\.bpm).reduce(0, +) / samples.count
        // Marked stale after a minute without a beat, so an old number never looks live.
        let content = ActivityContent(state: WorkoutActivity.ContentState(bpm: bpm, average: average), staleDate: at.addingTimeInterval(60))
        Task { for a in Activity<WorkoutActivity>.activities { await a.update(content) } }
    }
    private func clearLockScreen() { Task { for a in Activity<WorkoutActivity>.activities { await a.end(nil, dismissalPolicy: .immediate) } } }

    private func add(_ bpm: Int, _ at: Date) {
        guard active != nil else { return }
        let t = at.timeIntervalSince1970
        if let last = active?.samples.last, t - last.t < 5 { return }
        active?.samples.append(PulseSample(t: t, bpm: bpm))
        updateLockScreen(bpm, at)
        if at.timeIntervalSince(lastSaved) > 20 { save() }
    }

    private func save() { lastSaved = Date(); LocalStore.save(active, Self.activeFile) }

    @discardableResult
    func stop(ring: RingSync) -> RecordedWorkout? {
        ring.onPulse = nil
        ring.setWorkoutRunning(false)
        return finish(at: Date())
    }

    @discardableResult
    private func finish(at end: Date) -> RecordedWorkout? {
        guard var w = active else { return nil }
        w.end = end
        active = nil
        history.insert(w, at: 0)
        LocalStore.save(history, Self.historyFile)
        LocalStore.remove(Self.activeFile)
        clearLockScreen()
        return w
    }

    func add(_ w: RecordedWorkout) {
        history.append(w)
        history.sort { $0.start > $1.start }
        LocalStore.save(history, Self.historyFile)
    }

    func delete(_ w: RecordedWorkout) {
        history.removeAll { $0.id == w.id }
        LocalStore.save(history, Self.historyFile)
    }
}
