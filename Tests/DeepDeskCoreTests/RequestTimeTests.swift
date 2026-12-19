import XCTest
@testable import DeepDeskCore

final class RequestTimeTests: XCTestCase {
    private func sample(_ utc: String, _ zone: String) throws -> RequestTime {
        RequestTime(date: try XCTUnwrap(ISO8601DateFormatter().date(from: utc)),
                    timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
    }

    func testSameInstantHasDistinctLocalAndBeijingDaysAndNoLocation() throws {
        let instant = try sample("2026-12-19T17:14:00Z", "America/Los_Angeles")
        XCTAssertEqual(instant.localTimestamp, "2026-12-19 09:14:00")
        XCTAssertEqual(instant.offset, "UTC-08:00")
        XCTAssertEqual(instant.beijingTimestamp, "2026-12-20 01:14:00")
        XCTAssertEqual(instant.reminder, "2026-12-19,星期六,,App,中文")
        let restored = try JSONDecoder().decode(RequestTime.self, from: JSONEncoder().encode(instant))
        XCTAssertEqual(restored, instant)
        XCTAssertEqual(restored.reminder, instant.reminder)
        let prompt = restored.instruction(for: "请联网查询现在的北京时间，包括日期和时间", web: .smart)
        XCTAssertTrue(prompt.contains(instant.beijingTimestamp))
        XCTAssertFalse(prompt.contains("Los_Angeles"))
    }

    func testFractionalZoneAndCalendarYearNotWeekYear() throws {
        let kathmandu = try sample("2024-12-30T18:30:00Z", "Asia/Kathmandu")
        XCTAssertEqual(kathmandu.localTimestamp, "2024-12-31 00:15:00")
        XCTAssertEqual(kathmandu.offset, "UTC+05:45")
        XCTAssertEqual(kathmandu.reminder, "2024-12-31,星期二,,App,中文")
        let utc = try sample("2025-01-01T00:00:00Z", "UTC")
        XCTAssertEqual(utc.offset, "UTC+00:00")
        XCTAssertEqual(utc.reminder, "2025-01-01,星期三,,App,中文")
    }

    func testDSTOffsetIsFrozenAtTheTimeOfEachRequest() throws {
        let first = try sample("2026-11-01T05:30:00Z", "America/New_York")
        let later = try sample("2026-11-01T06:30:00Z", "America/New_York")
        XCTAssertEqual(first.localTimestamp, later.localTimestamp)
        XCTAssertEqual(first.offset, "UTC-04:00")
        XCTAssertEqual(later.offset, "UTC-05:00")
        XCTAssertNotEqual(first.beijingTimestamp, later.beijingTimestamp)
    }

    func testActualChatBodyCarriesDeviceDateWithoutChangingTheUserOrForcingTools() throws {
        let t = try sample("2026-12-19T17:14:00Z", "Asia/Shanghai")
        let q = "搜索一下今天时间"
        let chat = Conversation(id: UUID(), question: q)
        for mode in WebMode.allCases {
            let messages = chat.context(asking: q, time: t, web: mode)
            let request = try DeepSeekClient().chatRequest(apiKey: "sample", model: "deepseek-flash",
                thinking: false, messages: messages, web: mode)
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String:Any])
            let sent = try XCTUnwrap(body["messages"] as? [[String:String]])
            XCTAssertEqual(sent.count, 3)
            XCTAssertEqual(sent.dropFirst().first, ["role":"latest_reminder","content":"2026-12-20,星期日,,App,中文"])
            XCTAssertEqual(sent.last, ["role":"user", "content":q])
            let instruction = try XCTUnwrap(sent.first?["content"])
            XCTAssertTrue(instruction.contains("2026-12-20 01:14:00 UTC+08:00"))
            XCTAssertTrue(instruction.contains("设备"))
            XCTAssertEqual(instruction.contains("请先调用搜索"), mode == .smart)
            XCTAssertEqual(instruction.contains("不能主动搜索"), mode == .readLinks)
            XCTAssertEqual(body["tools"] as? [[String:String]], mode.tools)
            XCTAssertNil(body["tool_choice"])
            XCTAssertNil(body["web_search_options"])
        }
    }

    func testStableInstructionForOrdinaryWorkAndClockQueriesInBothLanguages() throws {
        let a = try sample("2026-12-19T17:14:00Z", "Asia/Shanghai")
        let b = try sample("2026-12-19T17:21:11Z", "Asia/Shanghai")
        for q in ["今天的日期", "现在几点了", "现在的北京时间", "请报时", "What time is it?", "Time in London", "What's today's date?"] {
            XCTAssertTrue(RequestTime.asksForClock(q), q)
            XCTAssertTrue(a.instruction(for: q, web: .smart).contains(a.localTimestamp))
        }
        for q in ["合同到期日是哪一天", "整理会议纪要", "核对财报里的数字", "整理以下几点建议"] {
            XCTAssertFalse(RequestTime.asksForClock(q))
            XCTAssertEqual(a.instruction(for: q, web: .off), b.instruction(for: q, web: .off))
            XCTAssertTrue(a.instruction(for: q, web: .off).contains("2026-12-20"))
        }
    }

    func testProTransportRemovesFlashExtensionsEvenWithPreparedHistory() throws {
        let question = "现在几点"
        let chat = Conversation(id: UUID(), question: question)
        let prepared = chat.context(asking: question)
        let request = try DeepSeekClient().chatRequest(apiKey: "sample", model: "deepseek-v4-pro",
                                                        thinking: true, messages: prepared)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String:Any])
        let sent = try XCTUnwrap(body["messages"] as? [[String:String]])
        XCTAssertEqual(sent.compactMap { $0["role"] }, ["system", "user"])
        XCTAssertEqual(sent.last?["content"], question)
    }

    func testAnnotationsOnlyKeepStreamedQueriesButNeverReplayUnconfirmedSteps() throws {
        let q = "今天的日期"
        let turn = Turn(question: q, model: "deepseek-flash", thinking: false, web: .smart)
        var buffer = ReplyBuffer(turn: turn)
        let call = WebCall(index: 0, id: "tool", type: "deepseek_web_search", kind: "search",
                           action: .init(type: "search", queries: ["今日日期"]), status: "completed", sources: [])
        buffer.receive(.web(.init(type: "call_completed", step: 0, call: call)))
        buffer.receive(.text("答"))
        buffer.receive(.webResult(steps: [], citations: [.init(url: "https://example.org", startIndex: 0, endIndex: 1)]))
        buffer.receive(.finished("stop"))
        XCTAssertEqual(buffer.turn.webSteps.first?.calls.first?.action.queries, ["今日日期"])
        XCTAssertNil(buffer.turn.hasFinalWebSteps)
        var chat = Conversation(id: UUID(), question: q)
        chat.turns = [buffer.turn]
        let sent = chat.context(asking: "为什么")
        XCTAssertTrue(sent.allSatisfy { $0.serverToolCalls == nil })
    }
}
