import XCTest
@testable import DeepDeskCore

final class AnswerBlockTests: XCTestCase {
    func testHeadingsListsAndQuotes() throws {
        let blocks = AnswerBlock.parse("""
        ## 风险摘要

        3. **材料**待核实
           - 本月流水
        4. 明细

        > 请核对原文。
        > 仅作整理。

        ---
        """)
        XCTAssertEqual(blocks.count, 6)
        XCTAssertEqual(blocks.first?.kind, .heading(level: 2, title: "风险摘要"))
        XCTAssertEqual(blocks.compactMap(\.marker), ["3.", "•", "4."])
        XCTAssertEqual(blocks.map(\.listDepth), [0, 1, 2, 1, 0, 0])
        let listItem = try XCTUnwrap(blocks.first { $0.marker == "3." })
        guard case .paragraph(let text) = listItem.kind else { return XCTFail() }
        XCTAssertTrue(text.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        let quote = try XCTUnwrap(blocks.first { $0.quoted })
        XCTAssertEqual(quote.kind, .paragraph("请核对原文。\n仅作整理。"))
        XCTAssertEqual(blocks.last?.kind, .divider)
        let label = AnswerBlock.parse("**风险：**需复核。\n`**风险：**`")
        guard case .paragraph(let body) = label.first?.kind else { return XCTFail() }
        XCTAssertEqual(String(body.characters), "风险：需复核。\n**风险：**")
        XCTAssertTrue(body.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    func testTableKeepsEmptyColumnsAndSeparatesAdjacentTables() throws {
        let blocks = AnswerBlock.parse("""
        | 项目 | 备注 | 金额 |
        | :--- | :---: | ---: |
        | 甲 | | **900** |
        | 乙 | 待定 | |

        | 日期 | 余额 |
        | --- | ---: |
        | 今天 | 10
        """)
        XCTAssertEqual(blocks.count, 2)
        guard case let .table(columns, rows) = blocks.first?.kind else { return XCTFail() }
        XCTAssertEqual(columns.map(\.alignment), [.left, .center, .right])
        XCTAssertEqual(rows.count, 3)
        XCTAssertNil(rows[1][1])
        let amount = try XCTUnwrap(rows[1][2])
        XCTAssertEqual(String(amount.characters), "900")
        XCTAssertTrue(amount.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        guard case let .table(_, last) = blocks.last?.kind else { return XCTFail() }
        XCTAssertEqual(last.last?[1], "10")
    }

    func testStreamingCodeAndIncompleteMarkdown() {
        XCTAssertTrue(AnswerBlock.parse("").isEmpty)
        let source = "let a = 3\n  print(\"**原文**\")"
        let open = "```swift\n" + source
        for text in [open, open + "\n```"] {
            XCTAssertEqual(AnswerBlock.parse(text).first?.kind, .code(language: "swift", source: source))
        }
        XCTAssertEqual(AnswerBlock.parse("请核对 **标").first?.kind, .paragraph("请核对 **标"))
    }

    func testDoesNotLoadImagesOrAllowNonWebLinks() {
        let input = """
        ![图](https://example.org/t.png) [文件](file:///tmp/test) [私有](app://open) \
        [脚本](javascript:alert(1)) [相对路径](/a) [资料](https://example.org/a) [外部](http://example.org/b)
        """
        guard case let .paragraph(content) = AnswerBlock.parse(input).first?.kind else { return XCTFail() }
        XCTAssertTrue(String(content.characters).contains("图 文件 私有 脚本 相对路径 资料 外部"))
        XCTAssertTrue(content.runs.allSatisfy { $0.imageURL == nil })
        XCTAssertEqual(content.runs.compactMap { $0.link?.absoluteString },
                       ["https://example.org/a", "http://example.org/b"])
    }
}
