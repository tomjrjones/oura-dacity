import XCTest
@testable import OuraApp

final class ScoresTests: XCTestCase {
    private func summary(nights: Int, lastHRV: Double = 50, lastRHR: Double = 52) -> Summary {
        Summary(nights: (0..<nights).map { i in
            var n = NightRow()
            n.wake_ymd = String(format: "2027-01-%02d", 20 - i)
            n.in_bed_h = 7.5
            n.hrv_ms = i == 0 ? lastHRV : 50; n.rhr = i == 0 ? lastRHR : 52
            return n
        })
    }

    func testNoRecoveryUntilThereIsABaseline() {
        XCTAssertNil(Recovery.estimate(summary(nights: 5), today: "2027-01-20"))
        XCTAssertNotNil(Recovery.estimate(summary(nights: 6), today: "2027-01-20"))
    }

    func testOldNightIsNeverShownAsToday() {
        XCTAssertNil(Recovery.estimate(summary(nights: 8), today: "2027-01-21"))
    }

    func testLowHRVLowersTheScoreAndIsNamed() throws {
        let normal = try XCTUnwrap(Recovery.estimate(summary(nights: 8), today: "2027-01-20"))
        let low = try XCTUnwrap(Recovery.estimate(summary(nights: 8, lastHRV: 40), today: "2027-01-20"))
        XCTAssertLessThan(low.score, normal.score)
        XCTAssertEqual(low.hrvPct, -20)
        XCTAssertTrue(low.reason.contains("HRV is 20% below"))
    }

    func testLiveRateIgnoresAMissedBeatAndGoesBlankWhenStale() {
        let now = Date()
        let beats = [62, 61, 31, 62, 63].enumerated().map { Beat(id: $0.offset, at: now.addingTimeInterval(Double($0.offset) - 5), bpm: $0.element) }
        XCTAssertEqual(LiveRate.smoothed(beats, now: now), 62)
        XCTAssertNil(LiveRate.smoothed(beats, now: now.addingTimeInterval(30)))
    }
}
