import XCTest
@testable import DeepDeskUI

final class CostFormatTests: XCTestCase {
    func testCNYKeepsSmallChargesAndDropsInsignificantZeros() {
        XCTAssertEqual(CostFormat.cny(Decimal(2) / 100_000_000), "0.00000002 CNY")
        XCTAssertEqual(CostFormat.cny(Decimal(101634) / 10_000_000), "0.0101634 CNY")
        XCTAssertEqual(CostFormat.cny(Decimal(45) / 10), "4.5 CNY")
        XCTAssertEqual(CostFormat.cny(0), "0 CNY")
    }
}
