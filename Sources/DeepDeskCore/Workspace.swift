import Foundation
import Observation

protocol ChatService: Sendable {
    func stream(apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage]) -> AsyncThrowingStream<DeepSeekEvent, Error>
    func balance(apiKey: String) async throws -> DeepSeekBalance
}
extension DeepSeekClient: ChatService {}

protocol KeyStore {
    func read() throws -> String?
    func save(_ key: String) throws
    func remove() throws
}
extension LocalKeychain: KeyStore {}

@MainActor @Observable
public final class Workspace {
    public private(set) var chats: [Conversation] = []
    public private(set) var currentID = UUID()
    public private(set) var temporary = false
    public private(set) var activeID: UUID?
    public private(set) var configured = false
    public var showSettings = false
    public var errorMessage: String?

    private var drafts: [UUID: String] = [:]
    private var temporaryChat: Conversation?
    private var generation: Task<Void, Never>?
    private let history: LocalHistoryStore<Conversation>
    private let vault: any KeyStore
    private let client: any ChatService
    private var historyLoaded = false

    public var current: Conversation? {
        temporary ? temporaryChat : chats.first { $0.id == currentID }
    }

    public var draft: String {
        get { drafts[currentID] ?? "" }
        set { drafts[currentID] = newValue.isEmpty ? nil : newValue }
    }

    public convenience init() {
        self.init(history: .init(), vault: LocalKeychain(), client: DeepSeekClient())
    }

    init(history: LocalHistoryStore<Conversation>, vault: any KeyStore, client: any ChatService) {
        self.history = history
        self.vault = vault
        self.client = client
        do {
            chats = try history.load()
            historyLoaded = true
        } catch { errorMessage = error.localizedDescription }
        do { configured = try vault.read() != nil }
        catch { errorMessage = error.localizedDescription }
    }

    public func saveKey(_ value: String) throws {
        try vault.save(value)
        configured = true
    }

    public func removeKey() throws {
        try vault.remove()
        configured = false
    }

    public func checkBalance(using input: String) async throws -> DeepSeekBalance {
        var key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { key = try vault.read() ?? "" }
        guard !key.isEmpty else { throw DeepSeekError.invalidKey }
        return try await client.balance(apiKey: key)
    }

    public func select(_ id: UUID? = nil, temporary: Bool = false) {
        if let id, !chats.contains(where: { $0.id == id }) { return }
        if self.temporary {
            if activeID == currentID { stop() }
            temporaryChat = nil
        }
        if current == nil { drafts[currentID] = nil }
        self.temporary = temporary
        currentID = id ?? UUID()
    }

    public func delete(_ id: UUID) {
        if activeID == id { stop() }
        let retained = chats.filter { $0.id != id }
        guard persist(retained) else { return }
        chats = retained
        drafts[id] = nil
        if currentID == id { select() }
    }

    public func clearAll() {
        stop()
        guard persist([]) else { return }
        chats = []
        drafts = [:]
        select()
    }

    public func rename(_ id: UUID, to proposed: String) {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = chats.firstIndex(where: { $0.id == id }) else { return }
        var updated = chats
        updated[index].title = String(name.prefix(80))
        if persist(updated) { chats = updated }
    }

    @discardableResult
    private func persist(_ items: [Conversation]) -> Bool {
        guard historyLoaded else {
            errorMessage = "原有记录无法读取，已暂停保存。请检查设备权限并重新打开应用。"
            return false
        }
        do { try history.save(items); return true }
        catch { errorMessage = error.localizedDescription; return false }
    }

    public func send(model: String, thinking: Bool, retry: Bool = false) {
        guard activeID == nil else { return }
        let prompt = retry ? (current?.turns.last?.question ?? "") : draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        let key: String
        do {
            guard let stored = try vault.read(), !stored.isEmpty else {
                configured = false
                showSettings = true
                return
            }
            key = stored
        } catch { errorMessage = error.localizedDescription; return }
        guard !prompt.contains(key) else {
            errorMessage = "输入中含有已保存的 API Key，请移除后再发送。"
            return
        }

        var chat = current ?? Conversation(id: currentID, question: prompt)
        if retry { chat.turns.removeLast() }
        let messages = chat.context(asking: prompt)
        var turn = Turn(question: prompt, model: model, thinking: thinking)
        chat.turns.append(turn)
        chat.updatedAt = Date()
        if temporary {
            temporaryChat = chat
        } else {
            var updated = chats.filter { $0.id != currentID }
            updated.insert(chat, at: 0)
            guard persist(updated) else { return }
            chats = updated
        }
        if !retry { draft = "" }
        let id = currentID
        activeID = id
        generation = Task { [weak self, client] in
            guard !Task.isCancelled else { return }
            var lastPaint = Date.distantPast
            do {
                let events = client.stream(apiKey: key, model: model, thinking: thinking, messages: messages)
                for try await event in events {
                    try Task.checkCancellation()
                    switch event {
                    case .reasoning(let fragment): turn.reasoning += fragment
                    case .text(let fragment): turn.answer += fragment
                    case .usage(let usage): turn.usage = usage
                    case .finished(let reason): turn.finish(reason)
                    }
                    if Date().timeIntervalSince(lastPaint) >= 0.06 {
                        self?.update(id, turn: turn)
                        lastPaint = Date()
                    }
                }
            } catch {
                turn.notice = (error as? DeepSeekError)?.localizedDescription ?? "请求未完成，请重试。"
            }
            guard !Task.isCancelled else { return }
            self?.update(id, turn: turn, finished: true)
        }
    }

    public func stop() {
        generation?.cancel()
        guard let id = activeID, var last = (temporaryChat?.id == id ? temporaryChat : chats.first { $0.id == id })?.turns.last else { return }
        last.notice = "已停止生成。"
        update(id, turn: last, finished: true)
    }

    private func update(_ id: UUID, turn: Turn, finished: Bool = false) {
        guard id == activeID else { return }
        if temporaryChat?.id == id, let index = temporaryChat?.turns.indices.last {
            temporaryChat?.turns[index] = turn
        } else if let index = chats.firstIndex(where: { $0.id == id }), let last = chats[index].turns.indices.last {
            chats[index].turns[last] = turn
            if finished { persist(chats) }
        }
        if finished {
            activeID = nil
            generation = nil
        }
    }
}
