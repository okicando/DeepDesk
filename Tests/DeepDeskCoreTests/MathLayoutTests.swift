import XCTest
@testable import DeepDeskCore

final class MathLayoutTests: XCTestCase {
    func testUnknownCommandsPreserveNestedEscapesAndSurroundingStructures() {
        let unknown = #"\unlisted*[key={x]}]{a{\foo}\}}{b}"#
        let source = #"\sqrt{x}+\#(unknown)+\frac{1}{2}"#
        XCTAssertEqual(MathExpression(source), .row([
            .root(.text("x")), .text("+" + unknown + "+"), .fraction(.text("1"), .text("2"))
        ]))
        XCTAssertEqual(MathExpression(#"\xi+\unknown +\Psi"#).linear, #"ξ+\unknown +Ψ"#)
        XCTAssertEqual(MathExpression(#"\pi+\frac{x}"#).linear, #"π+\frac{x}"#)
    }

    func testAlphabetsDecorationsAndLayoutStayScoped() {
        XCTAssertEqual(MathExpression(#"\mathbb{R}+\mathcal{L}+R"#).linear, "ℝ+ℒ+R")
        XCTAssertEqual(MathExpression(#"\mathbf{x_{\beta}}+x"#).linear, "𝐱_𝛃+x")
        XCTAssertEqual(MathExpression(#"\hat{x}+\vec{v}+\dot{y}"#).linear, "x\u{0302}+v\u{20D7}+y\u{0307}")
        XCTAssertEqual(MathExpression(#"\sqrt[3]{\bar{x}}"#),
                       .indexedRoot(index: .text("3"), radicand: .line(.text("x"), below: false)))
        XCTAssertEqual(MathExpression(#"\binom{n}{k}"#), .binomial(.text("n"), .text("k")))
        XCTAssertEqual(MathExpression(#"\overset{!}{=}"#), .stacked(base: .text("="), label: .text("!"), below: false))
    }

    func testMatrixAndCasesKeepUnknownCellsAndNestedFractions() {
        let matrix = #"\begin{bmatrix}\nu&\unknown{x}\\\frac{a}{b}&\Lambda\end{bmatrix}"#
        XCTAssertEqual(MathExpression(matrix), .grid([
            [.text("ν"), .text(#"\unknown{x}"#)], [.fraction(.text("a"), .text("b")), .text("Λ")]
        ], .bmatrix))
        let cases = #"\begin{cases}x&x\ge0\\-x&x<0\end{cases}"#
        XCTAssertEqual(MathExpression(cases), .grid([
            [.text("x"), .text("x≥0")], [.text("-x"), .text("x<0")]
        ], .cases))
        let aligned = #"\begin{aligned}f(x)&=\alpha\\&=\beta\end{aligned}"#
        XCTAssertEqual(MathExpression(aligned).linear, "f(x)=α; =β")
    }

    func testBareEnvironmentsAndMultilineBracketsWithoutChangingOrdinaryText() {
        let system = #"\begin{align*}a&=\mu\\b&=\nu\end{align*}"#
        let answer = system + "\n\n[\n\\Lambda+\\nu\n]"
        let blocks = AnswerBlock.parse(answer)
        XCTAssertEqual(blocks.map(\.kind), [
            .formula(source: system, expression: MathExpression(system)),
            .formula(source: #"\Lambda+\nu"#, expression: .text("Λ+ν"))
        ])
        XCTAssertEqual(AnswerBlock.parse("[\n待核实\n]").first?.kind, .paragraph("[\n待核实\n]"))
        XCTAssertEqual(MathExpression(#"a\not=b"#).linear, "a≠b")
        XCTAssertEqual(MathExpression(#"x\not\in S"#).linear, "x∉ S")
        XCTAssertEqual(MathExpression(#"a\equiv b\pmod{n}"#).linear, "a≡ b (mod n)")
    }

    func testIncompleteInputAndLimitsRemainSafe() {
        let source = #"\begin{pmatrix}\frac{a}{b}&\unknown{c}\\0&\sqrt[3]{x}\end{pmatrix}"#
        for n in 1...source.count {
            let fragment = String(source.prefix(n))
            XCTAssertFalse(MathExpression(fragment).linear.isEmpty, fragment)
        }
        for input in [String(repeating: #"\sqrt{"#, count: 18) + "x" + String(repeating: "}", count: 18),
                      String(repeating: #"\alpha"#, count: 300), String(repeating: "x", count: 4097)] {
            XCTAssertEqual(MathExpression(input), .text(input))
        }
    }
}
