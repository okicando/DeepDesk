import Foundation

/// One request owns a buffer, including the progress of parallel server tools.
/// Only the final step list supplied by the server is eligible for replay.
struct ReplyBuffer {
    private(set) var turn: Turn
    private(set) var suggestedTitle: String?
    private let started: ContinuousClock.Instant
    private var unassignedReasoning = ""

    init(turn: Turn, started: ContinuousClock.Instant = .now) {
        self.turn = turn
        self.started = started
    }

    /// Return true for transitions that should be shown without waiting for the next text refresh.
    @discardableResult
    mutating func receive(_ event: DeepSeekEvent, now: ContinuousClock.Instant = .now) -> Bool {
        switch event {
        case .reasoning(let fragment):
            let first = turn.reasoning.isEmpty
            turn.reasoning += fragment
            if turn.webMode != .off { unassignedReasoning += fragment }
            return first
        case .text(let fragment):
            let first = turn.answer.isEmpty
            if first && !fragment.isEmpty { endThinking(at: now) }
            turn.answer += fragment
            return first
        case .web(let progress):
            add(progress)
        case .webResult(let steps, let citations):
            // The final delta includes complete calls (including read_link signatures).
            // Normal reasoning deltas have already delivered each step in order.
            let streamedSteps = turn.webSteps.compactMap(\.reasoningContent).joined()
            let finalSteps = steps.compactMap(\.reasoningContent).joined()
            if !finalSteps.isEmpty && !turn.reasoning.hasPrefix(finalSteps) {
                turn.reasoning = finalSteps + (streamedSteps.isEmpty ? turn.reasoning : unassignedReasoning)
            }
            // An annotations-only delta must not erase streamed queries. Only complete
            // server_tool_calls from the final delta can be replayed in a later request.
            if !steps.isEmpty { turn.webSteps = steps }
            turn.webCitations = citations
            turn.hasFinalWebSteps = !steps.isEmpty ? true : nil
        case .title(let title):
            suggestedTitle = title
            return false
        case .usage(let usage):
            turn.usage = usage
            return false
        case .finished(let reason):
            endThinking(at: now)
            if reason == "content_filter" {
                turn.reasoning = ""
                turn.answer = ""
                turn.webCitations = []
                turn.webSteps = turn.webSteps.map {
                    WebStep(index: $0.index, reasoningContent: nil, calls: $0.calls)
                }
            }
            turn.finish(reason)
        }
        return true
    }

    mutating func interrupt(_ notice: String) {
        endThinking(at: .now)
        var steps = turn.webSteps
        for index in steps.indices {
            for j in steps[index].calls.indices where steps[index].calls[j].status == "in_progress" {
                steps[index].calls[j].status = "interrupted"
            }
        }
        turn.webSteps = steps
        turn.notice = notice
    }

    private mutating func endThinking(at now: ContinuousClock.Instant) {
        guard turn.thinkingSeconds == nil, turn.thinking || !turn.reasoning.isEmpty else { return }
        let elapsed = started.duration(to: now).components
        // A fast response still spent part of its first second thinking.
        turn.thinkingSeconds = max(1, Int(elapsed.seconds))
    }

    private mutating func add(_ event: WebEvent) {
        guard event.step >= 0 else { return }
        var steps = turn.webSteps
        var step = steps.first { $0.index == event.step } ?? WebStep(index: event.step)
        switch event.type {
        case "step_reasoning_done":
            guard step.reasoningContent == nil else { return }
            step.reasoningContent = unassignedReasoning
            unassignedReasoning = ""
        case "call_started", "call_completed":
            guard let call = event.call, call.index >= 0 else { return }
            if let index = step.calls.firstIndex(where: { $0.index == call.index }) {
                if event.type == "call_started" { return }
                step.calls[index] = call
            } else {
                step.calls.append(call)
                step.calls.sort { $0.index < $1.index }
            }
        default: return
        }
        if let index = steps.firstIndex(where: { $0.index == event.step }) {
            steps[index] = step
        } else {
            steps.append(step)
            steps.sort { $0.index < $1.index }
        }
        turn.webSteps = steps
    }
}
