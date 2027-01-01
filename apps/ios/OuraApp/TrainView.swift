import Charts
import SwiftUI

extension PulseProfile {
    init?(_ p: Profile?) {
        guard ProfileStore.exists, let p, let age = p.age, let kg = p.weight_kg else { return nil }
        self.init(sex: p.sex ?? "O", age: age, weightKg: kg)
    }
}
let zoneColors = [Glow.blue, Glow.teal, Glow.amber, Glow.hex(0xff9f5f), Glow.coral]

struct TrainView: View {
    let s: Summary
    let today: String
    @ObservedObject var ring: RingSync
    @ObservedObject var health: HealthReader
    @ObservedObject var recorder: WorkoutRecorder
    @ObservedObject private var detector = WorkoutDetector.shared
    @AppStorage("goal.sessions") private var weekly = 4
    @ObservedObject private var lifts = LiftStore.shared
    @State private var kind: WorkoutKind = .strength
    @State private var showing: RecordedWorkout?
    @State private var confirmEnd = false
    @State private var countdown: Int?

    private var profile: PulseProfile? { PulseProfile(s.profile) }

    var body: some View {
        ZStack {
            if let w = recorder.active { ActiveWorkout(w: w, ring: ring, profile: profile) { confirmEnd = true }.transition(.opacity) }
            else { home.transition(.opacity) }
            if let n = countdown {
                ZStack {
                    Glow.hex(0x0a0d15).opacity(0.86).ignoresSafeArea()
                    Text("\(n)").font(Glow.number(170, .thin)).foregroundStyle(Glow.text).id(n)
                        .transition(.scale(scale: 1.6).combined(with: .opacity))
                }
                .sensoryFeedback(.impact(weight: .heavy), trigger: n)
            }
        }
        .animation(.spring(response: 0.45), value: recorder.active?.id)
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End and save") { showing = recorder.stop(ring: ring) }
            Button("Keep going", role: .cancel) {}
        }
        .sheet(item: $showing) { w in
            WorkoutDetail(w: w, profile: profile, match: match(w)) { recorder.delete(w); showing = nil }
        }
        .onAppear { if DemoData.active, CommandLine.arguments.contains("-demoDetail") { showing = recorder.history.first } }
    }

    /// The same session logged in another app, if most of it overlaps.
    private func match(_ w: RecordedWorkout) -> HealthWorkout? {
        guard let end = w.end else { return nil }
        return health.workouts.first { h in
            let shared = min(end, h.end).timeIntervalSince(max(w.start, h.start))
            return shared > 0.5 * min(end.timeIntervalSince(w.start), h.end.timeIntervalSince(h.start))
        }
    }

    private func begin() {
        Task {
            for n in [3, 2, 1] {
                withAnimation(.spring(response: 0.35)) { countdown = n }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            withAnimation { countdown = nil }
            recorder.start(kind, ring: ring)
        }
    }

    private var home: some View {
        let recorded = recorder.history
        let matched = Set(recorded.compactMap { match($0)?.id })
        let others = health.workouts.filter { !matched.contains($0.id) }.prefix(20)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle("Train")
                TrainingWeek(sessions: Coach.sessions(recorded, health.workouts, now: Date()), goal: $weekly).rise(0)
                NextGymCard(recovery: Recovery.estimate(s, today: today)?.score).rise(0)
                StrengthCard(store: lifts, weights: health.weightHistory, recovery: Recovery.estimate(s, today: today)?.score).rise(1)
                MuscleGuardCard(s: s).rise(1)
                VStack(spacing: 18) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(WorkoutKind.allCases) { k in
                            Button { withAnimation(.spring(response: 0.3)) { kind = k } } label: {
                                VStack(spacing: 9) {
                                    Image(systemName: k.icon).font(.system(size: 22)).frame(height: 26).symbolEffect(.bounce, value: kind == k)
                                    Text(k.title).font(.footnote.weight(.medium))
                                }
                                .foregroundStyle(kind == k ? Glow.hex(0x0b0f18) : Glow.text)
                                .frame(maxWidth: .infinity, minHeight: 82)
                                .background(kind == k ? AnyShapeStyle(Glow.brand) : AnyShapeStyle(Color.white.opacity(0.06)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(kind == k ? .isSelected : [])
                        }
                    }
                    .sensoryFeedback(.selection, trigger: kind)
                    PillButton(title: "Start \(kind == .hiit ? "HIIT" : kind.title.lowercased())", icon: "play.fill", action: begin)
                        .disabled(ring.link == .unpaired || countdown != nil)
                    Text("Keeps tracking when your screen is locked. Gripping a bar can interrupt the ring’s reading, and those gaps are shown as gaps.")
                        .font(.footnote).foregroundStyle(Glow.soft).multilineTextAlignment(.center)
                }
                .glowCard().rise(0)
                if !recorded.isEmpty {
                    Text("With heart rate").font(.title3.weight(.medium)).padding(.top, 10)
                    ForEach(recorded.prefix(30)) { w in
                        let st = WorkoutStats(w.samples, profile: profile)
                        Button { showing = w } label: {
                            row(w.kind.icon, w.kind.title, w.start, w.end.map { $0.timeIntervalSince(w.start) } ?? 0,
                                (st.average ?? w.ringAverage).map { "\($0) bpm avg" } ?? "No heart rate", chevron: true)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                if !others.isEmpty {
                    Text("From Apple Health").font(.title3.weight(.medium)).padding(.top, 10)
                    ForEach(Array(others)) { w in row("dumbbell", w.name, w.start, w.end.timeIntervalSince(w.start), detector.average(from: w.start, to: w.end).map { "\($0) bpm avg" } ?? w.source, chevron: false) }
                    Text("Start the workout here as well for a full heart rate chart.").font(.footnote).foregroundStyle(Glow.soft)
                } else if !health.connected {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Use Gravitus?").font(.headline.weight(.medium))
                        Text("Connect Apple Health and the workouts Gravitus saves there will show up here.").font(.subheadline).foregroundStyle(Glow.soft)
                        Button("Connect Apple Health") { Task { await health.connect() } }.font(.subheadline.weight(.semibold)).foregroundStyle(Glow.teal).frame(minHeight: 44)
                    }
                    .glowCard()
                }
            }
            .foregroundStyle(Glow.text).padding(.horizontal, 18).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden).demoScrolledToEnd().background(GlowBackground(tint: Glow.amber))
    }

    private func row(_ icon: String, _ title: String, _ start: Date, _ length: TimeInterval, _ note: String, chevron: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Glow.amber).frame(width: 42, height: 42).background(Glow.amber.opacity(0.13), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Glow.text)
                Text(start.formatted(.dateTime.weekday().day().month().hour().minute())).font(.footnote).foregroundStyle(Glow.soft)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Int(length / 60)) min").font(.body.monospacedDigit()).foregroundStyle(Glow.text)
                Text(note).font(.footnote).foregroundStyle(Glow.soft)
            }
            if chevron { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Glow.soft) }
        }
        .glowCard()
    }
}

private struct ActiveWorkout: View {
    let w: RecordedWorkout
    @ObservedObject var ring: RingSync
    let profile: PulseProfile?
    let onEnd: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            let bpm = ring.liveLink == .live || DemoData.active ? LiveRate.smoothed(ring.beats, now: clock.date) ?? (DemoData.active ? 132 : nil) : nil
            let st = WorkoutStats(w.samples, profile: profile)
            let share = bpm.flatMap { b in profile.map { Double(b) / WorkoutStats.maxHR(age: $0.age) } }
            let zone = share.map { $0 < 0.5 ? nil : min(4, Int(($0 - 0.5) * 10 + 1e-9)) } ?? nil
            let color = zone.map { zoneColors[$0] } ?? Glow.blue
            ScrollView {
                VStack(spacing: 22) {
                    HStack {
                        Label(w.kind.title, systemImage: w.kind.icon).font(.headline)
                        Spacer()
                        StatusDot(color: ring.link.color, active: ring.link.active)
                        Text(ring.link.isOpen || DemoData.active ? "Ring connected" : "Reconnecting").font(.subheadline).foregroundStyle(Glow.soft)
                    }
                    .padding(.top, 16)
                    Text(Duration.seconds(max(0, clock.date.timeIntervalSince(w.start))).formatted(.time(pattern: clock.date.timeIntervalSince(w.start) >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                        .font(Glow.number(64, .thin)).contentTransition(.numericText())
                    ZStack {
                        Circle().fill(color.opacity(0.16)).blur(radius: 34)
                        Circle().stroke(Color.white.opacity(0.08), lineWidth: 12)
                        Circle().trim(from: 0, to: min(1, share ?? 0)).stroke(color, style: .init(lineWidth: 12, lineCap: .round))
                            .rotationEffect(.degrees(-90)).shadow(color: color.opacity(0.6), radius: 12)
                        VStack(spacing: 0) {
                            Text(bpm.map { "\($0)" } ?? "–").font(Glow.number(78, .thin)).contentTransition(.numericText())
                            Text(bpm == nil ? "no signal" : "bpm").foregroundStyle(Glow.soft)
                            if let bpm { PulseTrace(bpm: bpm, color: color).frame(width: 120, height: 32).padding(.top, 4) }
                        }
                    }
                    .frame(width: 236, height: 236)
                    .animation(.spring(response: 0.7), value: bpm)
                    Text(zone.map { WorkoutStats.zoneNames[$0] } ?? (bpm == nil ? "Keep the ring snug" : profile == nil ? "Add your details to see zones" : "Below zone 1"))
                        .font(.title3.weight(.medium)).foregroundStyle(color)
                    HStack(spacing: 5) {
                        ForEach(0..<5) { i in
                            Capsule().fill(zoneColors[i].opacity(zone == i ? 1 : 0.24)).frame(height: zone == i ? 12 : 7)
                        }
                    }
                    .frame(height: 12).animation(.spring(response: 0.4), value: zone)
                    HStack {
                        stat("Average", st.average.map { "\($0)" }, "bpm"); stat("Highest", st.peak.map { "\($0)" }, "bpm"); stat("Burned", st.kcal.map { "\(Int($0))" }, "kcal")
                    }
                    .glowCard()
                    Button(action: onEnd) {
                        Label("End workout", systemImage: "stop.fill").font(.headline).foregroundStyle(Glow.hex(0x0b0f18))
                            .frame(maxWidth: .infinity, minHeight: 56).background(Glow.coral, in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
                .foregroundStyle(Glow.text).padding(.horizontal, 18).padding(.bottom, 110)
            }
            .scrollIndicators(.hidden).demoScrolledToEnd().background(GlowBackground(tint: color).animation(.easeInOut(duration: 1), value: zone))
        }
    }
    private func stat(_ t: String, _ v: String?, _ u: String) -> some View {
        VStack(spacing: 3) {
            Text(t).font(.footnote).foregroundStyle(Glow.soft)
            Text(v ?? "–").font(Glow.number(28))
            Text(u).font(.caption).foregroundStyle(Glow.soft)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WorkoutDetail: View {
    let w: RecordedWorkout
    let profile: PulseProfile?
    let match: HealthWorkout?
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false

    private struct Point: Identifiable { let id: Int; let t: Date; let bpm: Int; let run: Int }
    /// A new run starts after every gap, so the line breaks instead of bridging it.
    private var points: [Point] {
        var run = 0, last = 0.0
        return w.samples.enumerated().map { i, s in
            if i > 0, s.t - last > WorkoutStats.maxGap { run += 1 }
            last = s.t
            return Point(id: i, t: Date(timeIntervalSince1970: s.t), bpm: s.bpm, run: run)
        }
    }

    var body: some View {
        let st = WorkoutStats(w.samples, profile: profile)
        let length = (w.end ?? w.start).timeIntervalSince(w.start)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageTitle(w.kind.title)
                    Text(w.start.formatted(date: .complete, time: .shortened)).foregroundStyle(Glow.soft)
                    HStack {
                        stat("Time", "\(Int(length / 60))", "min"); stat("Average", (st.average ?? w.ringAverage).map { "\($0)" } ?? "–", "bpm")
                        stat("Highest", (st.peak ?? w.ringPeak).map { "\($0)" } ?? "–", "bpm"); stat("Burned", st.kcal.map { "\(Int($0))" } ?? "–", "kcal")
                    }
                    .glowCard().rise(0)
                    if points.count > 2 {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Heart rate").font(.headline.weight(.medium))
                            Chart(points) { p in
                                LineMark(x: .value("Time", p.t), y: .value("bpm", p.bpm), series: .value("Run", p.run))
                                    .foregroundStyle(Glow.coral).lineStyle(.init(lineWidth: 2, lineCap: .round)).interpolationMethod(.monotone)
                            }
                            .chartXScale(domain: w.start...max(w.end ?? w.start, w.start.addingTimeInterval(60)))
                            .chartYScale(domain: .automatic(includesZero: false))
                            .chartYAxis { AxisMarks { _ in AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(Glow.soft) } }
                            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Glow.soft) } }
                            .frame(height: 180)
                            if length > 0 { Text("The ring had a reading for \(Int(min(1, st.covered / length) * 100))% of this workout.").font(.footnote).foregroundStyle(Glow.soft) }
                        }
                        .glowCard().rise(1)
                    }
                    if profile != nil, st.covered > 0 {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Time in zones").font(.headline.weight(.medium))
                            ForEach((0..<5).reversed(), id: \.self) { i in
                                HStack(spacing: 10) {
                                    Text(WorkoutStats.zoneNames[i]).font(.subheadline).frame(width: 76, alignment: .leading)
                                    GeometryReader { g in
                                        Capsule().fill(Color.white.opacity(0.06))
                                        Capsule().fill(zoneColors[i]).frame(width: g.size.width * st.zoneSeconds[i] / max(1, st.covered))
                                    }
                                    .frame(height: 9)
                                    Text(Duration.seconds(st.zoneSeconds[i]).formatted(.time(pattern: .minuteSecond))).font(.subheadline.monospacedDigit()).foregroundStyle(Glow.soft).frame(width: 54, alignment: .trailing)
                                }
                            }
                        }
                        .glowCard().rise(2)
                    }
                    if w.samples.isEmpty, w.ringAverage != nil {
                        Text("Found from your ring’s readings every few minutes, so there’s no detailed chart.").font(.footnote).foregroundStyle(Glow.soft)
                    }
                    if let match {
                        Label("Also logged in \(match.source)", systemImage: "link").font(.subheadline).foregroundStyle(Glow.soft).glowCard()
                    }
                    Text("Calories are estimated from heart rate, which tends to read high for lifting.").font(.footnote).foregroundStyle(Glow.soft)
                    Button("Delete workout", role: .destructive) { confirm = true }.frame(maxWidth: .infinity, minHeight: 48)
                }
                .foregroundStyle(Glow.text).padding(.horizontal, 18).padding(.bottom, 30)
            }
            .background(GlowBackground(tint: Glow.coral))
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Glow.teal) } }
            .confirmationDialog("Delete this workout? This can’t be undone.", isPresented: $confirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: onDelete)
            }
        }
    }
    private func stat(_ t: String, _ v: String, _ u: String) -> some View {
        VStack(spacing: 3) {
            Text(t).font(.footnote).foregroundStyle(Glow.soft); Text(v).font(Glow.number(26)); Text(u).font(.caption).foregroundStyle(Glow.soft)
        }
        .frame(maxWidth: .infinity)
    }
}
