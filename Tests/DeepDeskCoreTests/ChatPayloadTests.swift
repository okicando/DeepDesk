import XCTest
@testable import DeepDeskCore

final class ChatPayloadTests: XCTestCase {
    private let flash = "deepseek-flash"
    private let pro = "deepseek-v4-pro"

    private func body(_ messages: [DeepSeekMessage], model: String = "deepseek-flash",
                      web: WebMode = .off, title: Bool = false) throws -> [String: Any] {
        let request = try DeepSeekClient().chatRequest(
            apiKey: "fixture", model: model, thinking: true, messages: messages, web: web, title: title
        )
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testHistoryRetainsFilesAndUsesPlainStringsForOtherRoles() throws {
        let history: [DeepSeekMessage] = [
            .init(role: .system, content: "勿猜测", fileIDs: ["ignored"]),
            .init(role: .latestReminder, content: "2026-12-20,星期日,,App,中文", fileIDs: ["ignored"]),
            .init(role: .user, content: "对比两份报告 📊", fileIDs: ["file-api-a", "file-api-b"]),
            .init(role: .assistant, content: "已对比", fileIDs: ["ignored"]),
            .init(role: .user, content: "继续")
        ]
        let json = try body(history, web: .smart, title: true)
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 5)
        XCTAssertEqual(messages.compactMap { $0["role"] as? String },
                       ["system", "latest_reminder", "user", "assistant", "user"])
        XCTAssertEqual(messages.compactMap { $0["content"] as? String },
                       ["勿猜测", "2026-12-20,星期日,,App,中文", "已对比", "继续"])
        let user = try XCTUnwrap(messages.first { $0["role"] as? String == "user" })
        XCTAssertEqual(user["content"] as? [[String: String]], [
            ["type": "file", "file_id": "file-api-a"],
            ["type": "file", "file_id": "file-api-b"],
            ["type": "text", "text": "对比两份报告 📊"]
        ])
        XCTAssertTrue(messages.allSatisfy { Set($0.keys) == ["role", "content"] })
        XCTAssertEqual(json["title"] as? [String: Bool], ["enabled": true])
        XCTAssertEqual(json["tools"] as? [[String: String]], WebMode.smart.tools)
        XCTAssertEqual(json["thinking"] as? [String: String], ["type": "enabled"])
    }

    func testFileOnlyMessageHasNoBlankTextAndTitleIsOptInForFlash() throws {
        let json = try body([.init(role: .user, content: "", fileIDs: ["file-api-a"])])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["content"] as? [[String: String]], [["type": "file", "file_id": "file-api-a"]])
        XCTAssertNil(json["title"])
        let text: [DeepSeekMessage] = [.init(role: .user, content: "普通问题")]
        XCTAssertEqual(try body(text, title: true)["title"] as? [String: Bool], ["enabled": true])
        XCTAssertNil(try body(text, model: pro, title: true)["title"])
    }

    func testFileLimitCountsEveryReferenceIncludingDuplicatesAcrossTurns() throws {
        let history: [DeepSeekMessage] = [
            .init(role: .user, content: "材料", fileIDs: Array(repeating: "file-api-a", count: 19)),
            .init(role: .assistant, content: "已答")
        ]
        let atLimit = history + [.init(role: .user, content: "继续", fileIDs: ["file-api-b"])]
        XCTAssertNoThrow(try body(atLimit))
        XCTAssertThrowsError(try body(atLimit + [.init(role: .user, content: "继续", fileIDs: ["file-api-b"])])) {
            XCTAssertEqual($0 as? DeepSeekError, .tooManyFiles)
        }
        XCTAssertThrowsError(try body(history + [.init(role: .user, content: "追问")], model: pro)) {
            XCTAssertEqual($0 as? DeepSeekError, .filesUnsupported)
        }
        for id in ["", "   ", "abc\ndef", "file:///secret.pdf"] {
            XCTAssertThrowsError(try body([.init(role: .user, content: "材料", fileIDs: [id])])) {
                XCTAssertEqual($0 as? DeepSeekError, .fileUnavailable)
            }
        }
    }

    func testOptionalBadTitleCannotBreakAnswerOrFinish() throws {
        for value in ["null", "true", "0", "[]", "{}", #""  \n ""#, #""标题\u0000""#] {
            var decoder = DeepSeekStreamDecoder()
            var events: [DeepSeekEvent] = []
            let frame = #"{"choices":[{"delta":{"title":\#(value),"content":"回答"},"finish_reason":"stop"}]}"#
            for byte in "data: \(frame)\n\ndata: [DONE]\n\n".utf8 {
                if let batch = try decoder.push(byte) { events += batch }
            }
            XCTAssertEqual(events, [.text("回答"), .finished("stop")])
        }
    }

    private func stream(_ scenario: String, files: [String] = ["file-api-a"]) async throws -> [DeepSeekEvent] {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DocumentChatFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = DeepSeekClient(session: session)
        let messages = [DeepSeekMessage(role: .user, content: "问题", fileIDs: files)]
        var events: [DeepSeekEvent] = []
        for try await event in client.stream(apiKey: scenario, model: flash, thinking: false, messages: messages,
                                             web: .smart, title: true) {
            events.append(event)
        }
        return events
    }

    func testFinalTitleDoesNotReplaceContentCitationsOrUsage() async throws {
        let events = try await stream("success")
        XCTAssertEqual(events, [
            .text("回答"),
            .webResult(steps: [], citations: [.init(url: "https://example.org", startIndex: 0, endIndex: 2)]),
            .title("公司 财报分析"),
            .usage(.init(promptTokens: 12, completionTokens: 2, totalTokens: 14)),
            .finished("stop")
        ])
    }

    func testOnlyKnownFileFailuresAreClassifiedAndServerDetailsStayPrivate() async {
        let cases: [(String, [String], DeepSeekError)] = [
            ("missing", ["file-api-a"], .fileUnavailable),
            ("denied", ["file-api-a"], .fileUnavailable),
            ("unknown", ["file-api-a"], .fileRequestRejected),
            ("missing", [], .http(400)),
            ("expired", ["file-api-a"], .fileUnavailable),
            ("balance", ["file-api-a"], .http(402))
        ]
        for (scenario, files, expected) in cases {
            do {
                _ = try await stream(scenario, files: files)
                XCTFail("Expected failed response")
            } catch {
                XCTAssertEqual(error as? DeepSeekError, expected)
                XCTAssertFalse(error.localizedDescription.contains("private-detail"))
                XCTAssertFalse(error.localizedDescription.contains("file-api-a"))
            }
        }
    }
}

private final class DocumentChatFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var status = 400
        var body = "private-detail"
        switch request.value(forHTTPHeaderField: "Authorization") {
        case "Bearer success":
            status = 200
            let json = #"{"choices":[{"delta":{"content":"回答","title":" 公司\n财报分析 ","annotations":[{"type":"url_citation","url_citation":{"url":"https://example.org","start_index":0,"end_index":2}}]},"finish_reason":"stop"}],"usage":{"prompt_tokens":12,"completion_tokens":2,"total_tokens":14}}"#
            body = "data: \(json)\r\n\r\ndata: [DONE]\r\n\r\n"
        case "Bearer missing": body = #"{"error":{"message":"File data not found for file_id file-api-a private-detail"}}"#
        case "Bearer denied": body = #"{"error":{"message":"file_ids do not exist or are not created under your account private-detail"}}"#
        case "Bearer unknown": break
        case "Bearer expired": status = 410
        case "Bearer balance": status = 402
        default: XCTFail("Unexpected request")
        }
        let mime = status == 200 ? "text/event-stream" : "application/json"
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": mime])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
