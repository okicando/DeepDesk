import Foundation

/// Chat Completions replays completed tool steps on assistant messages only.
public struct DeepSeekMessage: Encodable, Equatable, Sendable {
    public enum Role: String, Encodable, Sendable {
        case system, user, assistant
        case latestReminder = "latest_reminder"
    }

    public let role: Role
    public let content: String
    public let serverToolCalls: [WebStep]?

    public init(role: Role, content: String, serverToolCalls: [WebStep]? = nil) {
        self.role = role
        self.content = content
        self.serverToolCalls = role == .assistant && serverToolCalls?.isEmpty == false ? serverToolCalls : nil
    }
}

public struct DeepSeekUsage: Codable, Equatable, Sendable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    public let serverToolUse: WebToolUsage?

    public init(promptTokens: Int, completionTokens: Int, totalTokens: Int, serverToolUse: WebToolUsage? = nil) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
        self.serverToolUse = serverToolUse
    }
}

public enum DeepSeekEvent: Equatable, Sendable {
    case reasoning(String)
    case text(String)
    case web(WebEvent)
    case webResult(steps: [WebStep], citations: [WebCitation])
    case usage(DeepSeekUsage)
    case finished(String)
}

public struct DeepSeekBalance: Decodable, Equatable, Sendable {
    public struct Entry: Decodable, Equatable, Sendable {
        public let currency: String
        public let totalBalance: String

        private enum CodingKeys: String, CodingKey {
            case currency
            case totalBalance = "total_balance"
        }
    }

    public let isAvailable: Bool
    public let balances: [Entry]

    private enum CodingKeys: String, CodingKey {
        case isAvailable = "is_available"
        case balances = "balance_infos"
    }
}

/// Keep response bodies, authentication headers and system error details out of UI and logs.
public enum DeepSeekError: LocalizedError, Equatable, Sendable {
    case invalidKey, invalidRequest, invalidResponse, interrupted, stream, network, timeout
    case webUnsupported
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .webUnsupported:
            return "联网功能仅支持 DeepSeek Flash，请切换模型后重试。"
        case .invalidKey, .http(401):
            return "API Key 无效，请在设置中检查密钥。"
        case .http(402):
            return "DeepSeek API 余额不足，请在开放平台查看账户余额。"
        case .http(403):
            return "当前密钥没有访问权限，请检查开放平台设置。"
        case .http(413):
            return "消息过长，请精简内容或开始新对话。"
        case .invalidRequest, .http(400), .http(422):
            return "请求参数有误，请检查模型和消息内容。"
        case .http(429):
            return "请求过于频繁，请稍后重试。"
        case .http(500...599):
            return "DeepSeek 服务暂时不可用，请稍后重试。"
        case .http(let status):
            return "DeepSeek 请求失败（HTTP \(status)）。"
        case .invalidResponse:
            return "无法识别 DeepSeek 返回的数据。"
        case .interrupted:
            return "连接提前中断，回答可能不完整。"
        case .stream:
            return "DeepSeek 生成回答时出错，请稍后重试。"
        case .network:
            return "无法连接 DeepSeek，请检查网络。"
        case .timeout:
            return "连接超时，请稍后重试。"
        }
    }

    fileprivate static func sanitized(_ error: Error) -> Error {
        if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
            return CancellationError()
        }
        if let error = error as? DeepSeekError { return error }
        if error is DecodingError { return DeepSeekError.invalidResponse }
        if error is EncodingError { return DeepSeekError.invalidRequest }
        if (error as? URLError)?.code == .timedOut { return DeepSeekError.timeout }
        return DeepSeekError.network
    }
}

public struct DeepSeekClient: Sendable {
    public static let models = ["deepseek-flash", "deepseek-v4-pro"]
    public static func supportsWeb(_ model: String) -> Bool { model == "deepseek-flash" }

    private static let origin = URL(string: "https://api.deepseek.com")!
    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private let session: URLSession

    public init() {
        self.init(session: Self.defaultSession)
    }

    init(session: URLSession) {
        self.session = session
    }

    public func balance(apiKey: String) async throws -> DeepSeekBalance {
        do {
            var request = try request(path: "user/balance", apiKey: apiKey)
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request, delegate: RejectRedirects())
            try Task.checkCancellation()
            try validate(response, mimeType: "application/json")
            return try JSONDecoder().decode(DeepSeekBalance.self, from: data)
        } catch {
            throw DeepSeekError.sanitized(error)
        }
    }

    public func stream(
        apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage], web: WebMode = .off
    ) -> AsyncThrowingStream<DeepSeekEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    let request = try chatRequest(
                        apiKey: apiKey, model: model, thinking: thinking, messages: messages, web: web
                    )
                    let (bytes, response) = try await session.bytes(for: request, delegate: RejectRedirects())
                    defer { bytes.task.cancel() }
                    try validate(response, mimeType: "text/event-stream")
                    try await withTaskCancellationHandler {
                        var decoder = DeepSeekStreamDecoder(web: web)
                        for try await byte in bytes {
                            guard let events = try decoder.push(byte) else { continue }
                            try Task.checkCancellation()
                            for event in events { continuation.yield(event) }
                            if decoder.serverFailed { throw DeepSeekError.stream }
                            if decoder.isFinished { break }
                        }
                        guard decoder.isFinished else { throw DeepSeekError.interrupted }
                    } onCancel: {
                        bytes.task.cancel()
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: DeepSeekError.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func request(path: String, apiKey: String) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw DeepSeekError.invalidKey
        }
        var request = URLRequest(url: Self.origin.appending(path: path))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    func chatRequest(
        apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage], web: WebMode = .off
    ) throws -> URLRequest {
        struct Body: Encodable {
            let model: String
            let messages: [DeepSeekMessage]
            let thinking: [String: String]
            let tools: [[String: String]]?
            let stream = true
            let streamOptions = ["include_usage": true]
        }

        guard !messages.isEmpty, !model.isEmpty else { throw DeepSeekError.invalidRequest }
        let supported = Self.supportsWeb(model)
        guard supported || web == .off else { throw DeepSeekError.webUnsupported }
        // Flash accepts previous server tool calls even with new tools disabled.
        // Preserve the text but omit those extensions when switching to Pro.
        let history = supported ? messages : messages.compactMap { message -> DeepSeekMessage? in
            guard message.role != .latestReminder else { return nil }
            return DeepSeekMessage(role: message.role, content: message.content)
        }
        guard !history.isEmpty else { throw DeepSeekError.invalidRequest }
        var request = try request(path: "chat/completions", apiKey: apiKey)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        request.httpBody = try encoder.encode(Body(
            model: model, messages: history, thinking: ["type": thinking ? "enabled" : "disabled"], tools: web.tools
        ))
        return request
    }

    private func validate(_ response: URLResponse, mimeType: String) throws {
        guard let http = response as? HTTPURLResponse else { throw DeepSeekError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw DeepSeekError.http(http.statusCode) }
        guard http.mimeType?.lowercased() == mimeType else { throw DeepSeekError.invalidResponse }
    }
}

/// A redirect must never forward a key or user message to a different endpoint.
final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
