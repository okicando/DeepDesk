import XCTest
@testable import DeepDeskCore

final class RedactionTests: XCTestCase {
    func testKeepsContextAndUsesPerTypeNumbers() {
        let input = """
        📄 张某 <a+case@example.org> 和李某 <b@example.org>。
        联系 +86 138-0000-0000 或 13900000000，紧急联系 13800000000。转 A+case@EXAMPLE.ORG。
        """
        let result = Redaction(input)
        XCTAssertEqual(result.count, 6)
        XCTAssertEqual(result.text, """
        📄 张某 <[邮箱1]> 和李某 <[邮箱2]>。
        联系 [手机号1] 或 [手机号2]，紧急联系 [手机号1]。转 [邮箱1]。
        """)
    }

    func testPrioritizesIdentityOverCardAndPhoneOverlaps() {
        let result = Redaction("证件11010119900101123x、110101 19900101 123X、110101199001011234；13800000000@example.org")
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result.text, "证件[身份证号1]、[身份证号1]、[身份证号2]；[邮箱1]")
    }

    func testMatchesCardLengthsAndFormatting() {
        let result = Redaction("卡A：6222 1234 5678 9012，卡B：6222-9999-8888-7777-666。卡A：6222123456789012")
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.text, "卡A：[银行卡号1]，卡B：[银行卡号2]。卡A：[银行卡号1]")
    }

    func testSkipsDatesAmountsAndLongerNumbers() {
        let input = """
        2026-10-31，20261219，2023 2024 2025 2026。
        123,456,789.00、¥13800000000、￥ 13900000000、13800000000元、13800000000.00、0.13800000000。
        发票号 12345678901234567890，座机 010-12345678。
        """
        XCTAssertEqual(Redaction(input).text, input)
        XCTAssertEqual(Redaction(input).count, 0)
        XCTAssertEqual(Redaction("").text, "")
    }

    func testNewInvocationStartsFresh() {
        XCTAssertEqual(Redaction("138 0000 0000，139 0000 0000").text, "[手机号1]，[手机号2]")
        XCTAssertEqual(Redaction("13900000000").text, "[手机号1]")
        XCTAssertEqual(Redaction("[手机号1]").count, 0)
    }
}
