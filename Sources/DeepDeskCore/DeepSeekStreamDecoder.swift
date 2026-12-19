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
    private(set) var isFinished = false

    mutating func push(_ byte: UInt8) throws -> [DeepSeekEvent]? {
        if previousWasCR {
            previousWasCR = false
            if byte == 10 { return nil }
        }
        guard byte == 10 || byte == 13 else {
            guard line.count + data.count < 1_048_576 else { throw DeepSeekError.invalidResponse }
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
        if chunk.error != nil { throw DeepSeekError.stream }
        guard let choices = chunk.choices, !choices.isEmpty || chunk.usage != nil else {
            throw DeepSeekError.invalidResponse
        }
        var events = [DeepSeekEvent]()
        if let choice = choices.first {
            if let reasoning = choice.delta?.reasoningContent, !reasoning.isEmpty {
                events.append(.reasoning(reasoning))
            }
            if let text = choice.delta?.content, !text.isEmpty {
                events.append(.text(text))
            }
            if let reason = choice.finishReason { finishReason = reason }
        }
        if let usage = chunk.usage { events.append(.usage(usage)) }
        return events
    }

    private struct Chunk: Decodable {
        struct Delta: Decodable {
            let reasoningContent: String?
            let content: String?
        }

        struct Choice: Decodable {
            let delta: Delta?
            let finishReason: String?
        }

        struct ErrorSignal: Decodable {}

        let error: ErrorSignal?
        let choices: [Choice]?
        let usage: DeepSeekUsage?
    }
}
