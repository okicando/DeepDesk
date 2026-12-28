#if os(macOS)
import AppKit
import DeepDeskCore
import SwiftUI
import XCTest
@testable import DeepDeskUI

final class AnswerTableTests: XCTestCase {
    @MainActor
    func testEachWrappedRowContributesItsFullHeight() async throws {
        func table(_ first: String, _ second: String) throws -> some View {
            let blocks = AnswerBlock.parse("""
            | 待确认事项 | 请具体提供或回答 | 用途 |
            | :--- | :---: | ---: |
            | 我方签约立场 | \(first) | 角色 |
            | 适用法域与争议解决 | \(second) | 地点 |
            | 合同完整文本 | 正文 | 审阅 |
            """)
            guard case let .table(columns, rows) = try XCTUnwrap(blocks.first).kind else {
                throw NSError(domain: "Expected a Markdown table", code: 1)
            }
            let view = AnswerTable(columns: columns, rows: rows)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(4)
                .frame(width: 390)
            return view
        }

        let long = String(repeating: "请提供合同签约主体和交易角色，例如服务方、许可方、出租方或承租方。", count: 4)
        // Reuse the host: streamed text can change without adding rows or columns.
        let host = NSHostingView(rootView: try table("甲", "乙"))
        let short = host.fittingSize.height
        host.rootView = try table(long, "乙")
        let one = host.fittingSize.height
        host.rootView = try table(long, long)
        let both = host.fittingSize.height
        XCTAssertGreaterThan(one, short)
        XCTAssertGreaterThan(both, one)
        host.rootView = try table("甲", "乙")
        XCTAssertEqual(host.fittingSize.height, short, accuracy: 1)
    }
}
#endif
