import Foundation

/// Swift port of web/src/services/api/sse.ts with Chat Completions event payloads.
/// Frame on ASCII line breaks before decoding UTF-8, so splitting a character across
/// network reads is safe. A bare CR also ends a line, including at end of stream.
struct DeepSeekStreamDecoder {
    private var line = [UInt8]()
    private var previousWasCR = false
    private var firstLine = true
    private var data = Data()
    private var eventType = ""
    private var finishReason: String?
    private let eventLimit: Int
    private var started: [CallID: WebCall] = [:]
    private(set) var serverFailed = false
    private(set) var isFinished = false

    init(web: WebMode = .off) {
        // The last web delta can include the encrypted contents of multiple pages.
        eventLimit = (web == .off ? 1 : 8) * 1_048_576
    }

    mutating func push(_ byte: UInt8) throws -> [DeepSeekEvent]? {
        if previousWasCR {
            previousWasCR = false
            if byte == 10 { return nil }
        }
        guard byte == 10 || byte == 13 else {
            guard line.count + data.count < eventLimit else { throw DeepSeekError.invalidResponse }
            line.append(byte)
            return nil
        }
        previousWasCR = byte == 13
        defer { line.removeAll(keepingCapacity: true) }
        if firstLine {
            firstLine = false
            if line.starts(with: [0xEF, 0xBB, 0xBF]) { line.removeFirst(3) }
        }
        if line.isEmpty {
            defer {
                data.removeAll(keepingCapacity: true)
                eventType = ""
            }
            if eventType == "error" { throw DeepSeekError.stream }
            guard !data.isEmpty, eventType != "ping" else { return nil }
            return try decodeEvent()
        }
        guard let colon = line.firstIndex(of: 58), colon != 0 else { return nil }
        let field = line[..<colon]
        var value = line[(colon + 1)...]
        if value.first == 32 { value = value.dropFirst() }
        if field.elementsEqual("data".utf8) {
            if !data.isEmpty { data.append(10) }
            data.append(contentsOf: value)
        } else if field.elementsEqual("event".utf8) {
            eventType = String(decoding: value, as: UTF8.self)
        }
        return nil
    }

    private mutating func decodeEvent() throws -> [DeepSeekEvent] {
        if data.elementsEqual("[DONE]".utf8) {
            guard let finishReason else { throw DeepSeekError.interrupted }
            isFinished = true
            return [.finished(finishReason)]
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let chunk = try? decoder.decode(Chunk.self, from: data) else {
            throw DeepSeekError.invalidResponse
        }
        if chunk.error != nil {
            // A terminal server error can still carry billable usage and has no [DONE].
            guard let usage = chunk.usage else { throw DeepSeekError.stream }
            serverFailed = true
            return [.usage(usage)]
        }
        guard let choices = chunk.choices, !choices.isEmpty || chunk.usage != nil else {
            throw DeepSeekError.invalidResponse
        }
        var events = [DeepSeekEvent]()
        if let choice = choices.first {
            if let reasoning = choice.delta?.reasoningContent, !reasoning.isEmpty {
                events.append(.reasoning(reasoning))
            }
            if let update = choice.serverToolEvent, let event = progress(update) {
                events.append(.web(event))
            }
            if let text = choice.delta?.content, !text.isEmpty {
                events.append(.text(text))
            }
            if let delta = choice.delta, delta.serverToolCalls != nil || delta.annotations != nil {
                let citations = delta.annotations?.compactMap { $0.type == "url_citation" ? $0.urlCitation : nil }
                events.append(.webResult(steps: delta.serverToolCalls ?? [], citations: citations ?? []))
            }
            if let title = choice.delta?.title?.value {
                events.append(.title(title))
            }
            if let reason = choice.finishReason { finishReason = reason }
        }
        if let usage = chunk.usage { events.append(.usage(usage)) }
        return events
    }

    private struct CallID: Hashable {
        let step: Int
        let index: Int
    }

    /// Parallel calls can finish out of order. Completion may contain just
    /// the call index and its results, without the original action or kind.
    private mutating func progress(_ event: ToolUpdate) -> WebEvent? {
        guard let step = event.step, step >= 0 else { return nil }
        if event.type == "step_reasoning_done" { return WebEvent(type: event.type, step: step) }
        guard event.type == "call_started" || event.type == "call_completed",
              let part = event.call else { return nil }
        let index = part.index ?? started.first { $0.key.step == step && $0.value.id == part.id }?.key.index
        guard let index, index >= 0 else { return nil }
        let key = CallID(step: step, index: index)
        let starting = event.type == "call_started"
        let previous = starting ? nil : started.removeValue(forKey: key)
        guard let id = part.id ?? previous?.id,
              let type = part.type ?? previous?.type,
              let kind = part.kind ?? previous?.kind,
              let action = part.action ?? previous?.action else { return nil }
        let status = part.status ?? (starting ? "in_progress" : part.error == nil ? "completed" : "failed")
        let call = WebCall(index: index, id: id, type: type, kind: kind, action: action,
                           status: status, sources: part.sources, page: part.page, error: part.error)
        if starting { started[key] = call }
        return WebEvent(type: event.type, step: step, call: call)
    }

    private struct ToolUpdate: Decodable {
        struct Call: Decodable {
            let index: Int?
            let id: String?
            let type: String?
            let kind: String?
            let action: WebAction?
            let status: String?
            let sources: [WebSource]?
            let page: WebSource?
            let error: WebToolError?
        }
        let type: String
        let step: Int?
        let call: Call?
    }

    private struct Chunk: Decodable {
        struct Annotation: Decodable {
            let type: String
            let urlCitation: WebCitation?
        }

        // A missing or malformed optional title must never discard an otherwise valid reply.
        struct Title: Decodable {
            let value: String?

            init(from decoder: Decoder) throws {
                guard let text = try? decoder.singleValueContainer().decode(String.self) else {
                    value = nil
                    return
                }
                let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                value = clean.isEmpty || clean.rangeOfCharacter(from: .controlCharacters) != nil ? nil : clean
            }
        }

        struct Delta: Decodable {
            let reasoningContent: String?
            let content: String?
            let title: Title?
            let serverToolCalls: [WebStep]?
            let annotations: [Annotation]?
        }

        struct Choice: Decodable {
            let delta: Delta?
            let serverToolEvent: ToolUpdate?
            let finishReason: String?
        }

        struct ErrorSignal: Decodable {}

        let error: ErrorSignal?
        let choices: [Choice]?
        let usage: DeepSeekUsage?
    }
}
