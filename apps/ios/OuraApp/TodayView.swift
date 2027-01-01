import SwiftUI

/// The app's look: a dark heads-up display lit by a cyan core, with gold for what to do next.
enum Glow {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
    static let teal = hex(0x58e0ff), blue = hex(0x4a9dff), violet = hex(0xa99bff)
    static let amber = hex(0xffc247), coral = hex(0xff6f5c)
    static let text = hex(0xf0f8ff), soft = hex(0xa3b8cc)
    static let card = hex(0x0d1c2b).opacity(0.82), line = teal.opacity(0.2)
    static let brand = LinearGradient(colors: [teal, blue], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func number(_ size: CGFloat, _ weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold).width(.expanded) }
}

struct GlowBackground: View {
    var tint: Color = Glow.blue
    var body: some View {
        ZStack {
            LinearGradient(colors: [Glow.hex(0x0c1c2c), Glow.hex(0x060c14), Glow.hex(0x04070c)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [tint.opacity(0.26), .clear], center: .init(x: 0.78, y: 0.02), startRadius: 0, endRadius: 360)
            RadialGradient(colors: [Glow.teal.opacity(0.13), .clear], center: .init(x: 0.05, y: 0.24), startRadius: 0, endRadius: 320)
            HexGrid(color: tint)
        }
        .ignoresSafeArea()
    }
}

private struct GlowCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Glow.card, in: HudShape())
            .overlay(HudShape().strokeBorder(Glow.line))
            .overlay(HudCorners().stroke(Glow.teal.opacity(0.85), lineWidth: 1.5))
            .contentShape(Rectangle())
    }
}
extension View { func glowCard() -> some View { modifier(GlowCard()) } }

/// A beating dot: still when nothing is connected, pulsing while data arrives.
struct StatusDot: View {
    let color: Color
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
            .background {
                if active && !reduceMotion {
                    Circle().fill(color.opacity(0.35)).scaleEffect(on ? 2.6 : 1).opacity(on ? 0 : 1)
                        .animation(.easeOut(duration: 1.3).repeatForever(autoreverses: false), value: on)
                        .onAppear { on = true }.onDisappear { on = false }
                }
            }
    }
}

extension RingLink {
    func title(syncedAt: Date?) -> String {
        switch self {
        case .unpaired: return "No ring paired"
        case .searching: return "Looking for your ring"
        case .syncing: return "Connected, syncing"
        case .waitingForPulse: return "Connected, finding pulse"
        case .live: return "Connected, live"
        case .connected: return "Connected"
        case .failed: return "Ring not found"
        case .idle:
            guard let syncedAt else { return "Not synced yet" }
            return Calendar.current.isDateInToday(syncedAt)
                ? "Synced \(syncedAt.formatted(date: .omitted, time: .shortened))"
                : "Synced \(syncedAt.formatted(.dateTime.day().month().hour().minute()))"
        }
    }
    var color: Color {
        switch self {
        case .live, .syncing, .waitingForPulse, .connected: return Glow.teal
        case .searching: return Glow.amber
        case .failed: return Glow.coral
        case .idle, .unpaired: return Glow.soft
        }
    }
    /// A link to the ring is open right now.
    var isOpen: Bool { [.syncing, .waitingForPulse, .live, .connected].contains(self) }
    var active: Bool {
        switch self {
        case .searching, .syncing, .waitingForPulse, .live, .connected: return true
        default: return false
        }
    }
}

struct MetricTile: View {
    let icon: String
    let color: Color
    let title: String
    let value: String?
    var unit = ""
    let note: String
    var series: [Double] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(color)
                Text(title).font(.subheadline).foregroundStyle(Glow.soft).lineLimit(1).minimumScaleFactor(0.75)
            }
            Group {
                if series.count > 2 { MiniLine(values: series, color: color) } else { Color.clear }
            }
            .frame(height: 38)
            if let value {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value).font(Glow.number(32)).foregroundStyle(Glow.text)
                    Text(unit).font(.footnote).foregroundStyle(Glow.soft)
                }
            } else {
                Capsule().fill(Color.white.opacity(0.1)).frame(width: 46, height: 6).frame(height: 38)
            }
            Text(note).font(.caption).foregroundStyle(Glow.soft)
                .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
        }
        .glowCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value.map { "\($0) \(unit)" } ?? "no reading yet"). \(note)")
    }
}

struct TodayView: View {
    let s: Summary
    @ObservedObject var ring: RingSync
    @ObservedObject var health: HealthReader
    @ObservedObject var recorder: WorkoutRecorder
    let today: String
    let refreshing: Bool
    var onSync: () -> Void
    var onRing: () -> Void
    var onLive: () -> Void
    var onProfile: () -> Void
    var onGoals: () -> Void
    var onReport: (ReportSel) -> Void
    var onTab: (AppTab) -> Void
    @ObservedObject private var detector = WorkoutDetector.shared
    @ObservedObject private var walks = WalkFinder.shared
    @AppStorage("muscle.seen") private var muscleSeen = 0.0
    @AppStorage("ill.seen") private var illSeen = ""
    @AppStorage("brief.done") private var briefDone = ""
    @AppStorage("goal.sessions") private var weekly = 4
    @AppStorage("goal.weight") private var goal = WeightGoal.cut
    @State private var askReminders = false
    @State private var showPlan = CommandLine.arguments.contains("-demoBrief")
    @State private var power = 0.0
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("goal.move") private var moveGoal = 500.0
    private var cutStats: CutStats { CutStats(weights: health.weights, food: health.food, today: Date()) }
    @ObservedObject private var goals = GoalStore.shared
    private var brief: MorningBrief {
        let c = cutStats
        return .make(s, today: today, cut: c, goal: GoalMath.effective(goal, target: goals.goals.targetKg, c), hasProfile: ProfileStore.exists)
    }
    private var coach: Coach {
        .make(eaten: health.food[Calendar.current.startOfDay(for: Date())], connected: health.connected, brief: brief, moved: moved, moveGoal: moveGoal,
              recovery: recovery, nights: min(Recovery.usable(s).count, Recovery.nightsNeeded),
              sessions: Coach.sessions(recorder.history, health.workouts, now: Date()).count, weekly: weekly)
    }
    private var showBrief: Bool {
        if DemoData.active { return CommandLine.arguments.contains("-demoBrief") }
        let hour = Calendar.current.component(.hour, from: Date())
        return ring.link != .unpaired && (4..<13).contains(hour) && briefDone != today
    }
    private var night: NightRow? { s.night(forDay: today) }
    private var recovery: Recovery? { Recovery.estimate(s, today: today) }
    private var moved: Double? { ProfileStore.exists ? s.activity_daily[today]?.active_kcal : nil }

    private var sessionsThisWeek: [Date] { Coach.sessions(recorder.history, health.workouts, now: Date()) }
    private var hour: Int {
        #if DEBUG
        if DemoData.active { return 10 }
        #endif
        return Calendar.current.component(.hour, from: Date())
    }
    private var next: NextStep {
        let eaten = health.food[Calendar.current.startOfDay(for: Date())], sessions = sessionsThisWeek
        return .make(paired: ring.link != .unpaired, recording: recorder.active != nil, hasProfile: ProfileStore.exists, connected: health.connected, hour: hour,
                     recovery: recovery?.score, trainedToday: sessions.contains { Calendar.current.isDateInToday($0) }, sessions: sessions.count, weekly: weekly,
                     eaten: Int(eaten?.kcal ?? 0), proteinLeft: brief.protein.map { $0 - Int(eaten?.protein ?? 0) }, moveLeft: moved.map { Int((moveGoal - $0).rounded()) })
    }
    private func go(_ a: NextStep.Action) {
        switch a {
        case .pair: onRing()
        case .profile: onProfile()
        case .health: Task { await health.connect() }
        case .sleep: openSleep()
        case .food: onTab(.body)
        case .workout, .train, .move: onTab(.train)
        case .none: break
        }
    }
    private func openSleep() { if night == nil { onTab(.vitals) } else { onReport(.init(day: today, sleep: true)) } }
    private var sleepGoal: Coach.Goal {
        let nap = s.naps(on: today).compactMap(\.in_bed_h).reduce(0, +)
        guard let n = night, let h = n.in_bed_h else { return .init(value: "–", unit: "", fraction: 0, note: nap > 0 ? "Nap \(SleepNight.text(nap * 60))" : "Wear it tonight") }
        return .init(value: Self.hours(h), unit: nap > 0 ? "in bed, plus \(SleepNight.text(nap * 60)) nap" : "in bed", fraction: (h + nap) / 8, note: n.sleep_score.map { "Sleep score \(Int($0.score.rounded()))" } ?? "See your night")
    }

    static func hours(_ h: Double) -> String { "\(Int(h))h \(Int((h * 60).rounded()) % 60)m" }
    static func ago(_ d: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(d)
        if s < 60 { return "Just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        return Calendar.current.isDateInToday(d) ? "Today at \(d.formatted(date: .omitted, time: .shortened))"
            : d.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                topBar
                core.padding(.bottom, 8)
                if illSeen != today, let check = BodyCheck.make(s, today: today), check.alert { BodyAlertCard(check: check, today: today) { withAnimation { illSeen = today } } }
                if muscleSeen < Date().timeIntervalSince1970 - 7 * 86400 { MuscleGuardCard(s: s, onlyAlert: true) { withAnimation { muscleSeen = Date().timeIntervalSince1970 } } }
                GoalCards(cut: cutStats, onEdit: onGoals)
                NextStepCard(step: next) { go(next.action) }.rise(0)
                if showBrief {
                    if showPlan {
                        MorningBriefCard(brief: brief) { withAnimation(.spring(response: 0.4)) { briefDone = today } }
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    } else {
                        Button { withAnimation(.spring(response: 0.4)) { showPlan = true } } label: {
                            HStack { Label("Morning brief", systemImage: "sun.horizon.fill").labelStyle(TintedLabel(color: Glow.amber)); Spacer(); Image(systemName: "chevron.down").font(.footnote).foregroundStyle(Glow.soft) }
                                .foregroundStyle(Glow.text).glowCard()
                        }
                        .buttonStyle(PressStyle()).rise(1)
                    }
                }
                ForEach(walks.found.prefix(2)) { WalkCard(w: $0).rise(1).transition(.opacity.combined(with: .scale(scale: 0.95))) }
                ForEach(detector.found.prefix(2)) { d in
                    DetectedCard(d: d, onSave: { k in withAnimation { detector.save(d, as: k, to: recorder) } },
                                 onDismiss: { withAnimation { detector.dismiss(d) } })
                        .rise(1).transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
                if askReminders { ReminderPrompt(ask: $askReminders).rise(1) }
                CoachGrid(coach: coach, sleep: sleepGoal, onEat: { onTab(.body) }, onMove: { onReport(.init(day: today, sleep: false)) },
                          onSleep: openSleep, onTrain: { onTab(.train) }).rise(1)
                if ring.link != .unpaired { heartCard.rise(2) }
                TagCard(s: s).rise(3)
                CaffeineCard().rise(3)
                if let warnings = s.clock?.warnings, !warnings.isEmpty { notice(warnings.joined(separator: "\n")) }
                if !s.modelErrors.isEmpty { notice(s.modelErrors.joined(separator: "\n")) }
                Text("Scores, calories and steps are this app’s own estimates, not Oura’s.")
                    .font(.caption).foregroundStyle(Glow.soft).multilineTextAlignment(.center).padding(.top, 6)
            }
            .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden).demoScrolledToEnd()
        .refreshable { onSync() }
        .background(GlowBackground(tint: coreColor))
        .onAppear(perform: powerUp)
        .onChange(of: phase) { old, new in if new == .active, old == .background { powerUp() } }
        .task(id: "\(s.nights.count)|\(ring.lastSuccessfulSyncAt?.timeIntervalSince1970 ?? 0)|\(s.activity_daily[today]?.steps ?? 0)|\(health.workouts.count)|\(health.food[Calendar.current.startOfDay(for: Date())]?.protein ?? 0)|\(weekly)|\(goal.rawValue)|\(goals.goals.targetKg ?? 0)") {
            askReminders = await ReminderPrompt.needed()
            await CoachFeed.publish(s)
            await detector.scan(s, recorded: recorder.history, health: health.workouts)
            await walks.check()
            await CoachFeed.checkStress(s)
        }
        .sensoryFeedback(.success, trigger: ring.link.isOpen) { _, open in open }
    }

    private func powerUp() {
        power = 0
        withAnimation(reduceMotion ? nil : .easeOut(duration: 1.3).delay(0.1)) { power = 1 }
    }
    private var coreColor: Color { (recovery?.score ?? 100) < 60 ? Glow.amber : Glow.teal }

    private var core: some View {
        let have = min(Recovery.usable(s).count, Recovery.nightsNeeded), need = Recovery.nightsNeeded + 1
        let r = recovery
        return Button(action: openSleep) {
            VStack(spacing: 14) {
                Reactor(level: power * (r.map { Double($0.score) / 100 } ?? Double(have) / Double(need)), color: coreColor)
                    .overlay {
                        VStack(spacing: 2) {
                            if let r { CountingNumber(value: Double(r.score) * power, size: 76); Text("Recovery").font(.subheadline.weight(.medium)).foregroundStyle(Glow.soft) }
                            else { Text("\(have)/\(need)").font(Glow.number(56)); Text("nights learned").font(.subheadline).foregroundStyle(Glow.soft) }
                        }
                        .shadow(color: .black.opacity(0.5), radius: 8)
                    }
                    .frame(maxWidth: 290)
                VStack(spacing: 5) {
                    Text(r?.call ?? (have == 0 ? "Wear it tonight" : "Getting to know you")).font(Glow.title(25)).multilineTextAlignment(.center)
                    Text(r.map { $0.reason.prefix(1).uppercased() + $0.reason.dropFirst() + "." } ?? "Recovery starts once the app knows what’s normal for you.")
                        .font(.body).foregroundStyle(Glow.soft).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
            }
            .foregroundStyle(Glow.text).frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel(r.map { "Recovery \($0.score). \($0.call). \($0.reason)" } ?? "Recovery not ready. \(have) of \(need) nights.")
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onRing) {
                HStack(spacing: 10) {
                    RingBadge(battery: ring.battery ?? s.device?.battery_pct, connected: ring.link.isOpen)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(ring.link.title(syncedAt: ring.lastSuccessfulSyncAt)).font(.subheadline.weight(.semibold))
                            .contentTransition(.opacity).lineLimit(1)
                        if let pct = ring.battery ?? s.device?.battery_pct, ring.link != .unpaired {
                            Text("Ring battery \(pct)%").font(.caption).foregroundStyle(pct < 20 ? Glow.coral : Glow.text.opacity(0.8))
                        }
                    }
                }
                .padding(.leading, 11).padding(.trailing, 17).frame(minHeight: 48)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(ring.link.isOpen ? Glow.teal.opacity(0.55) : Glow.line))
                .animation(.spring(response: 0.45), value: ring.link)
            }
            .accessibilityHint("Opens ring details")
            Spacer(minLength: 0)
            if ring.link != .unpaired {
                Button(action: onSync) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 16, weight: .medium))
                        .symbolEffect(.pulse, isActive: ring.busy || refreshing)
                        .rotationEffect(.degrees(ring.busy && !reduceMotion ? 360 : 0))
                        .animation(ring.busy && !reduceMotion ? .linear(duration: 1.2).repeatForever(autoreverses: false) : .default, value: ring.busy)
                        .frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle())
                }
                .disabled(ring.busy).accessibilityLabel(ring.busy ? "Syncing" : "Sync ring")
            }
            Button(action: onProfile) {
                Image(systemName: "person").font(.system(size: 16, weight: .medium))
                    .frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Your details")
        }
        .foregroundStyle(Glow.text).buttonStyle(PressStyle())
    }

    private var heartCard: some View {
        Button(action: onLive) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Heart rate", systemImage: "heart.fill").font(.headline.weight(.medium)).foregroundStyle(Glow.text)
                        .labelStyle(TintedLabel(color: Glow.coral))
                    Spacer()
                    Text(ring.liveLink == .live ? "Live" : "Go live").font(.subheadline.weight(.semibold)).foregroundStyle(Glow.hex(0x0b0f18))
                        .padding(.horizontal, 16).frame(minHeight: 34).background(Glow.brand, in: Capsule())
                }
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    Text(ring.lastPulse.map { "\($0.bpm)" } ?? "–").font(Glow.number(46)).foregroundStyle(Glow.text).contentTransition(.numericText())
                    Text("bpm").foregroundStyle(Glow.soft)
                    Spacer(minLength: 12)
                    if let p = ring.lastPulse { PulseTrace(bpm: p.bpm).frame(height: 44).frame(maxWidth: 170).opacity(ring.liveLink == .live ? 1 : 0.45) }
                }
                TimelineView(.everyMinute) { c in
                    Text(ring.liveLink == .live ? "Live from your ring" : ring.lastPulse.map { "Last reading · \(Self.ago($0.at, now: c.date))" } ?? "No reading yet")
                        .font(.footnote).foregroundStyle(Glow.soft)
                }
            }
            .glowCard()
        }
        .buttonStyle(PressStyle())
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Glow.soft).glowCard()
    }
}

struct TintedLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.icon.foregroundStyle(color); configuration.title }
    }
}
