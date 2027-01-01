import XCTest
@testable import OuraApp

final class NewFeatureTests: XCTestCase {
    private let cal = Calendar.current
    private func day(_ back: Int) -> Date { cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: Date()))! }

    func testHL7ResultsKeepLabRangesAndSkipCancelledOnes() throws {
        let hl7 = ["MSH|^~\\&|LAB|X|APP|Y|20261215101500||ORU^R01|1|P|2.3",
                   "PID|1||123^^^NHS||DOE^JANE||19900101|F",
                   "OBR|1|||FBC^Full blood count|||20261214083000",
                   "OBX|1|NM|718-7^Haemoglobin^LN||142|g/L|130-170|N|||F",
                   "OBX|2|SN|CRP^C reactive protein||<^0.6|mg/L|<5.0|N|||F",
                   "OBX|3|NM|FER^Ferritin||24|ug/L|30 - 400|L|||F",
                   "OBX|4|NM|BAD^Wrong tube||9|g/L|1-2|H|||W",
                   "OBX|5|ST|CMT^Comment||See note||||||F"].joined(separator: "\r")
        let r = try BloodImport.read(Data(hl7.utf8))
        XCTAssertEqual(r.map(\.name), ["Haemoglobin", "C reactive protein", "Ferritin"])
        XCTAssertEqual(r.map(\.status), [.inRange, .inRange, .low])
        XCTAssertEqual(r[1].valueText, "<0.6")
        XCTAssertEqual(cal.dateComponents([.year, .month, .day], from: r[0].date), DateComponents(year: 2026, month: 12, day: 14))
        XCTAssertFalse(String(data: try JSONEncoder().encode(r), encoding: .utf8)!.contains("JANE"))
    }

    func testWebPagePasteUsesSampleDateAndReadsLimits() throws {
        let page = """
        My Tests\nHL7 files for this health record\n```
        MSH|^~\\&|PATH|LAB||X|20260112122731||ORM^O01|1|P|2.4
        OBR|1|9|9|PATH^Pathology||20260112122710|20260112122710|||||||20260110100000
        ```
        MSH|^~\\&|PATH|LAB||X|20260114090604||ORU^R01|2|P|2.4
        OBR|1|9|9|PATH^Pathology||20260112122700|20260114090604|||||||20260110100000
        OBX|1|ST|GFR^estimated GFR^LAB|1|>90|ml/min|>60|N|||F
        OBX|2|ST|ABC^Marker A^LAB|1|<0.3|IU/L|1.7 - 8.6|L|||F
        NTE|1||1.7 - 8.6
        OBX|3|NM|PLT^Platelets^LAB|1|206|10\\S\\9/L|150 - 450|N|||F
        ```
        © Lab
        """
        let r = try BloodImport.read(Data(page.utf8))
        XCTAssertEqual(r.map(\.status), [.inRange, .low, .inRange])
        XCTAssertEqual(r.last?.unit, "10^9/L")
        XCTAssertTrue(r.allSatisfy { cal.component(.day, from: $0.date) == 10 })
    }

    private func blood(_ d: Int, _ n: String, _ v: Double, _ u: String = "x", lo: Double? = nil, hi: Double? = nil, q: String = "") -> BloodResult {
        .init(date: at(d, 9), name: n, value: v, qualifier: q, unit: u, low: lo, high: hi)
    }

    func testPageSourceReadsLikeThePage() throws {
        let html = "<div><pre>MSH|^~\\&amp;|PATH|LAB||X|20260114||ORU^R01|2|P|2.4\nOBR|1|9|9|P||20260110|20260114\nOBX|1|NM|CRP^Hs CRP^LAB|1|0.5|mg/L|&lt;3.00|N|||F\n</pre><hr></div>"
        let r = try BloodImport.read(Data(html.utf8))
        XCTAssertEqual(r.count, 1); XCTAssertEqual(r.first?.high, 3); XCTAssertEqual(r.first?.status, .inRange)
    }

    func testMarkersFromDifferentLabsLineUp() {
        XCTAssertEqual(BloodMarker.key(blood(1, "Hb A1c (mmol/mol)", 1, "mMol/Mol")), BloodMarker.key(blood(1, "HbA1c", 1, "mmol/mol")))
        XCTAssertEqual(BloodMarker.key(blood(1, "Platelets", 1, "x10^9/L")), BloodMarker.key(blood(1, "Platelets", 1, "10^9/L")))
        XCTAssertEqual(BloodMarker.name("Testosterone, Total"), BloodMarker.name("Serum testosterone"))
        XCTAssertNotEqual(BloodMarker.name("Free Testosterone"), BloodMarker.name("Testosterone"))
        XCTAssertNotEqual(BloodMarker.key(blood(1, "Glucose", 1, "mg/dL")), BloodMarker.key(blood(1, "Glucose", 1, "mmol/L")))
    }

    func testContextUsesTheWeeksBeforeATest() {
        let day = at(29, 0)
        let food = Dictionary(uniqueKeysWithValues: (1...10).map { (cal.date(byAdding: .day, value: -$0, to: day)!, DayFood(kcal: 2000, protein: 150)) })
        let h = HealthHistory(weights: [WeighIn(day: at(27, 0), kg: 80), WeighIn(day: at(1, 0), kg: 90)], food: food, workouts: [])
        let c = TestContext(day: day, history: h, note: nil)
        XCTAssertEqual(c.kg, 80); XCTAssertEqual(c.food?.kcal, 2000); XCTAssertNil(c.sessions)
        XCTAssertEqual(TestContext(day: day, history: h, note: .init(day: day, kg: 95, text: "")).kg, 95)
        XCTAssertNil(TestContext(day: at(3, 0), history: h, note: nil).food)
    }

    func testInsightsFitOnlyWhenDirectionsMatch() {
        var a = TestContext(day: at(1, 0), history: .init(), note: nil), b = a
        a.kg = 100; b.kg = 85
        func notes(_ n: String, _ x: Double, _ y: Double, others: [BloodResult] = [], male: Bool = true) -> [Bool] {
            let new = blood(20, n, y, lo: 1, hi: 1000)
            return BloodInsight.notes(.init(old: blood(1, n, x, lo: 1, hi: 1000), new: new), from: a, to: b, test: [new] + others, male: male).map(\.fits)
        }
        XCTAssertEqual(notes("Triglycerides", 20, 10), [true])
        XCTAssertEqual(notes("Triglycerides", 10, 20), [false])
        XCTAssertEqual(notes("Triglycerides", 10, 10.5), [])
        XCTAssertEqual(notes("Testosterone", 12, 18), [true])
        XCTAssertEqual(notes("Testosterone", 12, 18, male: false), [])
        // Suppressed LH and FSH must never be explained away by weight loss.
        XCTAssertEqual(notes("Testosterone", 12, 18, others: [blood(20, "LH", 0.3, lo: 2, hi: 9, q: "<"), blood(20, "FSH", 0.3, lo: 2, hi: 9, q: "<")]), [false])
        b.kg = 99; XCTAssertEqual(notes("Triglycerides", 20, 10), [])
    }

    func testChangeKindsAndLimits() {
        func kind(_ x: BloodResult, _ y: BloodResult) -> BloodChange.Kind { BloodChange(old: x, new: y).kind }
        XCTAssertEqual(kind(blood(1, "A", 5, lo: 4, hi: 9), blood(2, "A", 3, lo: 4, hi: 9)), .nowOutside)
        XCTAssertEqual(kind(blood(1, "A", 3, lo: 4, hi: 9), blood(2, "A", 5, lo: 4, hi: 9)), .nowInside)
        XCTAssertEqual(kind(blood(1, "A", 5, lo: 4, hi: 9), blood(2, "A", 5.2, lo: 4, hi: 9)), .steady)
        XCTAssertNil(BloodChange(old: blood(1, "A", 90, q: ">"), new: blood(2, "A", 80)).percent)
    }

    func testNextStepPicksOneSensibleThing() {
        func next(paired: Bool = true, recording: Bool = false, profile: Bool = true, connected: Bool = true, hour: Int = 10, recovery: Int? = 80, trained: Bool = false,
                  sessions: Int = 1, eaten: Int = 500, protein: Int? = 60, move: Int? = 200) -> NextStep.Action {
            NextStep.make(paired: paired, recording: recording, hasProfile: profile, connected: connected, hour: hour, recovery: recovery, trainedToday: trained,
                          sessions: sessions, weekly: 4, eaten: eaten, proteinLeft: protein, moveLeft: move).action
        }
        XCTAssertEqual(next(paired: false, profile: false), .pair); XCTAssertEqual(next(recording: true), .workout)
        XCTAssertEqual(next(profile: false), .profile); XCTAssertEqual(next(connected: false), .health)
        XCTAssertEqual(next(), .train); XCTAssertEqual(next(recovery: nil), .train)
        XCTAssertEqual(next(recovery: 40), .sleep)
        // A low recovery day never turns into a push to train later on.
        for h in 0..<24 { XCTAssertNotEqual(next(hour: h, recovery: 40), .train) }
        XCTAssertEqual(next(hour: 14, eaten: 0), .food); XCTAssertEqual(next(hour: 18, trained: true), .food)
        XCTAssertEqual(next(hour: 18, trained: true, protein: 5), .move)
        XCTAssertEqual(next(hour: 22, trained: true, protein: 0), .none); XCTAssertEqual(next(hour: 12, trained: true, move: -10), .none)
    }

    func testReactorLightsInProportion() {
        XCTAssertEqual(Reactor.lit(0), 0); XCTAssertEqual(Reactor.lit(0.5), 15); XCTAssertEqual(Reactor.lit(1.4), 30)
    }

    func testSleepRunsAndNaps() {
        var n = NightRow(); n.start_unix = Int64(at(10, 0).timeIntervalSince1970); n.end_unix = n.start_unix! + 3600; n.in_bed_h = 1
        n.staging_source = "ring"; n.stages = [2, 2, 1, 1, 0, 3, 3, 4]
        let r = SleepNight.runs(n)
        XCTAssertEqual(r.map(\.stage), [2, 1, 3, 4]); XCTAssertEqual(r[1].end.timeIntervalSince(r[1].start), 900)
        XCTAssertEqual(SleepNight.minutes(n)[1], 15)
        XCTAssertFalse(n.isNap)
        var nap = NightRow(); nap.wake_ymd = "2026-06-10"; nap.in_bed_h = 0.5
        nap.start_unix = Int64(Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 14))!.timeIntervalSince1970)
        XCTAssertTrue(nap.isNap)
        var s = Summary(); s.nights = [nap]
        XCTAssertNil(s.night(forDay: "2026-06-10")); XCTAssertEqual(s.naps(on: "2026-06-10").count, 1)
        nap.in_bed_h = 7; XCTAssertFalse(nap.isNap)
    }

    func testStressCountsOnlyStillWakingTime() {
        typealias S = WorkoutDetector.Slot
        func day(_ d: Int, _ bpm: Double, _ met: Double = 0.1) -> [S] { (0..<20).map { S(start: at(d, 10).timeIntervalSince1970 + Double($0) * 300, bpm: bpm + Double($0 % 3), met: met) } }
        let past = (1...4).flatMap { day($0, 65) }
        let base = DayStress.baseline(DayStress.still(past, skip: []), before: at(5, 0), calendar: cal)!
        XCTAssertEqual(base.middle, 66); XCTAssertEqual(base.spread, 5)
        XCTAssertNil(DayStress.baseline(DayStress.still(day(1, 65) + day(2, 65), skip: []), before: at(5, 0), calendar: cal))
        XCTAssertEqual(DayStress.make(DayStress.still(day(5, 65), skip: []), day: at(5, 12), base: base, calendar: cal).raisedMinutes, 0)
        XCTAssertEqual(DayStress.make(DayStress.still(day(5, 80), skip: []), day: at(5, 12), base: base, calendar: cal).raisedMinutes, 100)
        XCTAssertTrue(DayStress.make(DayStress.still(day(5, 80), skip: []), day: at(5, 12), base: base, calendar: cal).strainedNow(at(5, 11, 30)))
        XCTAssertFalse(DayStress.make(DayStress.still(day(5, 80), skip: []), day: at(5, 12), base: base, calendar: cal).strainedNow(at(5, 15)))
        // Moving about, or training, is not stress.
        XCTAssertTrue(DayStress.still(day(5, 120, 3), skip: []).isEmpty)
        XCTAssertTrue(DayStress.still(day(5, 80), skip: [DateInterval(start: at(5, 9), end: at(5, 13))]).isEmpty)
        let walk = S(start: at(5, 9, 55).timeIntervalSince1970, bpm: 110, met: 3)
        XCTAssertEqual(DayStress.still([walk] + day(5, 80), skip: []).count, 14)
    }

    func testTagEffectsNeedEnoughNights() {
        var s = Summary(); var log: [String: [DayTag]] = ["2026-06-01": [.travel]]
        for d in 2...12 {
            var n = NightRow(); n.wake_ymd = String(format: "2026-06-%02d", d); n.in_bed_h = 7; n.hrv_ms = d <= 5 ? 40 : 50; n.rhr = d <= 5 ? 60 : 55
            s.nights.append(n)
            if (3...5).contains(d) { log[TagStore.shift(n.wake_ymd!, by: -1)] = [.alcohol] }
        }
        let e = TagEffect.all(log, s)
        XCTAssertEqual(e.first { $0.tag == .alcohol }?.hrvPct, -20); XCTAssertEqual(e.first { $0.tag == .alcohol }?.rhr, 5)
        XCTAssertEqual(e.first { $0.tag == .travel }?.ready, false); XCTAssertNil(e.first { $0.tag == .caffeine })
        XCTAssertEqual(TagStore.shift("2026-03-01", by: -1), "2026-02-28"); XCTAssertEqual(TagStore.shift("2026-12-31", by: 1), "2027-01-01")
    }

    func testWidgetClearsYesterday() {
        let s = WidgetSnapshot(day: at(10, 9), recovery: 80, call: "x", kcalTarget: 2000, eaten: 1500, moved: 300, moveGoal: 500, sessions: 2, weekly: 4)
        XCTAssertEqual(s.on(at(10, 22), calendar: cal), s)
        let next = s.on(at(11, 0), calendar: cal)
        XCTAssertNil(next.recovery); XCTAssertNil(next.moved); XCTAssertEqual(next.eaten, 0); XCTAssertEqual(next.sessions, 2)
        XCTAssertEqual(s.food.1, "kcal left")
    }

    func testFHIRBundle() throws {
        let json = #"{"resourceType":"Bundle","entry":[{"resource":{"resourceType":"Observation","status":"final","effectiveDateTime":"2026-12-14","code":{"text":"HbA1c"},"valueQuantity":{"value":34,"unit":"mmol/mol"},"referenceRange":[{"high":{"value":42}}]}}]}"#
        let r = try BloodImport.read(Data(json.utf8))
        XCTAssertEqual(r.count, 1); XCTAssertEqual(r[0].status, .inRange); XCTAssertEqual(r[0].high, 42)
        XCTAssertThrowsError(try BloodImport.read(Data("%PDF-1.4".utf8)))
    }

    func testCutPaceAndMaintenance() throws {
        let weights = (0..<28).reversed().map { WeighIn(day: day($0), kg: 80 + Double($0) * 0.08) }   // 0.56 kg a week
        var food = Dictionary(uniqueKeysWithValues: (1..<28).map { (day($0), DayFood(kcal: 2000)) })
        food[day(4)] = DayFood(kcal: 300)   // barely logged: must not count
        let c = CutStats(weights: weights, food: food, today: Date())
        XCTAssertEqual(try XCTUnwrap(c.lossPerWeek), 0.56, accuracy: 0.01)
        XCTAssertEqual(c.pace, .onTrack)
        XCTAssertEqual(try XCTUnwrap(c.averageIntake), 2000, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(c.maintenance), 2616, accuracy: 15)
        XCTAssertNil(CutStats(weights: Array(weights.suffix(3)), food: food, today: Date()).pace)
    }

    func testWorkoutGapsAreNotCounted() throws {
        let samples = [0, 5, 10, 200, 205].map { PulseSample(t: Double($0), bpm: 140) }
        let st = WorkoutStats(samples, profile: PulseProfile(sex: "M", age: 30, weightKg: 75))
        XCTAssertEqual(st.covered, 15)
        XCTAssertEqual(st.zoneSeconds.reduce(0, +), 15)
        XCTAssertEqual(try XCTUnwrap(st.kcal), WorkoutStats.kcalPerMinute(140, PulseProfile(sex: "M", age: 30, weightKg: 75)) / 4, accuracy: 0.01)
        XCTAssertNil(WorkoutStats(samples, profile: nil).kcal)
    }

    func testHeartbeatKeepsTheMeasuredRate() {
        let t = Date()
        // A beat noticed slightly late must not push every later beat back.
        XCTAssertEqual(Heartbeat.due(after: t, bpm: 60, now: t.addingTimeInterval(0.02)).timeIntervalSince(t), 1, accuracy: 0.001)
        XCTAssertEqual(Heartbeat.due(after: t, bpm: 120, now: t).timeIntervalSince(t), 0.5, accuracy: 0.001)
        XCTAssertEqual(Heartbeat.due(after: t, bpm: 60, gap: 0.94, now: t).timeIntervalSince(t), 0.94, accuracy: 0.001)
        XCTAssertTrue(Heartbeat.believable(0.9, bpm: 60)); XCTAssertFalse(Heartbeat.believable(2, bpm: 60)); XCTAssertFalse(Heartbeat.believable(0.4, bpm: 60))
        // After a lost signal it starts again instead of firing a burst.
        let later = t.addingTimeInterval(20)
        XCTAssertGreaterThan(Heartbeat.due(after: t, bpm: 60, now: later), later)
        XCTAssertGreaterThan(MonitorSweep.wave(0), 0.9)
        XCTAssertEqual(MonitorSweep.wave(0.45), 0, accuracy: 0.01)
        XCTAssertEqual(MonitorSweep.age(at: 0.4, pen: 0.5, window: 3), 0.3, accuracy: 1e-9)
        XCTAssertEqual(MonitorSweep.age(at: 0.9, pen: 0.1, window: 3), 0.6, accuracy: 1e-9)
    }

    func testDetectsTrainingButNotStressOrMissingMovement() {
        typealias Slot = WorkoutDetector.Slot
        func day(_ bpm: [Double?], met: Double?) -> [Slot] { bpm.enumerated().map { Slot(start: Double($0) * 300, bpm: $1, met: met) } }
        // Rest, 35 minutes up with a ten-minute hole in the signal, rest.
        let session: [Double?] = [62, 64, 118, 130, nil, nil, 126, 121, 133, 70, 66]
        let hit = WorkoutDetector.detect(day(session, met: 2), resting: 55, maxHR: 187)
        XCTAssertEqual(hit.count, 1)
        XCTAssertEqual(hit.first?.start, Date(timeIntervalSince1970: 600))
        XCTAssertEqual(hit.first?.end, Date(timeIntervalSince1970: 2700))
        XCTAssertEqual(hit.first?.peak, 133)
        XCTAssertTrue(WorkoutDetector.detect(day(session, met: 0.1), resting: 55, maxHR: 187).isEmpty)   // sitting still
        XCTAssertTrue(WorkoutDetector.detect(day(session, met: nil), resting: 55, maxHR: 187).isEmpty)
        XCTAssertTrue(WorkoutDetector.detect(day([60, 120, 122, 61, 60], met: 3), resting: 55, maxHR: 187).isEmpty)   // ten minutes
        let twice = day([120, 121, 125, 60, 60, 60, 60, 128, 130, 131], met: 2)
        XCTAssertEqual(WorkoutDetector.detect(twice, resting: 55, maxHR: 187).count, 2)
    }

    func testBriefTargetsStayWithinSafeLimits() throws {
        var s = Summary()
        s.profile = Profile(sex: "M", age: 30, height_m: 1.78, weight_kg: 80, ring_size: 10)
        func cut(_ maintenance: Double?) -> CutStats {
            var c = CutStats(weights: [], food: [:], today: Date()); c.trendKg = 80; c.maintenance = maintenance; return c
        }
        func brief(_ m: Double?, _ g: WeightGoal = .cut, profile: Bool = true) -> MorningBrief {
            .make(s, today: "2027-01-01", cut: cut(m), goal: g, hasProfile: profile)
        }
        // 0.75% of 80 kg a week is 660 kcal a day, held to a fifth of 2600.
        XCTAssertEqual(brief(2600).kcal, 2080)
        XCTAssertEqual(brief(2600, .maintain).kcal, 2600)
        XCTAssertEqual(brief(2600).protein, 160)
        XCTAssertEqual(brief(1900).kcal, 1770)   // never under resting burn
        XCTAssertNil(brief(nil).kcal)
        XCTAssertNil(brief(2600, profile: false).kcal)
    }

    func testOldSavedWorkoutsStillOpen() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"strength","start":0,"samples":[]}]"#
        XCTAssertEqual(try JSONDecoder().decode([RecordedWorkout].self, from: Data(old.utf8)).count, 1)
    }

    func testCoachCountsAWorkoutLoggedTwiceOnce() {
        let now = Date(), start = cal.dateInterval(of: .weekOfYear, for: now)!.start.addingTimeInterval(36000)
        let own = RecordedWorkout(kind: .strength, start: start, end: start.addingTimeInterval(3600))
        func other(_ offset: Double) -> HealthWorkout {
            .init(id: UUID(), name: "Strength", source: "G", start: start.addingTimeInterval(offset), end: start.addingTimeInterval(offset + 3600), kcal: nil)
        }
        XCTAssertEqual(Coach.sessions([own], [other(300), other(86400), other(-8 * 86400)], now: now).count, 2)
    }

    private func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 6, day: d, hour: h, minute: m))! }

    func testGoalRemindersRespectRestDaysAndFinishedGoals() {
        func ids(_ moved: Double?, _ recovery: Int?, _ protein: Double?) -> [String] {
            Reminders.goals(.init(day: at(10, 9), moved: moved, moveGoal: 500, recovery: recovery, kcal: 2000, protein: 160, weekly: 4),
                            protein: protein, asOf: "14:00", now: at(10, 14)).map(\.id)
        }
        XCTAssertEqual(ids(200, 80, 90), ["goal.move", "goal.protein"])
        XCTAssertEqual(ids(200, 45, 150), [])
        XCTAssertEqual(ids(480, nil, nil), [])
    }

    func testStandRemindersFollowLastWalkAndStayInHours() {
        XCTAssertEqual(Reminders.stand(lastMoved: at(10, 10, 20), now: at(10, 10, 50)).map(\.at), [at(10, 11, 20), at(10, 12, 20), at(10, 13, 20)])
        XCTAssertEqual(Reminders.stand(lastMoved: at(10, 10), now: at(10, 12, 30)).first?.at, at(10, 13))
        XCTAssertEqual(Reminders.stand(lastMoved: at(10, 19, 30), now: at(10, 19, 40)).map(\.at), [at(10, 20, 30)])
        XCTAssertEqual(Reminders.stand(lastMoved: at(10, 5), now: at(10, 5, 30)).map(\.at), [])
    }

    func testBedtimeAndWeighInFollowUsualWaking() {
        let wake = Reminders.usualWake([at(6, 7), at(7, 7, 10), at(8, 10, 30)])
        XCTAssertEqual(wake, 430)
        XCTAssertNil(Reminders.usualWake([at(6, 7), at(7, 7)]))
        XCTAssertEqual(Reminders.bed(wake: 420, now: at(10, 12)).map(\.at), [at(10, 21, 45), at(11, 21, 45), at(12, 21, 45)])
        XCTAssertEqual(Reminders.bed(wake: 420, issues: [.falling, .short], now: at(10, 12)).first?.at, at(10, 20, 45))
        XCTAssertEqual(Reminders.bed(wake: 300, now: at(10, 12)).first?.at, at(10, 20, 15))
        XCTAssertEqual(Reminders.bed(wake: 660, now: at(10, 12)).first?.at, at(10, 23, 15))
        XCTAssertEqual(Reminders.weigh(doneToday: false, wake: 420, now: at(10, 6)).map(\.at), [at(10, 7, 15), at(11, 7, 15), at(12, 7, 15)])
        XCTAssertEqual(Reminders.weigh(doneToday: true, wake: 420, now: at(10, 6)).map(\.at), [at(11, 7, 15), at(12, 7, 15)])
    }

    func testMealRemindersStopOnceLogged() {
        func ids(_ kcal: Double?, _ hour: Int = 7) -> [String] { Reminders.meals(today: kcal.map { DayFood(kcal: $0) }, target: 2000, now: at(10, hour)).map(\.id).filter { $0.hasSuffix(".0") } }
        XCTAssertEqual(ids(nil), ["breakfast.0", "lunch.0", "dinner.0", "meals.0"])
        XCTAssertEqual(ids(500), ["lunch.0", "dinner.0", "meals.0"])
        XCTAssertEqual(ids(1100), ["dinner.0", "meals.0"])
        XCTAssertEqual(ids(1800), [])
        XCTAssertEqual(ids(nil, 13), ["dinner.0", "meals.0"])
        XCTAssertEqual(Reminders.meals(today: nil, target: nil, now: at(10, 21)).count, 6)   // the next two days
    }

    func testWaterAndWeighInsFollowTheChosenNumber() {
        XCTAssertEqual(Reminders.water(count: 4, wake: 420, now: at(10, 6)).prefix(4).map(\.at), [at(10, 8), at(10, 12), at(10, 16), at(10, 20)])
        XCTAssertTrue(Reminders.water(count: 0, wake: 420, now: at(10, 6)).isEmpty)
        // 8 June 2026 is a Monday.
        for n in 1...7 { XCTAssertEqual((8...14).filter { Reminders.weighDay(at($0, 8), perWeek: n) }.count, n); XCTAssertTrue(Reminders.weighDay(at(8, 8), perWeek: n)) }
    }

    func testGoals() {
        var c = CutStats(weights: [], food: [:], today: Date()); c.trendKg = 79.9
        XCTAssertFalse(GoalMath.reached(.cut, target: 80, c))   // no trend yet
        c.lossPerWeek = 0.5
        XCTAssertTrue(GoalMath.reached(.cut, target: 80, c)); XCTAssertFalse(GoalMath.reached(.gain, target: 80, c))
        XCTAssertEqual(GoalMath.effective(.cut, target: 80, c), .maintain); XCTAssertEqual(GoalMath.effective(.cut, target: 78, c), .cut)
        XCTAssertEqual(GoalMath.progress(start: 90, target: 80, now: 85), 0.5); XCTAssertEqual(GoalMath.progress(start: 90, target: 80, now: 95), 0)
        XCTAssertEqual(GoalMath.weeks(from: 100, to: 94), 8)
        XCTAssertEqual(GoalMath.nextLift(after: 200), 205); XCTAssertEqual(GoalMath.nextLift(after: 40), 42.5)
        XCTAssertEqual(GoalMath.lowest(heightM: 1.8), 60)
        let e = LiftEntry(lift: "Row", date: Date(), kg: 100)
        XCTAssertEqual(GoalMath.liftsReached(["Row": 100, "Squat": 50], [e]).map(\.lift), ["Row"]); XCTAssertTrue(GoalMath.liftsReached(["Row": 102.5], [e]).isEmpty)
    }

    func testGymHabitFindsUsualDays() {
        // Mondays and Thursdays for four weeks. 1 June 2026 is a Monday.
        let s = [1, 4, 8, 11, 15, 18, 22, 25].map { at($0, 17, 30) } + [at(13, 10)]
        let h = GymHabit.find(s, now: at(26, 9), calendar: cal)!
        XCTAssertEqual(h.days, [2: 1050, 5: 1050])
        XCTAssertEqual(h.next(after: at(26, 9), sessions: s, calendar: cal), at(29, 17, 30))
        XCTAssertNil(GymHabit.find(Array(s.prefix(3)), now: at(26, 9), calendar: cal))
        let plan = Reminders.gym(sessions: [at(25, 17, 30)], last: at(25, 17, 30), weekly: 3, recoveryToday: nil, habit: h, now: at(28, 9))
        XCTAssertEqual(plan.first?.at, at(29, 16, 30))
    }

    func testWalksJoinAcrossShortStops() {
        typealias W = WalkFinder.Stretch
        func s(_ a: Int, _ b: Int) -> W { W(start: at(10, 9).addingTimeInterval(Double(a) * 60), end: at(10, 9).addingTimeInterval(Double(b) * 60)) }
        XCTAssertEqual(WalkFinder.join([s(8, 14), s(0, 6), s(16, 25)]), [s(0, 25)])
        XCTAssertEqual(WalkFinder.join([s(0, 5), s(20, 26)]), [])
        XCTAssertEqual(WalkFinder.join([s(0, 2), s(5, 7), s(10, 12)]), [], "mostly standing about")
        let t = at(10, 9).timeIntervalSince1970
        func slots(_ n: Int, _ met: Double) -> [WorkoutDetector.Slot] { (0..<12).map { .init(start: t + Double($0) * 300, bpm: 80, met: $0 < n ? met : 0.2) } }
        XCTAssertEqual(WalkFinder.fromRing(slots(6, 2)), [s(0, 30)]); XCTAssertEqual(WalkFinder.fromRing(slots(3, 2)), []); XCTAssertEqual(WalkFinder.fromRing(slots(6, 1)), [])
    }

    func testMuscleGuard() {
        let now = at(28, 12), down = CutStats(weights: (0..<20).map { WeighIn(day: now.addingTimeInterval(Double($0 - 20) * 86400), kg: 90 - Double($0) * 0.1) }, food: [:], today: now, calendar: cal)
        XCTAssertGreaterThan(down.lossPerWeek ?? 0, 0.5)
        func e(_ ago: Double, _ kg: Double, _ reps: Int = 1) -> LiftEntry { .init(lift: "Row", date: now.addingTimeInterval(-ago * 86400), kg: kg, reps: reps) }
        func run(_ l: [LiftEntry], _ c: CutStats? = nil, protein: Double? = nil) -> MuscleGuard { .make(l, cut: c ?? down, protein: protein, kg: 88, sleep: 8, now: now, calendar: cal) }
        XCTAssertEqual(run([e(40, 100), e(30, 100), e(5, 90)]).state, .learning, "one bad day is not a slide")
        let slid = run([e(40, 100), e(30, 100), e(10, 90), e(5, 88)], protein: 100)
        XCTAssertEqual(slid.state, .slipping); XCTAssertEqual(slid.lifts[0].change, -10, accuracy: 0.01); XCTAssertEqual(slid.reasons.count, 1)
        XCTAssertEqual(run([e(40, 120), e(35, 100), e(30, 100), e(10, 98), e(5, 99)]).state, .holding, "one all-out PB is not the bar")
        XCTAssertEqual(run([e(40, 100), e(30, 100), e(10, 90, 4), e(5, 85)]).state, .holding, "more reps count")
        let mild = [e(40, 100), e(30, 100), e(10, 94), e(5, 94)]
        XCTAssertEqual(run(mild).state, .holding, "a small dip on one lift")
        XCTAssertEqual(run(mild + mild.map { var o = $0; o.id = UUID(); o.lift = "Press"; return o }).state, .slipping, "the same dip on two")
        XCTAssertEqual(run([e(40, 100), e(30, 100), e(10, 90), e(5, 88)], CutStats(weights: [], food: [:], today: now, calendar: cal)).state, .holding, "not losing weight")
    }

    func testLiftsWithEqualBestsKeepTheirOrder() {
        let all = ["Press", "Bench", "Row", "Curl", "Squat"].map { LiftEntry(lift: $0, date: at(1, 9), kg: $0 == "Squat" ? 120 : 100) }
        for _ in 0..<20 { XCTAssertEqual(LiftMath.names(all.shuffled()), ["Squat", "Bench", "Curl", "Press", "Row"]) }
    }

    func testWalksAreNotGymSessions() {
        let now = at(10, 20), w = RecordedWorkout(kind: .walk, start: at(10, 9), end: at(10, 10)), g = RecordedWorkout(kind: .strength, start: at(10, 17), end: at(10, 18))
        let h = HealthWorkout(id: UUID(), name: "Walking", source: "x", start: at(10, 12), end: at(10, 13), kcal: nil)
        XCTAssertEqual(Coach.sessions([w, g], [h], now: now, calendar: cal), [at(10, 17)])
    }

    func testCombinedGoalLosesMoreSlowly() {
        XCTAssertEqual(GoalMath.weeks(from: 100, to: 94, loss: WeightGoal.recomp.weeklyLoss), 12)
        XCTAssertTrue(WeightGoal.recomp.losing); XCTAssertFalse(WeightGoal.gain.losing)
    }

    func testBodyCheckNeedsSeveralSignals() {
        func make(_ temp: Double, _ rhr: Double, _ breath: Double, _ hrv: Double = 50, nights: Int = 8) -> BodyCheck? {
            var s = Summary()
            for d in 0..<nights {
                var n = NightRow(); n.wake_ymd = String(format: "2026-06-%02d", 20 - d); n.in_bed_h = 7; n.skin_temp = d == 0 ? temp : 35; n.rhr = d == 0 ? rhr : 55; n.breath_rate = d == 0 ? breath : 14; n.hrv_ms = d == 0 ? hrv : 50
                s.nights.append(n)
            }
            return BodyCheck.make(s, today: "2026-06-20")
        }
        XCTAssertEqual(make(35.1, 56, 14.2)?.signals, []); XCTAssertEqual(make(35.1, 62, 14)?.alert, false)
        XCTAssertEqual(make(35.8, 60, 14)?.alert, true); XCTAssertEqual(make(35.1, 60, 16, 35)?.alert, true)
        XCTAssertNil(make(36, 70, 18, nights: 4))
    }

    func testCaffeineWearsOff() {
        let e = [CaffeineEntry(at: at(10, 9), name: "a", mg: 100), CaffeineEntry(at: at(10, 23), name: "b", mg: 80)]
        XCTAssertEqual(CaffeineMath.left(e, at: at(10, 14)), 50, accuracy: 0.01); XCTAssertEqual(CaffeineMath.left(e, at: at(10, 19)), 25, accuracy: 0.01)
        XCTAssertTrue(CaffeineMath.isLate(at(10, 15), calendar: cal)); XCTAssertFalse(CaffeineMath.isLate(at(10, 9), calendar: cal)); XCTAssertTrue(CaffeineMath.isLate(at(10, 1), calendar: cal))
    }

    func testBloodRangesAndGroups() {
        func r(_ v: Double, _ lo: Double?, _ hi: Double?) -> BloodResult { .init(date: Date(), name: "x", value: v, unit: "u", low: lo, high: hi) }
        XCTAssertEqual(BloodRange.scale(low: 10, high: 20, values: [15]), 5...25)
        XCTAssertEqual(BloodRange.scale(low: nil, high: 10, values: [5]), 0...15)
        XCTAssertNil(BloodRange.scale(low: nil, high: nil, values: [5]))
        XCTAssertTrue(BloodRange.scale(low: 10, high: 20, values: [90])!.contains(90))
        XCTAssertTrue(BloodRange.nearEdge(r(19.5, 10, 20))); XCTAssertFalse(BloodRange.nearEdge(r(15, 10, 20))); XCTAssertFalse(BloodRange.nearEdge(r(21, 10, 20)))
        for (n, g) in [("Free Testosterone", BloodGroup.hormones), ("Hb A1c (mmol/mol)", .sugar), ("Transferrin Sat", .iron), ("Alanine Transferase", .liver), ("Haemoglobin (g/L)", .blood), ("estimated GFR", .kidney),
                       ("25 OH Vitamin D", .vitamins), ("Hs CRP", .inflammation), ("TPO Abs", .thyroid), ("HDL Cholesterol", .heart), ("LH", .hormones), ("DHEA-S", .hormones), ("Gamma GT", .liver), ("Salt", .other)] { XCTAssertEqual(BloodGroup.find(n).group, g, n) }
    }

    func testGymRemindersWaitForThreeDaysOffAndSkipRestDays() {
        // 10 June 2026 is a Wednesday.
        func first(_ sessions: [Date], _ recovery: Int?, weekly: Int = 3) -> Date? {
            Reminders.gym(sessions: sessions, last: sessions.max(), weekly: weekly, recoveryToday: recovery, now: at(10, 12)).first?.at
        }
        XCTAssertEqual(first([at(7, 18)], 80), at(10, 16, 30))
        XCTAssertEqual(first([at(7, 18)], 40), at(11, 16, 30))
        XCTAssertNotEqual(first([at(10, 9)], 80), at(10, 16, 30))
        XCTAssertNil(first([at(8, 9), at(9, 9), at(10, 9)], 80, weekly: 3))
    }

    func testLiftRatiosUseTheNearestWeighIn() {
        let e = LiftEntry(lift: "Row", date: at(10, 12), kg: 100, bodyKg: 90, bodyIsRough: true)
        let near = LiftMath.points([e], lift: "Row", weights: [WeighIn(day: at(8, 0), kg: 80)])[0]
        XCTAssertEqual(near.ratio!, 1.25, accuracy: 0.001); XCTAssertFalse(near.rough)
        let far = LiftMath.points([e], lift: "Row", weights: [WeighIn(day: at(25, 0), kg: 80)])[0]
        XCTAssertEqual(far.body, 90); XCTAssertTrue(far.rough)
        XCTAssertEqual(LiftMath.next(best: 160, body: 80).ratio, 2.25)
        XCTAssertEqual(LiftMath.next(best: 150, body: 80).kg, 160, accuracy: 0.001)
    }

    func testBatteryDaysLeftCountsFromTheLastCharge() throws {
        let t = Date()
        func e(_ h: Double, _ p: Int) -> BatteryLog.Entry { .init(at: t.addingTimeInterval(h * 3600), pct: p) }
        XCTAssertNil(BatteryLog.daysLeft([e(0, 100), e(2, 99)]))
        XCTAssertEqual(try XCTUnwrap(BatteryLog.daysLeft([e(-40, 20), e(0, 100), e(24, 80)])), 4, accuracy: 0.01)
    }
}
