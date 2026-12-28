import XCTest
@testable import DeepDeskCore

final class TokenCostTests: XCTestCase {
    private func turn(model: String = "deepseek-flash", instant: String = "2026-12-28T23:06:30+08:00",
                      hit: Int? = 5120, miss: Int? = 7725, output: Int = 584) throws -> Turn {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: instant))
        let time = RequestTime(date: date, timeZone: .gmt)
        var turn = Turn(question: "请核对", model: model, thinking: true, requestTime: time)
        turn.usage = DeepSeekUsage(promptTokens: 12845, completionTokens: output, totalTokens: 12845 + output,
                                   promptCacheHitTokens: hit, promptCacheMissTokens: miss)
        return turn
    }

    func testFlashOffPeakBreakdownPreservesSubCentPrecision() throws {
        let cost = try XCTUnwrap(turn().estimatedCost)
        XCTAssertEqual(cost.period, .offPeak)
        XCTAssertEqual(cost.cacheHit.tokens, 5120)
        XCTAssertEqual(cost.cacheMiss.tokens, 7725)
        XCTAssertEqual(cost.output.tokens, 584)
        XCTAssertEqual(cost.cacheHit.pricePerMillion, Decimal(2) / 100)
        XCTAssertEqual(cost.cacheMiss.pricePerMillion, 1)
        XCTAssertEqual(cost.output.pricePerMillion, 4)
        XCTAssertEqual(cost.cacheHit.amount, Decimal(1024) / 10_000_000)
        XCTAssertEqual(cost.cacheMiss.amount, Decimal(7725) / 1_000_000)
        XCTAssertEqual(cost.output.amount, Decimal(2336) / 1_000_000)
        XCTAssertEqual(cost.total, Decimal(101634) / 10_000_000)
    }

    func testArchivedTurnsKeepTheirOwnModelAndBeijingPricingPeriod() throws {
        // The device is on UTC. 02:00 UTC is 10:00 in Beijing on this Monday.
        let peak = "2026-12-28T02:00:00Z"
        let turns = try [
            turn(model: "deepseek-v4-pro"),
            turn(model: "deepseek-v4-pro", instant: peak),
            turn(instant: peak)
        ]
        let restored = try JSONDecoder().decode([Turn].self, from: JSONEncoder().encode(turns))
        let costs = try restored.map { try XCTUnwrap($0.estimatedCost) }
        XCTAssertEqual(costs.map(\.period), [.offPeak, .peak, .peak])
        XCTAssertEqual(costs.map(\.cacheHit.pricePerMillion), [Decimal(15) / 100, Decimal(30) / 100, Decimal(4) / 100])
        XCTAssertEqual(costs.map(\.cacheMiss.pricePerMillion), [Decimal(45) / 10, 9, 2])
        XCTAssertEqual(costs.map(\.output.pricePerMillion), [Decimal(135) / 10, 27, 8])
        XCTAssertEqual(costs[0].total, Decimal(434145) / 10_000_000)
        XCTAssertEqual(costs[1].total, costs[0].total * 2)
        XCTAssertEqual(costs[2].total, Decimal(203268) / 10_000_000)
    }

    func testOnlyOneMissingCacheCountCanBeRecoveredFromPromptTotal() throws {
        for item in try [turn(hit: nil), turn(miss: nil)] {
            let cost = try XCTUnwrap(item.estimatedCost)
            XCTAssertEqual(cost.cacheHit.tokens, 5120)
            XCTAssertEqual(cost.cacheMiss.tokens, 7725)
            XCTAssertEqual(cost.total, Decimal(101634) / 10_000_000)
        }
        let uncached = try XCTUnwrap(turn(hit: 0, miss: nil).estimatedCost)
        XCTAssertEqual(uncached.cacheHit.amount, 0)
        XCTAssertEqual(uncached.cacheMiss.tokens, 12845)
        XCTAssertNil(try turn(hit: nil, miss: nil).estimatedCost)
        var emptyPrompt = try turn()
        emptyPrompt.usage = DeepSeekUsage(promptTokens: 0, completionTokens: 1, totalTokens: 1)
        XCTAssertEqual(emptyPrompt.estimatedCost?.total, Decimal(4) / 1_000_000)
    }

    func testInvalidOrIncompleteUsageDoesNotProduceAnEstimate() throws {
        XCTAssertNil(try turn(hit: 5121).estimatedCost)
        XCTAssertNil(try turn(hit: -1, miss: 12846).estimatedCost)
        XCTAssertNil(try turn(hit: 12846, miss: -1).estimatedCost)
        XCTAssertNil(try turn(hit: 12846, miss: nil).estimatedCost)
        XCTAssertNil(try turn(output: -1).estimatedCost)
        XCTAssertNil(try turn(model: "unknown").estimatedCost)
        var legacy = Turn(question: "旧对话", model: "deepseek-flash", thinking: false)
        legacy.usage = try turn().usage
        XCTAssertNil(legacy.estimatedCost)
        var noUsage = try turn()
        noUsage.usage = nil
        XCTAssertNil(noUsage.estimatedCost)
        var inconsistent = try turn()
        inconsistent.usage = DeepSeekUsage(promptTokens: 8, completionTokens: 1, totalTokens: 10,
                                          promptCacheHitTokens: 8, promptCacheMissTokens: 0)
        XCTAssertNil(inconsistent.estimatedCost)
    }
}
