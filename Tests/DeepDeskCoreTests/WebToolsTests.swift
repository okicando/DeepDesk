import XCTest
@testable import DeepDeskCore

final class WebToolsTests: XCTestCase {
    private let flash = "deepseek-flash"
    private let pro = "deepseek-v4-pro"

    private func request(_ web: WebMode, model: String = "deepseek-flash", thinking: Bool = true,
                         history: [DeepSeekMessage] = []) throws -> [String: Any] {
        let request = try DeepSeekClient().chatRequest(
            apiKey: "fixture", model: model, thinking: thinking,
            messages: history + [.init(role: .user, content: "请核对来源")], web: web
        )
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    private func events(_ frames: [String]) throws -> [DeepSeekEvent] {
        var decoder = DeepSeekStreamDecoder(web: .smart)
        var result: [DeepSeekEvent] = []
        for frame in frames {
            for byte in "data: \(frame)\r\n\r\n".utf8 {
                if let batch = try decoder.push(byte) { result += batch }
            }
        }
        return result
    }

    func testFlashToolsAreIndependentOfThinkingAndNeverForced() throws {
        XCTAssertTrue(DeepSeekClient.supportsWeb(flash))
        XCTAssertFalse(DeepSeekClient.supportsWeb(pro))
        for thinking in [true, false] {
            for mode in WebMode.allCases {
                let json = try request(mode, thinking: thinking)
                let tools = json["tools"] as? [[String: String]]
                switch mode {
                case .off: XCTAssertNil(json["tools"])
                case .smart: XCTAssertEqual(tools, [["type": "deepseek_web_search"], ["type": "deepseek_read_url"]])
                case .readLinks: XCTAssertEqual(tools, [["type": "deepseek_read_url"]])
                }
                XCTAssertNil(json["tool_choice"])
                XCTAssertNil(json["web_search_options"])
                XCTAssertEqual(json["thinking"] as? [String: String], ["type": thinking ? "enabled" : "disabled"])
            }
        }
        for web in [WebMode.smart, .readLinks] {
            XCTAssertThrowsError(try request(web, model: pro)) {
                XCTAssertEqual($0 as? DeepSeekError, .webUnsupported)
            }
        }
    }

    func testParallelCallsCompleteOutOfOrderWithoutLosingQueriesOrErrors() throws {
        let input = [
            #"{"choices":[{"delta":{"reasoning_content":"需要核实。"}}]}"#,
            #"{"choices":[{"delta":{},"server_tool_event":{"type":"step_reasoning_done","step":1}}]}"#,
            #"{"choices":[{"server_tool_event":{"type":"call_started","step":1,"call":{"index":0,"id":"a","type":"deepseek_web_search","kind":"deep_search","action":{"type":"search","queries":["项目甲","项目乙"]}}}}]}"#,
            #"{"choices":[{"server_tool_event":{"type":"call_started","step":1,"call":{"index":1,"id":"b","type":"deepseek_web_search","kind":"deep_search","action":{"type":"find_in_page","url":"https://example.org/a","pattern":"到期"}}}}]}"#,
            #"{"choices":[{"server_tool_event":{"type":"call_completed","step":1,"call":{"index":1,"status":"failed","error":{"code":"unavailable"}}}}]}"#,
            #"{"choices":[{"server_tool_event":{"type":"call_completed","step":1,"call":{"id":"a","status":"completed","sources":[{"type":"url","url":"https://example.org/b","title":null,"site_name":"资料","site_icon":null,"published_at":null}]}}}]}"#
        ]
        let output = try events(input)
        XCTAssertEqual(output.count, 6)
        XCTAssertEqual(output.first, .reasoning("需要核实。"))
        XCTAssertEqual(output.dropFirst().first, .web(.init(type: "step_reasoning_done", step: 1)))
        let calls = output.compactMap { event -> WebCall? in
            guard case .web(let progress) = event else { return nil }
            return progress.call
        }
        XCTAssertEqual(calls.map(\.id), ["a", "b", "b", "a"])
        XCTAssertEqual(calls.map(\.status), ["in_progress", "in_progress", "failed", "completed"])
        let failed = try XCTUnwrap(calls.first(where: { $0.status == "failed" }))
        XCTAssertEqual(failed.action.pattern, "到期")
        XCTAssertEqual(failed.error?.code, "unavailable")
        XCTAssertEqual(calls.last?.action.queries, ["项目甲", "项目乙"])
        XCTAssertEqual(calls.last?.sources?.first?.siteName, "资料")
    }

    func testFinalCallsCitationsUsageAndReplayAfterLocalRoundTrip() throws {
        let stepsJSON = #"""
        [{"index":0,"reasoning_content":"","calls":[{"index":0,"id":"read1","type":"deepseek_read_url","kind":"read_link","action":{"type":"read_link","url":"https://example.org/report"},"status":"completed","page":{"url":"https://example.org/report","title":"报告","published_at":"2026-01-08"},"signature":"opaque-test-value"}]},
        {"index":1,"reasoning_content":"二次核对","calls":[{"index":0,"id":"search1","type":"deepseek_web_search","kind":"search","action":{"type":"search","queries":["报告"]},"status":"completed","sources":[{"type":"url","url":"https://example.org/news","title":"公告","snippet":"文本","site_name":"资料","site_icon":"https://example.org/icon","published_at":"2026-01-01"}]}]}]
        """#.replacingOccurrences(of: "\n", with: "")
        let annotations = #"[{"type":"url_citation","url_citation":{"url":"https://example.org/report","title":"报告","start_index":1,"end_index":3}},{"type":"unknown"}]"#
        let output = try events([
            #"{"choices":[{"delta":{"content":"📈增长"}}]}"#,
            #"{"choices":[{"finish_reason":"stop","delta":{"server_tool_calls":\#(stepsJSON),"annotations":\#(annotations)}}]}"#,
            #"{"choices":[],"usage":{"prompt_tokens":42,"completion_tokens":8,"total_tokens":50,"server_tool_use":{"tool_search":2,"tool_fetch":1}}}"#,
            "[DONE]"
        ])
        XCTAssertEqual(output.count, 4)
        guard case .webResult(let steps, let citations) = output.dropFirst().first else {
            return XCTFail("Missing final server steps")
        }
        XCTAssertEqual(citations, [.init(url: "https://example.org/report", title: "报告", startIndex: 1, endIndex: 3)])
        XCTAssertEqual(output.suffix(2), [
            .usage(.init(promptTokens: 42, completionTokens: 8, totalTokens: 50,
                         serverToolUse: .init(toolSearch: 2, toolFetch: 1))),
            .finished("stop")
        ])

        let archived = try JSONEncoder().encode(steps)
        let reopened = try JSONDecoder().decode([WebStep].self, from: archived)
        let history = [
            DeepSeekMessage(role: .user, content: "增长情况", serverToolCalls: reopened),
            DeepSeekMessage(role: .assistant, content: "📈增长", serverToolCalls: reopened)
        ]
        let messages = try XCTUnwrap(request(.off, history: history)["messages"] as? [[String: Any]])
        XCTAssertNil(messages.first?["server_tool_calls"])
        let assistant = try XCTUnwrap(messages.dropFirst().first)
        XCTAssertNil(assistant["annotations"])
        XCTAssertNil(assistant["reasoning_content"])
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stepsJSON.utf8)) as? NSArray)
        XCTAssertEqual(assistant["server_tool_calls"] as? NSArray, expected)

        let proMessages = try XCTUnwrap(request(.off, model: pro, history: history)["messages"] as? [[String: String]])
        XCTAssertEqual(proMessages.dropFirst().first, ["role": "assistant", "content": "📈增长"])
    }

    func testOldUsageAndUnusedSearchRemainPlainChat() throws {
        let old = Data(#"{"promptTokens":10,"completionTokens":1,"totalTokens":11}"#.utf8)
        let usage = try JSONDecoder().decode(DeepSeekUsage.self, from: old)
        XCTAssertNil(usage.serverToolUse)
        XCTAssertEqual(try events([
            #"{"choices":[{"delta":{"content":"你好"},"finish_reason":"stop"}]}"#, "[DONE]"
        ]), [.text("你好"), .finished("stop")])
    }
}
