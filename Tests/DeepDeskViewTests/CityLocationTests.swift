import XCTest
@testable import DeepDeskCore
@testable import DeepDeskUI

@MainActor
private final class FakeCityLookup: CityLookup {
    var authorized = true
    var requests: [Bool] = []
    var cancelled = false
    var respond: ((CityResult) -> Void)?

    func locate(ask: Bool, completion: @escaping (CityResult) -> Void) {
        requests.append(ask)
        respond = completion
    }

    func cancel() { cancelled = true }
}

@MainActor
final class CityLocationTests: XCTestCase {
    private let suite = "CityLocationTests-" + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let instant = Date(timeIntervalSince1970: 1800000000)

    func testOffByDefaultAndOnlyOptInSurvivesRelaunch() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = FakeCityLookup()
        let sharing = CityLocation(defaults: defaults, now: { self.instant }, lookup: { source })
        sharing.refreshIfNeeded()
        XCTAssertFalse(sharing.enabled)
        XCTAssertTrue(source.requests.isEmpty)
        sharing.setEnabled(true)
        sharing.refreshIfNeeded()
        XCTAssertEqual(source.requests, [true])
        XCTAssertNil(sharing.city)
        source.respond?(.found("成都市", instant))
        XCTAssertEqual(sharing.city, "成都市")
        sharing.refreshIfNeeded()
        XCTAssertEqual(source.requests, [true])
        let next = FakeCityLookup()
        let reopened = CityLocation(defaults: defaults, now: { self.instant }, lookup: { next })
        XCTAssertTrue(reopened.enabled)
        XCTAssertNil(reopened.city)
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?.count, 1)
        reopened.refreshIfNeeded()
        XCTAssertEqual(next.requests, [false])
        next.respond?(.unavailable)
        XCTAssertNil(reopened.city)
    }

    func testPermissionRevocationAndLateResultCannotShareLocation() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = FakeCityLookup()
        let sharing = CityLocation(defaults: defaults, now: { self.instant }, lookup: { source })
        sharing.setEnabled(true)
        source.respond?(.found("上海市", instant))
        XCTAssertEqual(sharing.city, "上海市")
        source.authorized = false
        XCTAssertNil(sharing.city)
        source.respond?(.denied)
        XCTAssertFalse(sharing.enabled)
        XCTAssertTrue(source.cancelled)
        source.authorized = true
        source.respond?(.found("北京市", instant))
        XCTAssertNil(sharing.city)
    }

    func testSuspendingAndDisablingInvalidateInFlightLookups() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = FakeCityLookup()
        let second = FakeCityLookup()
        let sharing = CityLocation(defaults: defaults, now: { self.instant }, lookup: {
            first.cancelled ? second : first
        })
        sharing.setEnabled(true)
        sharing.suspend()
        XCTAssertTrue(first.cancelled)
        sharing.refreshIfNeeded()
        first.respond?(.found("北京市", instant))
        XCTAssertNil(sharing.city)
        second.respond?(.found("重庆市", instant))
        XCTAssertEqual(sharing.city, "重庆市")
        sharing.setEnabled(false)
        second.respond?(.found("重庆市", instant))
        XCTAssertNil(sharing.city)
        XCTAssertTrue(second.cancelled)
    }

    func testDoesNotUseExpiredOrFutureLocations() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = FakeCityLookup()
        var now = instant
        let sharing = CityLocation(defaults: defaults, now: { now }, lookup: { source })
        sharing.setEnabled(true)
        source.respond?(.found("新加坡", instant.addingTimeInterval(30)))
        XCTAssertNil(sharing.city)
        source.respond?(.found("新加坡", instant))
        XCTAssertEqual(sharing.city, "新加坡")
        now = instant.addingTimeInterval(900)
        XCTAssertNil(sharing.city)
    }

    func testCityIsRequestOnlyAndInvalidMetadataIsOmitted() async throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-19T17:14:00Z"))
        let time = RequestTime(date: date, timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let original = try JSONEncoder().encode(time)
        XCTAssertEqual(time.reminder(location: " 成都市 "), "2026-12-20,星期日,成都市,App,中文")
        XCTAssertEqual(time.reminder(location: "Paris, France"), "2026-12-20,星期日,Paris, France,App,中文")
        for invalid in ["  ", "示例\n城市", "x\u{0000}y", "x\u{2028}y", String(repeating: "市", count: 100)] {
            XCTAssertEqual(time.reminder(location: invalid), time.reminder)
        }
        XCTAssertEqual(time.reminder(location: nil), "2026-12-20,星期日,,App,中文")
        XCTAssertEqual(try JSONDecoder().decode(RequestTime.self, from: original), time)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(time), as: UTF8.self).contains("成都市"))
    }
}
