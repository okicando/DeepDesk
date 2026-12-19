import XCTest
@testable import DeepDeskCore
@testable import DeepDeskUI

final class ThinkingViewTests: XCTestCase {
    private var turn = Turn(question: "核对报告", model: "deepseek-flash", thinking: true)

    private func panel(_ disclosure: ThinkingTimeline.Disclosure = .automatic, pending: Bool = true) -> ThinkingTimeline {
        ThinkingTimeline(turn: turn, pending: pending, disclosure: disclosure)
    }

    func testPreviewFollowsStreamUntilFirstAnswerUnlessManuallyChanged() {
        XCTAssertTrue(panel().visible)
        XCTAssertFalse(panel().hasDetails)
        turn.reasoning = "核对季度和金额。"
        XCTAssertTrue(panel().expanded)
        XCTAssertTrue(panel().preview)
        XCTAssertEqual(panel().title, "正在思考")
        XCTAssertFalse(panel(.collapsed).expanded)
        turn.thinkingSeconds = 3
        turn.answer = "金额"
        XCTAssertFalse(panel().expanded)
        XCTAssertEqual(panel().title, "已思考（用时 3 秒）")
        XCTAssertTrue(panel(.expanded).expanded)
        XCTAssertFalse(panel(pending: false).expanded)
        turn.thinkingSeconds = nil
        XCTAssertEqual(panel(pending: false).title, "已思考")
    }

    func testInterruptedAndOrdinaryTurnsNeverShowCompletedThinking() {
        turn.reasoning = "未完成"
        XCTAssertEqual(panel(pending: false).title, "思考已中断")
        XCTAssertTrue(panel(.expanded, pending: false).expanded)
        turn = Turn(question: "普通对话", model: turn.model, thinking: false)
        XCTAssertFalse(panel().visible)
        turn.answer = "你好"
        XCTAssertFalse(panel(pending: false).visible)
        let failure = WebCall(index: 0, id: "a", type: "deepseek_read_url", kind: "read_link",
                              action: WebAction(type: "read_link"), status: "failed",
                              error: WebToolError(code: "url_not_allowed"))
        turn.webSteps = [WebStep(index: 0, calls: [failure])]
        XCTAssertEqual(panel(pending: false).title, "联网失败")
        XCTAssertEqual(ThinkingView.toolCaption([failure], live: false), "不允许读取该链接")
    }

    func testSearchAndParallelPagesStayBetweenTheirOwnReasoningSegments() throws {
        let first = "核查原文📄"
        let second = "比对第二份材料。"
        let last = "汇总结果。"
        var search = WebCall(index: 0, id: "a", type: "deepseek_web_search", kind: "deep_search",
                             action: WebAction(type: "search", queries: ["年报", "季报"]))
        turn.reasoning = first
        turn.webSteps = [WebStep(index: 0, reasoningContent: first, calls: [search])]
        XCTAssertEqual(panel().title, "正在搜索")
        XCTAssertEqual(ThinkingView.toolCaption([search], live: true), "搜索 年报、季报")
        search.status = "completed"
        turn.webSteps[0].calls = [search]
        XCTAssertEqual(panel().title, "正在思考")
        let pages = (0..<3).map {
            WebCall(index: $0, id: "p\($0)", type: "deepseek_web_search", kind: "deep_search",
                    action: WebAction(type: "open_page", url: "https://example.org/\($0)"))
        }
        turn.reasoning += second
        turn.webSteps.append(WebStep(index: 1, reasoningContent: second, calls: pages))
        XCTAssertEqual(panel().title, "正在浏览网页")
        for index in pages.indices { turn.webSteps[1].calls[index].status = "completed" }
        turn.reasoning += last
        let rows = panel().rows
        guard rows.count == 5,
              case .thought(let a) = rows[0], case .tools(let b) = rows[1],
              case .thought(let c) = rows[2], case .tools(let d) = rows[3],
              case .thought(let e) = rows[4] else { return XCTFail("Unexpected timeline order") }
        XCTAssertEqual([a, c, e], [first, second, last])
        XCTAssertEqual(b, [search])
        XCTAssertEqual(ThinkingView.toolCaption(d, live: true), "已浏览 3 个页面")
    }

    func testAutomaticPreviewUsesOnlyTheTailButExpansionKeepsAllText() {
        turn.reasoning = String(repeating: "核对🧑🏽‍💼", count: 1000) + "最后一句。"
        guard case .thought(let preview) = panel().rows.last,
              case .thought(let full) = panel(.expanded).rows.last else { return XCTFail("Missing thought") }
        XCTAssertEqual(preview, String(turn.reasoning.suffix(320)))
        XCTAssertEqual(full, turn.reasoning)
    }

    func testCompletedSearchKeepsQueriesAndCountsOnlyDistinctUsableURLs() throws {
        let source = WebSource(url: "https://example.org/old")
        var call = WebCall(index: 0, id: "s", type: "deepseek_web_search", kind: "search",
                           action: WebAction(type: "search", queries: ["今日黄历", "  ", "北京时间"]),
                           sources: [source, source, WebSource(url: "file:///invalid")])
        XCTAssertNil(ThinkingView.searchDetail([call], live: true))
        call.status = "completed"
        turn.webSteps = [.init(index: 0, calls: [call])]
        turn = try JSONDecoder().decode(Turn.self, from: JSONEncoder().encode(turn))
        guard case let .tools(calls) = panel(.expanded, pending: false).rows.first else { return XCTFail() }
        XCTAssertEqual(ThinkingView.toolCaption(calls, live: false), "搜索到 1 个网页")
        XCTAssertEqual(ThinkingView.searchDetail(calls, live: false), "搜索词  今日黄历、北京时间")
    }

    func testFailedAndEmptySearchRetainQueryAndRepeatedPagesCountOnce() {
        var search = WebCall(index: 0, id: "s", type: "deepseek_web_search", kind: "search",
                             action: WebAction(type: "search", queries: ["今天日期"]), status: "completed", sources: [])
        XCTAssertEqual(ThinkingView.toolCaption([search], live: false), "未搜到网页")
        XCTAssertEqual(ThinkingView.searchDetail([search], live: false), "搜索词  今天日期")
        search.status = "failed"
        XCTAssertEqual(ThinkingView.toolCaption([search], live: false), "搜索失败")
        XCTAssertEqual(ThinkingView.searchDetail([search], live: false), "搜索词  今天日期")
        let pages = (0..<2).map { index in
            WebCall(index: index, id: "p\(index)", type: "deepseek_web_search", kind: "deep_search",
                    action: WebAction(type: "open_page", url: "https://example.org/"), status: "completed")
        }
        XCTAssertEqual(ThinkingView.toolCaption(pages, live: false), "已浏览 1 个页面")
        XCTAssertNil(ThinkingView.searchDetail(pages, live: false))
    }
}
