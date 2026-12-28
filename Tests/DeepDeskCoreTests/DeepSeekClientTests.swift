import XCTest
@testable import DeepDeskCore

final class DeepSeekClientTests: XCTestCase {
    private let messages = [
        DeepSeekMessage(role: .system, content: "不要猜测"),
        DeepSeekMessage(role: .user, content: "请梳理条款")
    ]

    private func client() -> DeepSeekClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeepSeekFixture.self]
        let session = URLSession(configuration: config)
        addTeardownBlock { session.invalidateAndCancel() }
        return DeepSeekClient(session: session)
    }

    func testChatRequest() throws {
        for thinking in [true, false] {
            let request = try client().chatRequest(
                apiKey: "  sample\n", model: "deepseek-flash", thinking: thinking, messages: messages
            )
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sample")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "deepseek-flash")
            XCTAssertEqual(json["stream"] as? Bool, true)
            XCTAssertEqual(json["stream_options"] as? [String: Bool], ["include_usage": true])
            XCTAssertEqual(json["thinking"] as? [String: String], ["type": thinking ? "enabled" : "disabled"])
            XCTAssertEqual(json["messages"] as? [[String: String]], [
                ["role": "system", "content": "不要猜测"], ["role": "user", "content": "请梳理条款"]
            ])
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("sample"))
        }
    }

    func testBadKeysNeverLeaveDevice() async {
        for key in ["", " \n ", "secret\r\nContent-Length: 1", "secret\u{0}"] {
            do {
                _ = try await client().balance(apiKey: key)
                XCTFail("Unexpectedly accepted key")
            } catch {
                XCTAssertEqual(error as? DeepSeekError, .invalidKey)
            }
        }
    }

    func testBalanceAndAvailability() async throws {
        let balance = try await client().balance(apiKey: "balance")
        XCTAssertFalse(balance.isAvailable)
        XCTAssertEqual(balance.balances.map(\.currency), ["CNY", "USD"])
        XCTAssertEqual(balance.balances.map(\.totalBalance), ["0.00", "0.0000"])
    }

    func testStreamingUnicodeUsageAndFinishReason() async throws {
        var received = [DeepSeekEvent]()
        for try await event in client().stream(
            apiKey: "stream", model: "deepseek-flash", thinking: true, messages: messages
        ) {
            received.append(event)
        }
        XCTAssertEqual(received, [
            .reasoning("分析"), .text(" 📈"),
            .usage(.init(promptTokens: 8, completionTokens: 5, totalTokens: 13,
                         promptCacheHitTokens: 6, promptCacheMissTokens: 2)), .finished("length")
        ])
    }

    func testUsageArchiveDistinguishesMissingCacheCountsFromZero() throws {
        let old = Data(#"{"promptTokens":8,"completionTokens":5,"totalTokens":13}"#.utf8)
        let legacy = try JSONDecoder().decode(DeepSeekUsage.self, from: old)
        XCTAssertNil(legacy.promptCacheHitTokens)
        XCTAssertNil(legacy.promptCacheMissTokens)

        let usage = DeepSeekUsage(promptTokens: 8, completionTokens: 5, totalTokens: 13,
                                  promptCacheHitTokens: 0, promptCacheMissTokens: 8,
                                  serverToolUse: .init(toolSearch: 1))
        let data = try JSONEncoder().encode(usage)
        XCTAssertEqual(try JSONDecoder().decode(DeepSeekUsage.self, from: data), usage)
    }

    func testFailedWebStreamPreservesUsageButNeverExposesServerError() async {
        var received: [DeepSeekEvent] = []
        do {
            for try await event in client().stream(
                apiKey: "web-error", model: "deepseek-flash", thinking: true, messages: messages, web: .smart
            ) {
                received.append(event)
            }
            XCTFail("Terminal stream error expected")
        } catch {
            XCTAssertEqual(error as? DeepSeekError, .stream)
            XCTAssertFalse(error.localizedDescription.contains("sensitive"))
        }
        XCTAssertEqual(received, [
            .usage(.init(promptTokens: 11, completionTokens: 1, totalTokens: 12,
                         promptCacheHitTokens: 0, promptCacheMissTokens: 11, serverToolUse: .init(toolSearch: 1)))
        ])
    }

    func testUntrustedErrorBodiesAndBrokenStreams() async {
        let cases: [(String, DeepSeekError)] = [
            ("unauthorized", .http(401)), ("unpaid", .http(402)), ("busy", .http(429)),
            ("html", .invalidResponse), ("broken", .interrupted), ("missing-reason", .interrupted),
            ("bad-json", .invalidResponse), ("stream-error", .stream), ("error-event", .stream)
        ]
        for (key, expected) in cases {
            do {
                for try await _ in client().stream(
                    apiKey: key, model: "deepseek-v4-pro", thinking: false, messages: messages
                ) {}
                XCTFail("Expected a failure for \(key)")
            } catch {
                XCTAssertEqual(error as? DeepSeekError, expected, key)
                XCTAssertFalse(error.localizedDescription.contains("sensitive"))
            }
        }
    }

    func testCancellingConsumerStopsNetworkRead() async throws {
        let received = expectation(description: "Received first delta")
        let stopped = expectation(forNotification: DeepSeekFixture.stopped, object: nil)
        let client = client()
        let messages = messages
        let consumer = Task {
            for try await _ in client.stream(
                apiKey: "cancel", model: "deepseek-flash", thinking: false, messages: messages
            ) {
                received.fulfill()
            }
        }
        await fulfillment(of: [received], timeout: 5)
        consumer.cancel()
        await fulfillment(of: [stopped], timeout: 5)
    }

    func testRedirectPolicy() throws {
        let origin = try XCTUnwrap(URL(string: "https://api.deepseek.com"))
        let redirected = try XCTUnwrap(URL(string: "https://example.invalid/"))
        let response = try XCTUnwrap(HTTPURLResponse(
            url: origin, statusCode: 307, httpVersion: nil, headerFields: ["Location": redirected.absoluteString]
        ))
        let task = URLSession.shared.dataTask(with: origin)
        defer { task.cancel() }
        RejectRedirects().urlSession(
            .shared, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: redirected)
        ) { result in
            XCTAssertNil(result)
        }
    }
}

/// All requests, even unexpected ones, terminate here without a network connection.
private final class DeepSeekFixture: URLProtocol {
    static let stopped = Notification.Name("DeepSeekFixtureStopped")
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let auth = request.value(forHTTPHeaderField: "Authorization")
        var status = 200
        var mime = "text/event-stream; charset=utf-8"
        var body = "sensitive"
        switch auth {
        case "Bearer balance":
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/user/balance")
            XCTAssertEqual(request.httpMethod, "GET")
            mime = "application/json"
            body = """
            {"is_available":false,"balance_infos":[
                {"currency":"CNY","total_balance":"0.00"},{"currency":"USD","total_balance":"0.0000"}
            ]}
            """
        case "Bearer stream":
            body = """
            \u{FEFF}: keep-alive\r\n\r\nevent: ping\rdata: {}\r\r
            data: {"choices":[{"delta":{"role":"assistant","content":""}}],"usage":null}

            data: {"choices":[{"delta":{"reasoning_content":"分析"}}]}\r\n\r\n
            data: {"choices":
            data: [{"delta":{"content":" 📈"}}]}

            data: {"choices":[{"delta":{},"finish_reason":"length"}],"usage":{"prompt_tokens":8,"completion_tokens":5,"total_tokens":13,"prompt_cache_hit_tokens":6,"prompt_cache_miss_tokens":2}}

            data: [DONE]\r\r
            """
        case "Bearer web-error":
            body = #"data: {"error":{"message":"sensitive"},"choices":[],"usage":{"prompt_tokens":11,"completion_tokens":1,"total_tokens":12,"prompt_cache_hit_tokens":0,"prompt_cache_miss_tokens":11,"server_tool_use":{"tool_search":1}}}"# + "\n\n"
        case "Bearer unauthorized": status = 401
        case "Bearer unpaid": status = 402
        case "Bearer busy": status = 429
        case "Bearer html": mime = "text/html"
        case "Bearer broken": body = "data: {\"choices\":[{\"finish_reason\":\"stop\"}]}\n\n"
        case "Bearer missing-reason": body = "data: [DONE]\n\n"
        case "Bearer bad-json": body = "data: sensitive\n\n"
        case "Bearer stream-error": body = "data: {\"error\":{\"message\":\"sensitive\"}}\n\n"
        case "Bearer error-event": body = "event: error\ndata: sensitive\n\n"
        case "Bearer cancel": body = "data: {\"choices\":[{\"delta\":{\"content\":\"start\"}}]}\n\n"
        default:
            XCTFail("Unexpected request")
            status = 400
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": mime]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for line in body.utf8 {
            client?.urlProtocol(self, didLoad: Data([line]))
        }
        if auth != "Bearer cancel" { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {
        if request.value(forHTTPHeaderField: "Authorization") == "Bearer cancel" {
            NotificationCenter.default.post(name: Self.stopped, object: nil)
        }
    }
}
