import XCTest
@testable import DeepDeskCore

final class MathTests: XCTestCase {
    func testConsecutiveEquationStepsKeepSeparateSources() {
        let steps = ["x+7=19", "x=19-7=12"]
        for (open, close) in [("[", "]"), (#"\["#, #"\]"#)] {
            let answer = steps.map { "\(open)\n\($0)\n\(close)" }.joined(separator: "\n")
            let blocks = AnswerBlock.parse(answer)
            XCTAssertEqual(blocks.map(\.kind), steps.map { .formula(source: $0, expression: .text($0)) })
        }
    }

    func testDisplaysWithoutBracketLines() {
        let formula = #"\text{增长率} = \frac{A-B}{B} \times 100\%"#
        for (start, end) in [(#"\["#, #"\]"#), ("$$", "$$"), ("[", "]")] {
            let raw = "开始\n\(start)\n\(formula)\n\(end)\n说明"
            let result = AnswerBlock.parse(raw).map(\.kind)
            XCTAssertEqual(result, [.paragraph("开始"), .formula(source: formula, expression: MathExpression(formula)), .paragraph("说明")])
        }
        XCTAssertEqual(MathExpression(formula).linear, "增长率 = (A-B) / B × 100%")
    }

    func testPlainBracketFinancialEquationWithChineseLabels() {
        let expression = "毛利率 = (营业收入 - 营业成本) / 营业收入"
        let raw = "[\n\(expression)\n]"
        XCTAssertEqual(AnswerBlock.parse(raw).map(\.kind),
                       [.formula(source: expression, expression: .text(expression))])
    }

    func testDisplayInParagraphAndAdjacentText() {
        let result = AnswerBlock.parse(#"先算\[x^2\]再算$$\sqrt{y}$$即可。"#)
        XCTAssertEqual(result.map(\.kind), [
            .paragraph("先算"), .formula(source: "x^2", expression: .row([.text("x"), .script(.text("2"), upper: true)])),
            .paragraph("再算"), .formula(source: #"\sqrt{y}"#, expression: .root(.text("y"))), .paragraph("即可。")
        ])
    }

    func testInlineTextAndCurrency() {
        let result = AnswerBlock.parse(#"从 $12.50 涨到 $23.40。由 \(x_1^2\) 和 $y^{3}$，得 \(\frac{a+b}{c}\)。"#)
        XCTAssertEqual(result.first?.kind, .paragraph("从 $12.50 涨到 $23.40。由 x₁² 和 y³，得 (a+b) / c。"))
        for raw in ["总额 $12,000 至 $15,000", "$100-$200", "[$100] 与 [$200]", "首款 $2.00，尾款 $2.50", "请保留 [材料] 和 [1]"] {
            XCTAssertEqual(AnswerBlock.parse(raw).first?.kind, .paragraph(AttributedString(raw)))
        }
    }

    func testNestedFinanceFormulaKeepsFloorAndCapTogether() {
        let source = #"\sum_{i=1}^{n}\frac{CF_i}{(1+r)^i}"#
        let parsed = MathExpression(source)
        guard case .row(let terms) = parsed, terms.count == 3 else { return XCTFail("Missing terms") }
        XCTAssertEqual(terms[1], .scripts(lower: .text("i=1"), upper: .text("n")))
        guard case .fraction(let top, _) = terms[2] else { return XCTFail("Missing fraction") }
        XCTAssertEqual(top.linear, "CFᵢ")
        let unsupported = "\\begin{cases}\na+b\n\\end{cases}"
        XCTAssertEqual(MathExpression(unsupported), .text(unsupported))
    }

    func testInlineTableLinkAndCodeAreSafe() {
        let raw = #"""
        | 公式 | 链接 |
        | --- | --- |
        | $x_1$ | [原文](https://example.org/$a$/) |

        `\(x^2\)` 与 \(y^2\)

        ```latex
        \[
        x
        \]
        ```
        """#
        let result = AnswerBlock.parse(raw)
        guard result.count == 3, case .table(_, let rows) = result[0].kind,
              case .paragraph(let middle) = result[1].kind else { return XCTFail("\(result)") }
        XCTAssertEqual(rows[1][0], "x₁")
        XCTAssertEqual(rows[1][1]?.runs.first?.link?.absoluteString, "https://example.org/$a$/")
        XCTAssertEqual(String(middle.characters), #"\(x^2\) 与 y²"#)
        XCTAssertEqual(result[2].kind, .code(language: "latex", source: "\\[\nx\n\\]"))
    }

    func testPartialAndUnsupportedInputDoNotLoseContent() {
        let source = #"先求 \[\frac{a+b}{c}\] 后求 $x^2$"#
        for n in 1...source.count {
            let result = AnswerBlock.parse(String(source.prefix(n)))
            XCTAssertFalse(result.isEmpty)
        }
        for invalid in [#"\frac{1}"#, #"\newcommand{\foo}{1}"#, String(repeating: "{", count: 200)] {
            XCTAssertEqual(MathExpression(invalid), .text(invalid))
        }
        for raw in ["[\n待核实\n]", "[\n1, 2, 3\n]", #"[材料]"#] {
            XCTAssertEqual(AnswerBlock.parse(raw).first?.kind, .paragraph(AttributedString(raw)))
        }
    }
}
