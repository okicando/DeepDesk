import Foundation
import Observation

protocol ChatService: Sendable {
    func stream(apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage], web: WebMode, title: Bool) -> AsyncThrowingStream<DeepSeekEvent, Error>
    func balance(apiKey: String) async throws -> DeepSeekBalance
}
extension DeepSeekClient: ChatService {}

protocol KeyStore {
    func read() throws -> String?
    func save(_ key: String) throws
    func remove() throws
}
extension LocalKeychain: KeyStore {}

// A revision owns only its newly uploaded files. Existing references stay
// with the original turn, and the ordinary draft keeps its own owner.
@Observable private final class MessageEdit {
    let owner = UUID()
    let turnID: UUID
    var text: String
    var files: [ChatFile]

    init(_ turn: Turn) {
        turnID = turn.id
        text = turn.question
        files = turn.files
    }
}

@MainActor @Observable
public final class Workspace {
    public private(set) var chats: [Conversation] = []
    public private(set) var trashedChats: [Conversation] = []
    public private(set) var currentID = UUID()
    public private(set) var temporary = false
    public private(set) var activeID: UUID?
    public private(set) var configured = false
    public var showSettings = false
    public var errorMessage: String?

    private var edit: MessageEdit?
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
    private let files: any FileService
    private var fileDrafts: [UUID: [DraftAttachment]] = [:]
    @ObservationIgnored private var transfers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var waiting: [UploadJob] = []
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
         files: any FileService = DeepSeekClient(), requestTime: @escaping @MainActor () -> RequestTime = { RequestTime() }) {
        self.files = files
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
            chats = restored.filter { $0.deletedAt == nil }
            trashedChats = restored.filter { $0.deletedAt != nil }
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
        cancelUploadsForKeyChange()
        configured = true
    }

    public func removeKey() throws {
        try vault.remove()
        cancelUploadsForKeyChange()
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
        cancelEdit()
        if self.temporary {
            if activeID == currentID { stop() }
            discardFiles(in: currentID, sent: temporaryChat?.allFiles ?? [])
            temporaryChat = nil
            temporaryDraft = ""
        } else if current == nil {
            if id == nil && !temporary {
                discardFiles(in: currentID)
                draft = ""
                unsentID = nil
            } else {
                unsentID = draft.isEmpty && attachments.isEmpty ? nil : currentID
            }
        }
        if temporary { flushDrafts() }
        self.temporary = temporary
        currentID = id ?? (temporary ? UUID() : unsentID ?? UUID())
        if currentID == unsentID { unsentID = nil }
        if !temporary && (draftsChanged || !drafts.isEmpty || !fileDrafts.isEmpty) {
            draftsChanged = true
            flushDrafts()
        }
    }

    @discardableResult
    public func setPinned(_ pinned: Bool, for ids: Set<UUID>) -> Bool {
        guard !ids.isEmpty else { return false }
        var updated = chats
        var changed = false
        for index in updated.indices where ids.contains(updated[index].id) && updated[index].isPinned != pinned {
            updated[index].isPinned = pinned
            changed = true
        }
        guard changed, persist(updated) else { return false }
        chats = updated
        return true
    }

    public func delete(_ id: UUID) {
        moveToTrash([id])
    }

    @discardableResult
    public func moveToTrash(_ ids: Set<UUID>) -> Bool {
        guard !ids.isEmpty else { return false }
        var moved = chats.filter { ids.contains($0.id) }
        guard !moved.isEmpty else { return false }
        let retained = chats.filter { !ids.contains($0.id) }
        let now = Date()
        for index in moved.indices {
            moved[index].deletedAt = now
            // Snapshot the latest stream tail without stopping a live reply if saving fails.
            if moved[index].id == activeID, var buffer = generationBuffer,
               let last = moved[index].turns.indices.last {
                buffer.interrupt("已停止生成。")
                moved[index].turns[last] = buffer.turn
            }
        }
        let trash = moved + trashedChats
        guard persist(retained, trash: trash) else { return false }
        if let activeID, moved.contains(where: { $0.id == activeID }) {
            generation?.cancel()
            resetGeneration()
        }
        chats = retained
        trashedChats = trash
        for chat in moved { cancelPendingUploads(in: chat.id) }
        if moved.contains(where: { $0.id == currentID }) {
            cancelEdit()
            currentID = unsentID ?? UUID()
            unsentID = nil
        }
        draftsChanged = true
        flushDrafts()
        return true
    }

    public func restore(_ id: UUID) {
        guard let index = trashedChats.firstIndex(where: { $0.id == id }) else { return }
        var trash = trashedChats
        var chat = trash.remove(at: index)
        chat.deletedAt = nil
        var updated = chats
        let position = updated.firstIndex { $0.updatedAt < chat.updatedAt } ?? updated.endIndex
        updated.insert(chat, at: position)
        guard persist(updated, trash: trash) else { return }
        chats = updated
        trashedChats = trash
    }

    public func deletePermanently(_ id: UUID) {
        purgeTrash { $0.id == id }
    }

    public func emptyTrash() {
        purgeTrash { _ in true }
    }

    private func purgeTrash(where shouldDelete: (Conversation) -> Bool) {
        let removed = trashedChats.filter(shouldDelete)
        guard !removed.isEmpty else { return }
        // Keep the recovery path if we cannot identify the associated drafts and files.
        guard draftsLoaded, (try? history.draftStore(for: SavedDraft.self).load()) != nil else {
            errorMessage = "无法读取本机草稿，已保留回收站中的对话。请检查设备权限并重新打开应用。"
            return
        }
        let remaining = trashedChats.filter { !shouldDelete($0) }
        guard persist(chats, trash: remaining) else { return }
        trashedChats = remaining
        var files = [ChatFile]()
        for chat in removed {
            drafts[chat.id] = nil
            excludedDrafts.remove(chat.id)
            files += chat.allFiles
            files += fileDrafts.removeValue(forKey: chat.id)?.compactMap(\.file) ?? []
        }
        draftsChanged = true
        flushDrafts()
        deleteRemote(files)
    }

    public func clearAll() {
        stop()
        guard persist([], trash: []) else { return }
        cancelEdit()
        for chat in chats + trashedChats { discardFiles(in: chat.id, sent: chat.allFiles) }
        for id in Array(fileDrafts.keys) where id != temporaryChat?.id { discardFiles(in: id) }
        chats = []
        trashedChats = []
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
        updated[index].customTitle = true
        if persist(updated) { chats = updated }
    }

    @discardableResult
    private func persist(_ items: [Conversation], trash: [Conversation]? = nil) -> Bool {
        guard historyLoaded else {
            errorMessage = "原有记录无法读取，已暂停保存。请检查设备权限并重新打开应用。"
            return false
        }
        // Move between history and trash with a single atomic archive replacement.
        do { try history.save(items + (trash ?? trashedChats)); return true }
        catch { errorMessage = error.localizedDescription; return false }
    }

    public var editingTurnID: UUID? { edit?.turnID }
    public var editingFiles: [ChatFile] { edit?.files ?? [] }
    public var inputText: String {
        get { edit?.text ?? draft }
        set {
            if edit != nil { edit?.text = newValue }
            else { draft = newValue }
        }
    }

    @discardableResult
    public func editMessage(_ id: UUID) -> Bool {
        guard activeID == nil, edit == nil, let turn = current?.turns.first(where: { $0.id == id }) else { return false }
        edit = MessageEdit(turn)
        return true
    }

    public func removeEditingFile(_ id: String) {
        edit?.files.removeAll { $0.id == id }
    }

    public func cancelEdit() {
        guard let edit else { return }
        discardFiles(in: edit.owner)
        self.edit = nil
    }

    @discardableResult
    public func switchVersion(of turnID: UUID, to index: Int) -> Bool {
        guard activeID == nil, edit == nil, var chat = current,
              chat.switchVersion(of: turnID, to: index) else { return false }
        return replaceCurrent(chat)
    }

    private func replaceCurrent(_ chat: Conversation) -> Bool {
        if temporary {
            temporaryChat = chat
        } else {
            guard let index = chats.firstIndex(where: { $0.id == chat.id }) else { return false }
            var updated = chats
            updated[index] = chat
            guard persist(updated) else { return false }
            chats = updated
        }
        return true
    }

    public func send(model: String, thinking: Bool, retry: Bool = false, web: WebMode = .off, location: String? = nil) {
        guard activeID == nil else { return }
        if retry {
            if let last = current?.turns.last {
                regenerate(last.id, model: model, thinking: thinking, web: web, location: location)
            }
            return
        }
        guard attachments.allSatisfy({ $0.file != nil }) else {
            errorMessage = "请等待附件解析完成，或移除失败的附件。"
            return
        }
        _ = startReply(revising: editingTurnID, question: inputText, files: editingFiles + attachments.compactMap(\.file),
                       model: model, thinking: thinking, web: web, location: location)
    }

    @discardableResult
    public func regenerate(_ turnID: UUID, question: String? = nil, files: [ChatFile]? = nil,
                           model: String, thinking: Bool, web: WebMode = .off, location: String? = nil) -> Bool {
        guard activeID == nil, edit == nil, let turn = current?.turns.first(where: { $0.id == turnID }) else { return false }
        let retained = files ?? turn.files
        guard retained.allSatisfy(turn.files.contains) else { return false }
        return startReply(revising: turnID, question: question ?? turn.question, files: retained,
                          model: model, thinking: thinking, web: web, location: location)
    }

    private func startReply(revising turnID: UUID?, question: String, files attached: [ChatFile],
                            model: String, thinking: Bool, web: WebMode, location: String?) -> Bool {
        let prompt = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || !attached.isEmpty else { return false }
        var chat = current ?? Conversation(id: currentID, question: prompt)
        let firstRequest = chat.turns.isEmpty && turnID == nil
        // Work on a copy until validation and the atomic history write succeed.
        if let turnID, !chat.startVersion(of: turnID) { return false }
        let references = chat.referenceFiles + attached
        if !references.isEmpty && !DeepSeekClient.supportsWeb(model) {
            errorMessage = DeepSeekError.filesUnsupported.localizedDescription
            return false
        }
        guard references.count <= DeepSeekClient.maxFileReferences else {
            errorMessage = DeepSeekError.tooManyFiles.localizedDescription
            return false
        }
        guard web == .off || DeepSeekClient.supportsWeb(model) else {
            errorMessage = DeepSeekError.webUnsupported.localizedDescription
            return false
        }
        let key: String
        do {
            guard let stored = try vault.read(), !stored.isEmpty else {
                configured = false
                showSettings = true
                return false
            }
            key = stored
        } catch { errorMessage = error.localizedDescription; return false }
        guard !prompt.contains(key) else {
            if !temporary && turnID == nil {
                excludedDrafts.insert(currentID)
                draftsChanged = true
                flushDrafts()
            }
            errorMessage = "输入中含有已保存的 API Key，请移除后再发送。"
            return false
        }

        let time = requestTime()
        guard !references.contains(where: { $0.expired(at: time.date) }) else {
            errorMessage = "附件已过期。请移除过期附件后重新上传，或新建对话。"
            return false
        }
        if firstRequest {
            if let first = attached.first {
                chat.title = String(first.filename.prefix(60))
            }
            if !temporary { chat.title = Self.distinct(chat.title, among: Set(chats.map(\.title))) }
        }
        let wantsTitle = firstRequest && !temporary && DeepSeekClient.supportsWeb(model)
        let messages = chat.context(asking: prompt, includeFlashExtensions: DeepSeekClient.supportsWeb(model),
                                    time: time, web: web, files: attached, location: location)
        let turn = Turn(question: prompt, model: model, thinking: thinking, web: web, requestTime: time, files: attached)
        chat.turns.append(turn)
        chat.updatedAt = time.date
        if temporary {
            temporaryChat = chat
        } else {
            var updated = chats.filter { $0.id != currentID }
            updated.insert(chat, at: 0)
            guard persist(updated) else { return false }
            chats = updated
        }
        if let edit {
            // Ownership has passed to the new turn. Do not delete these uploads.
            fileDrafts[edit.owner] = nil
            self.edit = nil
        } else if turnID == nil {
            fileDrafts[currentID] = nil
            draft = ""
            if !temporary && !attached.isEmpty { saveFileDrafts() }
        }
        let id = currentID
        activeID = id
        generationBuffer = ReplyBuffer(turn: turn)
        generation = Task { [weak self, client] in
            guard !Task.isCancelled else { return }
            do {
                let events = client.stream(apiKey: key, model: model, thinking: thinking, messages: messages, web: web, title: wantsTitle)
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
            if wantsTitle, completed.notice == nil, !completed.answer.isEmpty,
               let proposed = self?.generationBuffer?.suggestedTitle,
               !proposed.contains(key), !Self.looksLikeKey(proposed) {
                self?.applyTitle(proposed, to: id, firstTurn: completed.id)
            }
            self?.update(id, turn: completed, finished: true)
        }
        return true
    }

    private func applyTitle(_ proposed: String, to id: UUID, firstTurn: UUID) {
        let name = proposed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, !ConversationTitle.isPlaceholder(name),
              let index = chats.firstIndex(where: { $0.id == id }),
              chats[index].customTitle != true, chats[index].turns.first?.id == firstTurn else { return }
        let otherTitles = Set(chats.filter { $0.id != id }.map(\.title))
        chats[index].title = Self.distinct(String(name.prefix(80)), among: otherTitles)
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
        if finished { resetGeneration() }
    }

    private func resetGeneration() {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        generationBuffer = nil
        activeID = nil
        generation = nil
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
        var files: [ChatFile]?
    }

    private func draftOwner(_ id: UUID) -> Conversation? {
        chats.first { $0.id == id } ?? trashedChats.first { $0.id == id }
    }

    private func restoreDrafts() {
        do {
            let entries = try history.draftStore(for: SavedDraft.self).load()
            var selected: UUID?
            for entry in entries where !entry.text.isEmpty || entry.files?.isEmpty == false {
                let owner = draftOwner(entry.id)
                let count = owner?.draftGeneration
                if entry.turnCount == 0, count == nil, unsentID == nil {
                    unsentID = entry.id
                } else if count != entry.turnCount {
                    continue
                }
                if !entry.text.isEmpty { drafts[entry.id] = entry.text }
                if let ready = entry.files { fileDrafts[entry.id] = ready.map(DraftAttachment.init(restoring:)) }
                if entry.selected, owner?.deletedAt == nil { selected = entry.id }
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
        for id in Set(drafts.keys).union(fileDrafts.keys) where id != edit?.owner && id != temporaryChat?.id && !(temporary && id == currentID) {
            var text = drafts[id] ?? ""
            let ready = fileDrafts[id]?.compactMap(\.file) ?? []
            guard !text.isEmpty || !ready.isEmpty else { continue }
            // Never read the Keychain during autosave. A likely pasted credential
            // stays in memory. Keep independently uploaded attachments recoverable.
            if Self.looksLikeKey(text) {
                if excludedDrafts.insert(id).inserted {
                    errorMessage = "草稿疑似含有 API Key，已暂停保存这份草稿。请移除密钥。"
                }
            }
            if excludedDrafts.contains(id) {
                guard !ready.isEmpty else { continue }
                text = ""
            }
            let count = draftOwner(id)?.draftGeneration
            guard count != nil || id == unsentID || id == currentID else { continue }
            entries.append(SavedDraft(id: id, text: text, turnCount: count ?? 0, selected: id == currentID, files: ready.isEmpty ? nil : ready))
        }
        do {
            try history.draftStore(for: SavedDraft.self).save(entries)
            draftsChanged = false
        } catch {
            errorMessage = "草稿未能保存到本机，请在退出前保留副本。"
        }
    }
}

// Uploads belong to the draft that started them, not whichever chat is visible
// when DeepSeek finishes parsing. Only confirmed file descriptors go to disk.
extension Workspace {
    private struct UploadJob {
        let owner: UUID
        let attachment: UUID
        let key: String
        let temporary: Bool
        var lifetime: Int { temporary ? 3600 : 30 * 86400 }
    }

    private var attachmentOwner: UUID { edit?.owner ?? currentID }
    public var attachments: [DraftAttachment] { fileDrafts[attachmentOwner] ?? [] }
    public var hasDraft: Bool { !draft.isEmpty || !attachments.isEmpty }
    public var remainingFiles: Int {
        let chat = current
        let pending = activeID == currentID && chat?.turns.last?.notice != nil ? chat?.turns.last?.files.count ?? 0 : 0
        let prior = chat?.referenceFiles(before: editingTurnID).count ?? 0
        return max(0, DeepSeekClient.maxFileReferences - prior - pending - editingFiles.count - attachments.count)
    }

    public func upload(_ urls: [URL], richLayout: Bool) {
        uploadSources(urls.map(UploadSource.init(url:)), richLayout: richLayout)
    }

    public func uploadSources(_ sources: [UploadSource], richLayout: Bool) {
        guard !sources.isEmpty else { return }
        guard temporary || (historyLoaded && draftsLoaded) else {
            errorMessage = "无法读取本机对话或草稿，已暂停上传。请检查设备权限后重试。"
            return
        }
        guard sources.count <= remainingFiles else {
            errorMessage = "当前还可添加 \(remainingFiles) 份文件，包含历史在内最多 20 份。"
            return
        }
        guard let key = uploadKey() else { return }
        do {
            let items = try sources.map { source in
                let name = source.url.lastPathComponent
                guard !name.contains(key), !Self.looksLikeKey(name) else { throw FileServiceError.invalidName }
                return DraftAttachment(source, purpose: try FilePurpose.resolve(filename: name, richLayout: richLayout))
            }
            fileDrafts[attachmentOwner, default: []].append(contentsOf: items)
            for entry in items { enqueue(entry.id, key: key) }
            pumpUploads()
        } catch { errorMessage = error.localizedDescription }
    }

    private func uploadKey() -> String? {
        do {
            if let key = try vault.read(), !key.isEmpty { return key }
            configured = false
            showSettings = true
        } catch { errorMessage = error.localizedDescription }
        return nil
    }

    private func cancelUploadsForKeyChange() {
        waiting.removeAll()
        for task in transfers.values { task.cancel() }
        for owner in Array(fileDrafts.keys) {
            guard let items = fileDrafts[owner] else { continue }
            for i in items.indices where items[i].file == nil && items[i].error == nil {
                fileDrafts[owner]?[i].uploading = false
                fileDrafts[owner]?[i].error = "密钥已更改，请确认后重新上传。"
            }
        }
    }

    private func enqueue(_ id: UUID, key: String) {
        waiting.append(UploadJob(owner: attachmentOwner, attachment: id, key: key,
                                 temporary: temporary))
    }

    private func pumpUploads() {
        while transfers.count < 3, !waiting.isEmpty {
            let job = waiting.removeFirst()
            let owner = job.owner, id = job.attachment
            guard let index = fileDrafts[owner]?.firstIndex(where: { $0.id == id }),
                  let item = fileDrafts[owner]?[index], let source = item.source else { continue }
            fileDrafts[owner]?[index].uploading = true
            transfers[id] = Task { [weak self, files] in
                defer {
                    self?.transfers[id] = nil
                    self?.pumpUploads()
                }
                do {
                    try Task.checkCancellation()
                    let file = try await files.uploadFile(apiKey: job.key, url: source.url,
                                                          purpose: item.purpose, expiresAfter: job.lifetime)
                    guard let self, !Task.isCancelled,
                          let i = self.fileDrafts[owner]?.firstIndex(where: { $0.id == id }) else {
                        // A known ID can be cleaned up even if cancellation raced with completion.
                        Task { try? await files.deleteFile(apiKey: job.key, id: file.id) }
                        return
                    }
                    self.fileDrafts[owner]?[i].file = file
                    self.fileDrafts[owner]?[i].source = nil
                    self.fileDrafts[owner]?[i].uploading = false
                    if !job.temporary, self.edit?.owner != owner { self.saveFileDrafts() }
                } catch {
                    guard !Task.isCancelled, let self, let i = self.fileDrafts[owner]?.firstIndex(where: { $0.id == id }) else { return }
                    self.fileDrafts[owner]?[i].uploading = false
                    self.fileDrafts[owner]?[i].error = (error as? FileServiceError)?.localizedDescription
                        ?? (error as? DeepSeekError)?.localizedDescription ?? "上传失败，请重试。"
                }
            }
        }
    }

    public func retryAttachment(_ id: UUID) {
        guard transfers[id] == nil, let index = attachments.firstIndex(where: { $0.id == id && $0.error != nil }),
              let key = uploadKey() else { return }
        fileDrafts[attachmentOwner]?[index].error = nil
        enqueue(id, key: key)
        pumpUploads()
    }

    public func removeAttachment(_ id: UUID) {
        guard let entry = attachments.first(where: { $0.id == id }) else { return }
        waiting.removeAll { $0.attachment == id }
        transfers[id]?.cancel()
        fileDrafts[attachmentOwner]?.removeAll { $0.id == id }
        if attachments.isEmpty { fileDrafts[attachmentOwner] = nil }
        if !temporary, edit == nil { saveFileDrafts() }
        if let file = entry.file { deleteRemote([file]) }
    }

    public func removeSentFile(_ id: String) {
        guard currentID != activeID, edit == nil, var chat = current,
              let file = chat.turns.flatMap(\.files).first(where: { $0.id == id }) else { return }
        chat.removeFileFromAllVersions(id)
        guard replaceCurrent(chat) else { return }
        deleteRemote([file])
    }

    private func saveFileDrafts() {
        draftsChanged = true
        flushDrafts()
    }

    private func cancelPendingUploads(in owner: UUID) {
        waiting.removeAll { $0.owner == owner }
        guard let entries = fileDrafts[owner] else { return }
        for entry in entries where entry.file == nil { transfers[entry.id]?.cancel() }
        let ready = entries.filter { $0.file != nil }
        fileDrafts[owner] = ready.isEmpty ? nil : ready
    }

    private func discardFiles(in owner: UUID, sent: [ChatFile] = []) {
        cancelPendingUploads(in: owner)
        let entries = fileDrafts.removeValue(forKey: owner) ?? []
        deleteRemote(sent + entries.compactMap(\.file))
        if !temporary && !entries.isEmpty { draftsChanged = true }
    }

    private func deleteRemote(_ items: [ChatFile]) {
        let ids = Set(items.map(\.id))
        guard !ids.isEmpty else { return }
        let failure = "未能确认云端附件已删除。文件将在设定的保留期限后过期。"
        guard let key = try? vault.read(), !key.isEmpty else { errorMessage = failure; return }
        Task { [weak self, files] in
            for id in ids {
                do { try await files.deleteFile(apiKey: key, id: id) }
                catch { self?.errorMessage = failure }
            }
        }
    }
}
