import XCTest
@testable import DeepDeskCore

final class MathAlphabetTests: XCTestCase {
    func testLetterlikeSymbolsFillGapsInUnicodeAlphabets() {
        XCTAssertEqual(MathAlphabet.styled("ACHNPQRZz09", command: "mathbb"), "𝔸ℂℍℕℙℚℝℤ𝕫𝟘𝟡")
        for name in ["mathcal", "mathscr"] {
            XCTAssertEqual(MathAlphabet.styled("BEFHILMRego", command: name), "ℬℰℱℋℐℒℳℛℯℊℴ")
        }
        XCTAssertEqual(MathAlphabet.styled("CHIRZ", command: "mathfrak"), "ℭℌℑℜℨ")
        XCTAssertEqual(MathAlphabet.styled("hi", command: "mathit"), "ℎ𝑖")
        XCTAssertEqual(MathAlphabet.styled("Az09", command: "mathsf"), "𝖠𝗓𝟢𝟫")
        XCTAssertEqual(MathAlphabet.styled("Az09", command: "mathtt"), "𝙰𝚣𝟶𝟿")
    }

    func testGreekAndSymbolVariants() {
        XCTAssertEqual(MathAlphabet.styled("Λμν", command: "mathit"), "𝛬𝜇𝜈")
        XCTAssertEqual(MathAlphabet.styled("ΓγΠπ∑", command: "mathbb"), "ℾℽℿℼ⅀")
        XCTAssertEqual(MathAlphabet.styled("Λϴ∇αω∂ϵϑϰϕϱϖ", command: "mathbf"), "𝚲𝚹𝛁𝛂𝛚𝛛𝛜𝛝𝛞𝛟𝛠𝛡")
        for name in ["bm", "boldsymbol"] {
            XCTAssertEqual(MathAlphabet.styled("αβγΛν", command: name), "𝜶𝜷𝜸𝜦𝝂")
        }
    }

    func testPreservesUnstyledCharactersAndRejectsUnknownCommands() {
        XCTAssertEqual(MathAlphabet.styled("向量 x + y ∈ ℝ²，1️⃣", command: "mathbf"), "向量 𝐱 + 𝐲 ∈ ℝ²，1️⃣")
        XCTAssertEqual(MathAlphabet.styled("ℝ + 1", command: "mathcal"), "ℝ + 1")
        XCTAssertNil(MathAlphabet.styled("R", command: "notAnAlphabet"))
    }
}
