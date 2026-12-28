import XCTest
@testable import DeepDeskCore

final class DeepSeekPricingPeriodTests: XCTestCase {
    private func period(_ timestamp: String) throws -> DeepSeekPricingPeriod {
        .at(try XCTUnwrap(ISO8601DateFormatter().date(from: timestamp)))
    }

    func testBothPeakWindowsAreStartInclusiveAndEndExclusive() throws {
        let cases: [(String, DeepSeekPricingPeriod)] = [
            ("08:59:59", .offPeak), ("09:00:00", .peak),
            ("11:59:59", .peak), ("12:00:00", .offPeak),
            ("13:59:59", .offPeak), ("14:00:00", .peak),
            ("17:59:59", .peak), ("18:00:00", .offPeak)
        ]
        for (time, expected) in cases {
            XCTAssertEqual(try period("2026-12-28T\(time)+08:00"), expected, time)
        }
    }

    func testWeekdayAndHourAreBothEvaluatedInBeijing() throws {
        // Sunday in California, Monday morning in Beijing.
        XCTAssertEqual(try period("2026-12-27T17:30:00-08:00"), .peak)
        XCTAssertEqual(try period("2026-12-28T01:30:00Z"), .peak)
        XCTAssertEqual(try period("2026-12-25T17:30:00-08:00"), .offPeak)
        XCTAssertEqual(try period("2026-12-28T23:06:30+08:00"), .offPeak)
    }

    func testPublishedHolidaysAndMakeupWeekendsAreOffPeak() throws {
        for day in ["2026-02-23", "2026-05-09", "2026-10-07", "2027-01-01",
                    "2027-02-05", "2027-02-14", "2027-06-09", "2027-09-15"] {
            XCTAssertEqual(try period("\(day)T10:00:00+08:00"), .offPeak, day)
        }
        for day in ["2026-02-24", "2026-10-08", "2027-02-15", "2027-06-10"] {
            XCTAssertEqual(try period("\(day)T10:00:00+08:00"), .peak, day)
        }
    }
}
