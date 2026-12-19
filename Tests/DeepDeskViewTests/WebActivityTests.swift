import XCTest
@testable import DeepDeskCore
@testable import DeepDeskUI

final class WebActivityTests: XCTestCase {
    private func success(_ mode: WebMode) -> Turn {
        var turn = Turn(question: "今天的日期", model: "deepseek-flash", thinking: false, web: mode)
        turn.answer = "回答"
        turn.finish("stop")
        return turn
    }

    func testEvidenceIsPerTurnAndDistinctFromModeOrPreviousCitations() {
        XCTAssertNil(WebActivity.summary(for: success(.off)))
        XCTAssertEqual(WebActivity.summary(for: success(.readLinks)), "只读链接 · 本轮无读取记录")
        var turn = success(.smart)
        XCTAssertEqual(WebActivity.summary(for: turn), "智能搜索 · 本轮无搜索记录")
        turn.webCitations = [.init(url: "https://example.com/a", startIndex: 0, endIndex: 1)]
        XCTAssertEqual(WebActivity.summary(for: turn), "智能搜索 · 本轮无搜索记录")
        turn.notice = "已停止生成。"
        XCTAssertNil(WebActivity.summary(for: turn))
    }

    func testReportedToolUsageIsEvidenceEvenWithoutStepsOrCitations() {
        var turn = success(.smart)
        turn.usage = .init(promptTokens: 1, completionTokens: 1, totalTokens: 2,
                           serverToolUse: .init(toolSearch: 1, toolFetch: 2))
        XCTAssertEqual(WebActivity.summary(for: turn), "搜索 1 次 · 网页读取 2 次")
        turn.usage = .init(promptTokens: 1, completionTokens: 1, totalTokens: 2, serverToolUse: .init())
        XCTAssertEqual(WebActivity.summary(for: turn), "智能搜索 · 本轮无搜索记录")
    }

    func testFailedAndEmptySearchAreNeverCalledUnrecorded() {
        var turn = success(.smart)
        let call = WebCall(index: 0, id: "a", type: "deepseek_web_search", kind: "search",
                           action: .init(type: "search", queries: ["时间"]), status: "failed")
        turn.webSteps = [.init(index: 0, calls: [call])]
        XCTAssertNil(WebActivity.summary(for: turn))
        turn.reasoning = "正在核实"
        XCTAssertEqual(WebActivity.summary(for: turn), "联网失败")
        turn.webSteps[0].calls[0].status = "completed"
        XCTAssertNil(WebActivity.summary(for: turn))
    }

    func testTotalLinksAreNotCountedAsCitedLinks() {
        var turn = success(.smart)
        let urls = ["https://example.org/a","https://example.org/a","https://example.org/b"]
        let call = WebCall(index: 0, id: "s", type: "deepseek_web_search", kind: "search",
                           action: .init(type: "search"), status: "completed", sources: urls.map { .init(url: $0) })
        turn.webSteps = [.init(index: 0, calls: [call])]
        XCTAssertEqual(WebActivity.sourcesLabel(turn.webReferences), "网页 2 · 未引用")
        turn.webCitations = [.init(url: urls[0], startIndex: 0, endIndex: 1)]
        XCTAssertEqual(WebActivity.sourcesLabel(turn.webReferences), "网页 2 · 引用 1")
    }
}
