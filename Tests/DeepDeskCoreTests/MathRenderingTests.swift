import XCTest
@testable import DeepDeskCore

final class MathRenderingTests: XCTestCase {
    func testRelativityEquationsInOneAnswerKeepOriginalCopySources() {
        let energy = #"E=\gamma mc^2,\quad p=\gamma mv"#
        let relation = #"E^2=(pc)^2+(mc^2)^2"#
        let field = #"""
        G_{\mu\nu}+\Lambda g_{\mu\nu}
        =\frac{8\pi G_N}{c^4}T_{\mu\nu}
        """#
        let answer = #"能量和动量\[\#(energy)\]$$\#(relation)$$场方程\[\#(field)\]"#
        let formulas = AnswerBlock.parse(answer).compactMap { block -> (String, MathExpression)? in
            guard case let .formula(source, expression) = block.kind else { return nil }
            return (source, expression)
        }
        XCTAssertEqual(formulas.map { $0.0 }, [energy, relation, field])
        guard formulas.count == 3, case .row(let terms) = formulas[2].1 else {
            return XCTFail("Expected a typeset field equation")
        }
        XCTAssertTrue(formulas[0].1.linear.contains("γ"))
        XCTAssertTrue(formulas[1].1.linear.contains("E²"))
        XCTAssertTrue(formulas[2].1.linear.contains("Λ"))
        XCTAssertFalse(formulas[2].1.linear.contains("\\"))
        XCTAssertTrue(terms.contains { term in
            guard case let .fraction(top, bottom) = term else { return false }
            return top.linear.contains("π") && bottom.linear.contains("c⁴")
        })
        XCTAssertEqual(terms.filter { term in
            guard case let .script(index, false) = term else { return false }
            return index.linear == "μν"
        }.count, 3)
    }

    func testAdjacentUnknownCommandsKeepTheirArgumentsAndResumeParsing() {
        let unknown = #"\foo{a}\barfoo[opt]{b}{c}"#
        let source = #"\alpha+\left(\#(unknown)\right)+\sqrt{\omega}"#
        let answer = AnswerBlock.parse(#"$$\#(source)$$"#)
        guard case let .formula(original, expression) = answer.first?.kind else {
            return XCTFail("Expected a display equation")
        }
        XCTAssertEqual(original, source)
        XCTAssertTrue(expression.linear.contains(unknown))
        XCTAssertTrue(expression.linear.contains("α"))
        XCTAssertTrue(expression.linear.contains("√"))
        XCTAssertTrue(expression.linear.contains("ω"))
    }

    func testUnknownScriptsRemainInsideTheirFractionOperands() {
        let source = #"\frac{\nu_{\foo{a}}}{\Lambda^{\barfoo[opt]{b}{c}}}"#
        guard case let .fraction(top, bottom) = MathExpression(source) else {
            return XCTFail("Unknown scripts should not flatten the fraction")
        }
        XCTAssertTrue(top.linear.contains("ν"))
        XCTAssertTrue(top.linear.contains(#"\foo{a}"#))
        XCTAssertTrue(bottom.linear.contains("Λ"))
        XCTAssertTrue(bottom.linear.contains(#"\barfoo[opt]{b}{c}"#))
    }

    func testInlineAndTableMathRecoverLocallyWhileCodeStaysLiteral() throws {
        let source = #"\nu+\foo{a}+\Lambda"#
        let answer = #"""
        行内 \(\#(source)\)

        | 公式 | 代码 |
        | --- | --- |
        | $\#(source)$ | `$\#(source)$` |

        ```latex
        \[\#(source)\]
        ```
        """#
        let blocks = AnswerBlock.parse(answer)
        guard blocks.count == 3, case let .paragraph(body) = blocks[0].kind,
              case let .table(_, rows) = blocks[1].kind else { return XCTFail("Missing math or table") }
        let row = try XCTUnwrap(rows.last)
        let cell = try XCTUnwrap(row[0])
        for text in [body, cell] {
            let compact = String(text.characters.filter { !$0.isWhitespace })
            XCTAssertTrue(compact.contains(#"ν+\foo{a}+Λ"#))
        }
        XCTAssertEqual(String(try XCTUnwrap(row[1]).characters), "$" + source + "$")
        XCTAssertEqual(blocks[2].kind, .code(language: "latex", source: #"\[\#(source)\]"#))
    }
}
