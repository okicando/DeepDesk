import Foundation
import Observation

protocol ChatService: Sendable {
    func stream(apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage], web: WebMode) -> AsyncThrowingStream<DeepSeekEvent, Error>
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
    private var temporaryDraft = ""
    @ObservationIgnored private var draftWrite: Task<Void, Never>?
    @ObservationIgnored private var draftsChanged = false
    @ObservationIgnored private var draftsLoaded = false
    @ObservationIgnored private var excludedDrafts: Set<UUID> = []
    private var temporaryChat: Conversation?
    private var unsentID: UUID?
    // Stream every delta into this buffer. Only the periodic UI snapshot is observed.
    @ObservationIgnored private var generationBuffer: ReplyBuffer?
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    private var generation: Task<Void, Never>?
    private let history: LocalHistoryStore<Conversation>
    private let vault: any KeyStore
    private let client: any ChatService
    private let requestTime: @MainActor () -> RequestTime
    private var historyLoaded = false

    public var current: Conversation? {
        temporary ? temporaryChat : chats.first { $0.id == currentID }
    }

    public var draft: String {
        get { temporary ? temporaryDraft : (drafts[currentID] ?? "") }
        set {
            if temporary {
                temporaryDraft = newValue
                return
            }
            guard newValue != draft else { return }
            drafts[currentID] = newValue.isEmpty ? nil : newValue
            if newValue.isEmpty || (excludedDrafts.contains(currentID) && !Self.looksLikeKey(newValue)) {
                excludedDrafts.remove(currentID)
            }
            draftsChanged = true
            if newValue.isEmpty { flushDrafts() }
            else { scheduleDraftSave() }
        }
    }

    public convenience init() {
        self.init(history: .init(), vault: LocalKeychain(), client: DeepSeekClient())
    }

    init(history: LocalHistoryStore<Conversation>, vault: any KeyStore, client: any ChatService,
         requestTime: @escaping @MainActor () -> RequestTime = { RequestTime() }) {
        self.requestTime = requestTime
        self.history = history
        self.vault = vault
        self.client = client
        do {
            var restored = try history.load()
            // Derive old placeholder titles in memory. Loading alone never rewrites the archive.
            var reserved = Set(restored.map(\.title))
            for index in restored.indices.reversed() where restored[index].repairLegacyTitle() {
                restored[index].title = Self.distinct(restored[index].title, among: reserved)
                reserved.insert(restored[index].title)
            }
            chats = restored
            historyLoaded = true
            restoreDrafts()
        } catch { errorMessage = error.localizedDescription }
        do { configured = try vault.read() != nil }
        catch { errorMessage = error.localizedDescription }
    }

    private static func distinct(_ base: String, among reserved: Set<String>) -> String {
        var result = base
        var number = 1
        while reserved.contains(result) {
            number += 1
            result = "\(base)（\(number)）"
        }
        return result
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
            temporaryDraft = ""
        } else if current == nil {
            if id == nil && !temporary {
                draft = ""
                unsentID = nil
            } else {
                unsentID = draft.isEmpty ? nil : currentID
            }
        }
        if temporary { flushDrafts() }
        self.temporary = temporary
        currentID = id ?? (temporary ? UUID() : unsentID ?? UUID())
        if currentID == unsentID { unsentID = nil }
        if !temporary && !drafts.isEmpty {
            draftsChanged = true
            flushDrafts()
        }
    }

    public func delete(_ id: UUID) {
        if activeID == id { stop() }
        let retained = chats.filter { $0.id != id }
        guard persist(retained) else { return }
        chats = retained
        drafts[id] = nil
        excludedDrafts.remove(id)
        if currentID == id {
            currentID = unsentID ?? UUID()
            unsentID = nil
        }
        draftsChanged = true
        flushDrafts()
    }

    public func clearAll() {
        stop()
        guard persist([]) else { return }
        chats = []
        draftWrite?.cancel()
        draftWrite = nil
        drafts = [:]
        excludedDrafts = []
        draftsChanged = false
        unsentID = nil
        select()
        do {
            try history.discardDrafts()
            draftsLoaded = true
        } catch {
            draftsLoaded = false
            errorMessage = "未能清除本机草稿，请检查文件权限后重试。"
        }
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

    public func send(model: String, thinking: Bool, retry: Bool = false, web: WebMode = .off) {
        guard activeID == nil else { return }
        let prompt = retry ? (current?.turns.last?.question ?? "") : draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard web == .off || DeepSeekClient.supportsWeb(model) else {
            errorMessage = DeepSeekError.webUnsupported.localizedDescription
            return
        }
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
            if !temporary && !retry {
                excludedDrafts.insert(currentID)
                draftsChanged = true
                flushDrafts()
            }
            errorMessage = "输入中含有已保存的 API Key，请移除后再发送。"
            return
        }

        var chat = current ?? Conversation(id: currentID, question: prompt)
        if chat.turns.isEmpty && !temporary {
            chat.title = Self.distinct(chat.title, among: Set(chats.map(\.title)))
        }
        if retry { chat.turns.removeLast() }
        let time = requestTime()
        let messages = chat.context(asking: prompt, includeFlashExtensions: DeepSeekClient.supportsWeb(model),
                                    time: time, web: web)
        let turn = Turn(question: prompt, model: model, thinking: thinking, web: web, requestTime: time)
        chat.turns.append(turn)
        chat.updatedAt = time.date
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
        generationBuffer = ReplyBuffer(turn: turn)
        generation = Task { [weak self, client] in
            guard !Task.isCancelled else { return }
            do {
                let events = client.stream(apiKey: key, model: model, thinking: thinking, messages: messages, web: web)
                for try await event in events {
                    try Task.checkCancellation()
                    guard let self else { return }
                    let phaseChanged = generationBuffer?.receive(event) == true
                    if phaseChanged {
                        refresh(id)
                    } else if pendingRefresh == nil {
                        // Publish the tail even if the stream pauses for a slow web operation.
                        pendingRefresh = Task { [weak self] in
                            do { try await Task.sleep(for: .milliseconds(60)) }
                            catch { return }
                            self?.refresh(id)
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.generationBuffer?.interrupt((error as? DeepSeekError)?.localizedDescription ?? "请求未完成，请重试。")
            }
            guard !Task.isCancelled, let completed = self?.generationBuffer?.turn else { return }
            self?.update(id, turn: completed, finished: true)
        }
    }

    public func stop() {
        generation?.cancel()
        guard let id = activeID else { return }
        generationBuffer?.interrupt("已停止生成。")
        if let last = generationBuffer?.turn { update(id, turn: last, finished: true) }
    }

    private func refresh(_ id: UUID) {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        if let turn = generationBuffer?.turn { update(id, turn: turn) }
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
            pendingRefresh?.cancel()
            pendingRefresh = nil
            generationBuffer = nil
            activeID = nil
            generation = nil
        }
    }
}

extension Workspace {
    // A count of zero identifies the one new conversation that has no history yet.
    // If sending advanced history just before a crash, ignore the stale draft.
    private struct SavedDraft: Codable {
        let id: UUID
        let text: String
        let turnCount: Int
        let selected: Bool
    }

    private func restoreDrafts() {
        do {
            let entries = try history.draftStore(for: SavedDraft.self).load()
            var selected: UUID?
            for entry in entries where !entry.text.isEmpty {
                let count = chats.first { $0.id == entry.id }?.turns.count
                if entry.turnCount == 0, count == nil, unsentID == nil {
                    unsentID = entry.id
                } else if count != entry.turnCount {
                    continue
                }
                drafts[entry.id] = entry.text
                if entry.selected { selected = entry.id }
            }
            if let id = selected ?? unsentID {
                currentID = id
                if id == unsentID { unsentID = nil }
            }
            draftsLoaded = true
        } catch {
            errorMessage = "无法读取本机草稿。已保留原文件，暂停自动保存草稿。"
        }
    }

    private static func looksLikeKey(_ text: String) -> Bool {
        text.range(of: #"(?<![a-zA-Z0-9_])sk-[a-zA-Z0-9_-]{12,}"#, options: .regularExpression) != nil
    }

    private func scheduleDraftSave() {
        draftWrite?.cancel()
        draftWrite = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            self?.flushDrafts()
        }
    }

    /// Called on the main actor when editing pauses, the app backgrounds or the window closes.
    public func flushDrafts() {
        draftWrite?.cancel()
        draftWrite = nil
        guard draftsLoaded, draftsChanged else { return }
        var entries: [SavedDraft] = []
        for (id, text) in drafts {
            // Never read the Keychain during autosave. A likely pasted credential
            // stays in memory, and only this draft is excluded from the archive.
            if Self.looksLikeKey(text) {
                if excludedDrafts.insert(id).inserted {
                    errorMessage = "草稿疑似含有 API Key，已暂停保存这份草稿。请移除密钥。"
                }
                continue
            }
            if excludedDrafts.contains(id) { continue }
            let count = chats.first { $0.id == id }?.turns.count
            guard count != nil || id == unsentID || id == currentID else { continue }
            entries.append(SavedDraft(id: id, text: text, turnCount: count ?? 0, selected: id == currentID))
        }
        do {
            try history.draftStore(for: SavedDraft.self).save(entries)
            draftsChanged = false
        } catch {
            errorMessage = "草稿未能保存到本机，请在退出前保留副本。"
        }
    }
}
