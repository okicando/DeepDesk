import XCTest
@testable import DeepDeskCore

final class ReplyBufferTests: XCTestCase {
    private let model = "deepseek-flash"

    func testLiveTransitionsAndElapsedTimeStopAtFirstAnswer() {
        let start = ContinuousClock.now
        var buffer = ReplyBuffer(turn: Turn(question: "问题", model: model, thinking: true), started: start)
        XCTAssertTrue(buffer.receive(.reasoning("第一段")))
        XCTAssertFalse(buffer.receive(.reasoning("…")))
        XCTAssertNil(buffer.turn.thinkingSeconds)
        XCTAssertTrue(buffer.receive(.text("答"), now: start + .milliseconds(2760)))
        buffer.receive(.text("案"), now: start + .seconds(10))
        buffer.receive(.finished("stop"), now: start + .seconds(15))
        XCTAssertEqual(buffer.turn.thinkingSeconds, 2)
        XCTAssertEqual(buffer.turn.reasoning, "第一段…")
        XCTAssertEqual(buffer.turn.answer, "答案")
        XCTAssertNil(buffer.turn.notice)
    }

    func testParallelProgressMatchesStepsAndNeverReplaysIncompleteToolMetadata() throws {
        var turn = Turn(question: "问题", model: model, thinking: true, web: .smart)
        var buffer = ReplyBuffer(turn: turn)
        let active = (0..<2).map {
            WebCall(index: $0, id: "call-\($0)", type: "deepseek_web_search", kind: "deep_search",
                    action: WebAction(type: "open_page", url: "https://example.org/\($0)"))
        }
        buffer.receive(.reasoning("检查资料。"))
        buffer.receive(.web(.init(type: "step_reasoning_done", step: 0)))
        for call in active {
            buffer.receive(.web(.init(type: "call_started", step: 0, call: call)))
        }
        for var call in active.reversed() {
            call.status = "completed"
            buffer.receive(.web(.init(type: "call_completed", step: 0, call: call)))
        }
        buffer.receive(.reasoning("再查询。"))
        buffer.receive(.web(.init(type: "step_reasoning_done", step: 1)))
        buffer.receive(.web(.init(type: "call_started", step: 1, call: active[0])))
        XCTAssertEqual(buffer.turn.webSteps.map(\.reasoningContent), ["检查资料。", "再查询。"])
        XCTAssertEqual(buffer.turn.webSteps[0].calls.map(\.index), [0, 1])
        XCTAssertEqual(buffer.turn.webSteps[0].calls.map(\.status), ["completed", "completed"])
        buffer.interrupt("已停止生成。")
        turn = buffer.turn
        XCTAssertEqual(turn.webSteps[1].calls.first?.status, "interrupted")
        XCTAssertNil(turn.hasFinalWebSteps)
        var chat = Conversation(id: UUID(), question: turn.question)
        chat.turns = [turn]
        let messages = chat.context(asking: "下一条")
        XCTAssertEqual(messages.map(\.role), [.system, .latestReminder, .user])
        XCTAssertTrue(messages.allSatisfy { $0.serverToolCalls == nil })
    }

    func testFilteredReplyRemovesReasoningAndAnnotations() {
        var buffer = ReplyBuffer(turn: Turn(question: "问题", model: model, thinking: true, web: .smart))
        buffer.receive(.reasoning("核实。"))
        buffer.receive(.webResult(steps: [.init(index: 0, reasoningContent: "核实。")], citations: []))
        buffer.receive(.finished("content_filter"))
        XCTAssertTrue(buffer.turn.reasoning.isEmpty)
        XCTAssertTrue(buffer.turn.webSteps.compactMap(\.reasoningContent).isEmpty)
        XCTAssertTrue(buffer.turn.webCitations.isEmpty)
        XCTAssertNotNil(buffer.turn.notice)
    }

    func testArchiveBeforeWebToolsStillOpensWithNoInventedTimingOrSources() throws {
        let json = #"""
        {"id":"60585CB4-28F6-4819-9E69-DEC0192C2852","question":"旧记录","model":"deepseek-flash","thinking":true,"answer":"回答","reasoning":"旧过程","usage":{"promptTokens":12,"completionTokens":3,"totalTokens":15}}
        """#
        let turn = try JSONDecoder().decode(Turn.self, from: Data(json.utf8))
        XCTAssertEqual(turn.reasoning, "旧过程")
        XCTAssertNil(turn.thinkingSeconds)
        XCTAssertNil(turn.requestTime)
        XCTAssertEqual(turn.webMode, .off)
        XCTAssertTrue(turn.webReferences.isEmpty)
        XCTAssertNil(turn.usage?.serverToolUse)
        var chat = Conversation(id: UUID(), question: turn.question)
        chat.turns = [turn]
        let messages = chat.context(asking: "今天的日期")
        XCTAssertEqual(messages.map(\.role), [.system, .user, .assistant, .latestReminder, .user])
        XCTAssertEqual(messages.filter { $0.role == .assistant }, [.init(role: .assistant, content: "回答")])
    }
}
