import XCTest
import os
@testable import DeepDeskCore

/// Real workspace and archive, with an in-memory Files API, chat transport and vault.
@MainActor
final class AttachmentWorkspaceTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var archive: URL { root.appending(path: "archive") }
    private let vault = AttachmentVault()
    private let service = AttachmentService()
    private let flash = "deepseek-flash"
    private let sampleBody = "仅供检查文件传输，不能出现在问题正文或会话存档。"
    private lazy var history = LocalHistoryStore<Conversation>(directory: archive)
    private lazy var store = Workspace(history: history, vault: vault, client: service, files: service)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func waitFor(_ predicate: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(3)
        while !predicate() {
            guard .now < limit else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private func sample(_ filename: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: filename)
        try Data(sampleBody.utf8).write(to: url)
        return url
    }

    private func upload(_ filename: String, rich: Bool = false) async throws -> ChatFile {
        store.upload([try sample(filename)], richLayout: rich)
        try await waitFor { self.store.attachments.contains { $0.name == filename && ($0.file != nil || $0.error != nil) } }
        return try XCTUnwrap(store.attachments.first { $0.name == filename }?.file)
    }

    private func send(_ question: String? = nil, retry: Bool = false, location: String? = nil,
                      model: String = "deepseek-flash") async throws -> AttachmentService.Call {
        if let question { store.draft = question }
        let count = service.calls.count
        store.send(model: model, thinking: false, retry: retry, location: location)
        try await waitFor { self.service.calls.count > count }
        return try XCTUnwrap(service.calls.last)
    }

    private func complete(_ call: AttachmentService.Call, title: String? = nil, answer: String = "回答") async throws {
        call.sink.yield(.text(answer))
        if let title { call.sink.yield(.title(title)) }
        call.sink.yield(.finished("stop"))
        call.sink.finish()
        try await waitFor { self.store.activeID == nil }
    }

    func testOnlyReferencesAreSentAndReplayedWhileCityStaysInCurrentReminder() async throws {
        let report = try await upload("报告.pdf", rich: true)
        let table = try await upload("附表.xlsx", rich: true)
        XCTAssertEqual([report.purpose, table.purpose], [.richLayoutRecognition, .userData])
        XCTAssertTrue(store.draft.isEmpty)
        let first = try await send("比较两份材料", location: "测试市")
        let id = store.currentID
        XCTAssertTrue(first.title)
        XCTAssertEqual(first.messages.last, .init(role: .user, content: "比较两份材料", fileIDs: [report.id, table.id]))
        XCTAssertTrue(first.messages.contains { $0.role == .latestReminder && $0.content.contains(",测试市,") })
        XCTAssertFalse(first.messages.contains { $0.content.contains(sampleBody) || $0.content.contains(root.path) })
        XCTAssertTrue(store.attachments.isEmpty)
        try await complete(first, title: "财报与附表对照")
        let saved = try XCTUnwrap(history.load().first)
        XCTAssertEqual(saved.title, "财报与附表对照")
        XCTAssertEqual(saved.turns.first?.files, [report, table])
        XCTAssertTrue(saved.markdown.contains(report.filename))
        XCTAssertFalse(saved.markdown.contains(report.id))
        let raw = try String(contentsOf: archive.appending(path: "conversations.json"), encoding: .utf8)
        for secret in [sampleBody, "测试市", root.lastPathComponent, try XCTUnwrap(vault.key)] {
            XCTAssertFalse(raw.contains(secret))
        }

        store = Workspace(history: history, vault: vault, client: service, files: service)
        store.select(id)
        let second = try await send("再核对一次")
        XCTAssertFalse(second.title)
        XCTAssertFalse(second.messages.contains { $0.content.contains("测试市") })
        XCTAssertEqual(second.messages.filter { $0.role == .user }.map(\.fileIDs), [[report.id, table.id], []])
        try await complete(second, title: "不应覆盖首轮标题")
        XCTAssertEqual(try history.load().first?.title, "财报与附表对照")
        XCTAssertEqual(service.uploads.count, 2)
    }

    func testFileOnlyDraftReopensAndCanBeRemovedWithoutTouchingOriginal() async throws {
        let file = try await upload("备忘录.txt")
        store.flushDrafts()
        let originalID = store.currentID
        let saved = try String(contentsOf: archive.appending(path: "drafts.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains(root.lastPathComponent))
        XCTAssertFalse(saved.contains(sampleBody))
        store = Workspace(history: history, vault: vault, client: service, files: service)
        XCTAssertEqual(store.currentID, originalID)
        let attachment = try XCTUnwrap(store.attachments.first)
        XCTAssertEqual(attachment.file, file)
        store.removeAttachment(attachment.id)
        try await waitFor { self.service.deleted == [file.id] }
        XCTAssertTrue(store.attachments.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: file.filename).path))
        store.flushDrafts()
        let restored = Workspace(history: history, vault: vault, client: service, files: service)
        XCTAssertTrue(restored.attachments.isEmpty)
        XCTAssertTrue(service.calls.isEmpty)
    }

    func testSensitiveTextDoesNotErasePreviouslyUploadedDraftAttachments() async throws {
        let file = try await upload("审阅.docx")
        store.draft = "sk-" + String(repeating: "a", count: 20)
        store.flushDrafts()
        let saved = try String(contentsOf: archive.appending(path: "drafts.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains(store.draft))
        let restored = Workspace(history: history, vault: vault, client: service, files: service)
        XCTAssertTrue(restored.draft.isEmpty)
        XCTAssertEqual(restored.attachments.first?.file, file)
    }

    func testInFlightReferencesReserveFileSlotsUntilTheResultArrives() async throws {
        _ = try await upload("材料.pdf")
        let request = try await send("审阅")
        XCTAssertEqual(store.remainingFiles, 19)
        try await complete(request)
        XCTAssertEqual(store.remainingFiles, 19)
    }

    func testFileOnlySendAndFailedFirstResponseRetainFilenameAndReuseFileOnRetry() async throws {
        let file = try await upload("会议纪要.docx")
        XCTAssertEqual(file.purpose, .textRecognition)
        let first = try await send()
        XCTAssertTrue(first.title)
        XCTAssertEqual(first.messages.last?.fileIDs, [file.id])
        first.sink.yield(.title("错误回复的标题"))
        first.sink.finish(throwing: DeepSeekError.network)
        try await waitFor { self.store.activeID == nil }
        XCTAssertEqual(store.current?.title, file.filename)
        XCTAssertNotNil(store.current?.turns.first?.notice)

        let next = try await upload("下一次.csv")
        store.draft = "下一轮问题"
        let retry = try await send(retry: true)
        XCTAssertFalse(retry.title)
        XCTAssertEqual(retry.messages.filter { $0.role == .user }.map(\.fileIDs), [[file.id]])
        try await complete(retry)
        XCTAssertEqual(store.current?.title, file.filename)
        XCTAssertEqual(store.draft, "下一轮问题")
        XCTAssertEqual(store.attachments.compactMap(\.file), [next])
        XCTAssertEqual(store.current?.turns.count, 1)
        XCTAssertEqual(service.uploads.count, 2)
    }

    func testCancellingOrLeavingAnEditDiscardsOnlyItsNewUploads() async throws {
        let sent = try await upload("原件.pdf")
        let request = try await send("原问题")
        try await complete(request)
        let original = try XCTUnwrap(store.current)
        let turnID = try XCTUnwrap(original.turns.first?.id)
        let draft = try await upload("草稿附件.txt")
        store.draft = "未发送的追问"

        XCTAssertTrue(store.editMessage(turnID))
        XCTAssertEqual(store.editingTurnID, turnID)
        XCTAssertEqual(store.inputText, "原问题")
        XCTAssertEqual(store.editingFiles, [sent])
        XCTAssertTrue(store.attachments.isEmpty)
        store.inputText = "改写中"
        store.removeEditingFile(sent.id)
        XCTAssertTrue(store.editingFiles.isEmpty)
        let replacement = try await upload("替换件.pdf")
        XCTAssertEqual(store.attachments.compactMap(\.file), [replacement])
        XCTAssertEqual(store.draft, "未发送的追问")
        store.cancelEdit()
        try await waitFor { self.service.deleted == [replacement.id] }
        XCTAssertNil(store.editingTurnID)
        XCTAssertEqual(store.inputText, "未发送的追问")
        XCTAssertEqual(store.attachments.compactMap(\.file), [draft])
        XCTAssertEqual(store.current, original)

        XCTAssertTrue(store.editMessage(turnID))
        XCTAssertEqual(store.editingFiles, [sent])
        let abandoned = try await upload("另一个版本.pdf")
        store.select()
        try await waitFor { self.service.deleted.count == 2 }
        XCTAssertEqual(Set(service.deleted), [replacement.id, abandoned.id])
        XCTAssertNil(store.editingTurnID)
        store.select(original.id)
        XCTAssertEqual(store.inputText, "未发送的追问")
        XCTAssertEqual(store.attachments.compactMap(\.file), [draft])
        XCTAssertEqual(try history.load(), [original])
        XCTAssertEqual(service.calls.count, 1)
    }

    func testSendingAnEditUsesItsOwnUploadsAndRestoresTheOriginalDraft() async throws {
        let sent = try await upload("原合同.pdf")
        let first = try await send("审阅原合同")
        try await complete(first)
        let original = try XCTUnwrap(store.current?.turns.first)
        let draft = try await upload("稍后再用.csv")
        store.draft = "下一轮再问"
        XCTAssertTrue(store.editMessage(original.id))
        store.inputText = "审阅修订版"
        store.removeEditingFile(sent.id)
        let replacement = try await upload("修订版.pdf")
        let edit = try await send()
        XCTAssertEqual(edit.messages.filter { $0.role == .user || $0.role == .assistant },
                       [.init(role: .user, content: "审阅修订版", fileIDs: [replacement.id])])
        try await complete(edit, answer: "修订版批注")
        XCTAssertNil(store.editingTurnID)
        XCTAssertEqual(store.inputText, "下一轮再问")
        XCTAssertEqual(store.attachments.compactMap(\.file), [draft])
        let revised = try XCTUnwrap(store.current?.turns.first)
        XCTAssertEqual(revised.files, [replacement])
        XCTAssertEqual(revised.answer, "修订版批注")
        XCTAssertTrue(store.switchVersion(of: revised.id, to: 0))
        XCTAssertEqual(store.current?.turns, [original])
        XCTAssertEqual(store.attachments.compactMap(\.file), [draft])
        XCTAssertTrue(service.deleted.isEmpty)
        XCTAssertEqual(service.uploads.count, 3)
    }

    func testEditingWithFewerAttachmentsKeepsOtherVersionsAndDraftFilesUntilPurge() async throws {
        let kept = try await upload("共同条款.pdf")
        let omitted = try await upload("旧版附件.docx")
        let first = try await send("比较两份文件")
        try await complete(first)
        let chatID = store.currentID
        let originalID = try XCTUnwrap(store.current?.turns.first?.id)
        let later = try await upload("后续补充.csv")
        let followUp = try await send("核对补充文件")
        try await complete(followUp)
        let draft = try await upload("尚未发送.txt")
        store.draft = "下一轮再用"
        store.flushDrafts()

        XCTAssertEqual(store.remainingFiles, 16)
        XCTAssertTrue(store.editMessage(originalID))
        XCTAssertEqual(store.remainingFiles, 18)
        store.removeEditingFile(omitted.id)
        XCTAssertEqual(store.remainingFiles, 19)
        store.cancelEdit()
        XCTAssertEqual(store.remainingFiles, 16)
        XCTAssertTrue(store.regenerate(originalID, question: "只看条款", files: [kept], model: flash, thinking: false))
        try await waitFor { self.service.calls.count == 3 }
        let edit = try XCTUnwrap(service.calls.last)
        XCTAssertFalse(edit.title)
        XCTAssertEqual(edit.messages.filter { $0.role == .user },
                       [.init(role: .user, content: "只看条款", fileIDs: [kept.id])])
        try await complete(edit)
        store.flushDrafts()
        store = Workspace(history: history, vault: vault, client: service, files: service)
        XCTAssertEqual(store.currentID, chatID)
        XCTAssertEqual(store.draft, "下一轮再用")
        XCTAssertEqual(store.attachments.compactMap(\.file), [draft])
        XCTAssertEqual(store.current?.referenceFiles, [kept])
        let editedID = try XCTUnwrap(store.current?.turns.first?.id)
        XCTAssertTrue(store.switchVersion(of: editedID, to: 0))
        XCTAssertEqual(store.current?.referenceFiles, [kept, omitted, later])
        XCTAssertTrue(store.switchVersion(of: originalID, to: 1))
        XCTAssertEqual(store.current?.referenceFiles, [kept])
        XCTAssertEqual(service.uploads.count, 4)

        store.delete(chatID)
        XCTAssertTrue(service.deleted.isEmpty)
        store.deletePermanently(chatID)
        try await waitFor { self.service.deleted.count == 4 }
        XCTAssertEqual(Set(service.deleted), [kept.id, omitted.id, later.id, draft.id])
    }

    func testManualRenameWinsWhileGenerationMovesToBackground() async throws {
        let first = try await send("合同审阅")
        let id = store.currentID
        store.rename(id, to: "我方版本")
        store.select()
        try await complete(first, title: "模型建议标题")
        XCTAssertNil(store.current)
        XCTAssertEqual(try history.load().first?.title, "我方版本")
        store = Workspace(history: history, vault: vault, client: service, files: service)
        store.select(id)
        XCTAssertEqual(store.current?.title, "我方版本")
    }

    func testMissingOrUnsafeTitleKeepsLocalFallbackAndProNeverAsksForOne() async throws {
        for (index, title) in [nil, "   ", "【材料】", vault.key].enumerated() {
            let question = "核对条款 \(index)"
            let request = try await send(question)
            XCTAssertTrue(request.title)
            try await complete(request, title: title)
            XCTAssertEqual(store.current?.title, question)
            store.select()
        }
        let pro = try await send("审阅方法", location: "测试市", model: "deepseek-v4-pro")
        XCTAssertFalse(pro.title)
        XCTAssertFalse(pro.messages.contains { $0.role == .latestReminder })
        try await complete(pro)
    }

    func testExpiryOfHistoricalFileBlocksChatUntilExplicitRemoval() async throws {
        let file = try await upload("条款.doc")
        let first = try await send("总结条款")
        try await complete(first)
        let id = store.currentID
        let expires = try XCTUnwrap(file.expiresAt)
        store = Workspace(history: history, vault: vault, client: service, files: service, requestTime: {
            RequestTime(date: Date(timeIntervalSince1970: TimeInterval(expires)))
        })
        store.select(id)
        store.draft = "对比修订"
        store.send(model: flash, thinking: false)
        XCTAssertNil(store.activeID)
        XCTAssertEqual(service.calls.count, 1)
        XCTAssertEqual(store.draft, "对比修订")
        XCTAssertTrue(store.errorMessage?.contains("过期") == true)
        XCTAssertEqual(store.current?.turns.first?.files, [file])
        store.removeSentFile(file.id)
        try await waitFor { self.service.deleted == [file.id] }
        XCTAssertEqual(try history.load().first?.turns.first?.files, [])
        let next = try await send()
        XCTAssertTrue(next.messages.allSatisfy { $0.fileIDs.isEmpty })
        try await complete(next)
    }

    func testProRejectsBothDraftAndHistoryFilesWithoutStartingChat() async throws {
        let file = try await upload("示例.txt")
        store.draft = "请核实"
        store.send(model: "deepseek-v4-pro", thinking: false)
        XCTAssertNil(store.activeID)
        XCTAssertEqual(store.errorMessage, DeepSeekError.filesUnsupported.localizedDescription)
        XCTAssertEqual(store.attachments.first?.file, file)
        XCTAssertEqual(store.draft, "请核实")
        let request = try await send()
        try await complete(request)
        store.draft = "继续"
        store.send(model: "deepseek-v4-pro", thinking: false)
        XCTAssertEqual(service.calls.count, 1)
        XCTAssertNil(store.activeID)
        XCTAssertEqual(store.draft, "继续")
    }

    func testRejectedBatchCountsHistoricalFilesBeforeUploadingAnything() async throws {
        _ = try await upload("已附材料.txt")
        let first = try await send("总结")
        try await complete(first)
        XCTAssertEqual(store.remainingFiles, 19)
        let urls = try (0..<20).map { try sample("资料-\($0).txt") }
        store.upload(urls, richLayout: false)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertTrue(store.attachments.isEmpty)
        XCTAssertEqual(service.uploads.count, 1)
    }

    func testBackgroundUploadStaysWithOriginalDraftWhenOpeningTemporaryChat() async throws {
        let owner = store.currentID
        store.upload([try sample("普通附件.txt")], richLayout: false)
        store.select(temporary: true)
        let saved = archive.appending(path: "drafts.json")
        try await waitFor { FileManager.default.fileExists(atPath: saved.path) }
        XCTAssertTrue(store.attachments.isEmpty)
        store.select()
        XCTAssertEqual(store.currentID, owner)
        XCTAssertEqual(store.attachments.first?.file?.filename, "普通附件.txt")
        XCTAssertEqual(service.deleted, [])
    }

    func testTemporaryFilesNeverReachArchiveAndAreDeletedOnExit() async throws {
        store.select(temporary: true)
        let sent = try await upload("临时附件.txt")
        let first = try await send("临时问题")
        XCTAssertFalse(first.title)
        try await complete(first)
        let originalID = try XCTUnwrap(store.current?.turns.first?.id)
        XCTAssertTrue(store.regenerate(originalID, files: [], model: flash, thinking: false))
        try await waitFor { self.service.calls.count == 2 }
        let edit = try XCTUnwrap(service.calls.last)
        XCTAssertTrue(edit.messages.allSatisfy { $0.fileIDs.isEmpty })
        try await complete(edit)
        XCTAssertTrue(service.deleted.isEmpty)
        let draft = try await upload("临时草稿.xlsx")
        store.flushDrafts()
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
        store.select()
        try await waitFor { Set(self.service.deleted) == [sent.id, draft.id] }
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertTrue(store.attachments.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
    }

    func testEmptyTrashOnlyRemovesTrashedFilesAndClearAllIncludesTrash() async throws {
        let sent = try await upload("回收站材料.pdf")
        let first = try await send("核对附件")
        try await complete(first)
        let draft = try await upload("待核对.xlsx")
        store.delete(store.currentID)

        let retained = try await upload("普通对话.pdf")
        let second = try await send("审阅")
        try await complete(second)
        let retainedDraft = try await upload("补充材料.txt")
        let id = store.currentID
        XCTAssertTrue(service.deleted.isEmpty)

        store.emptyTrash()
        try await waitFor { self.service.deleted.count == 2 }
        XCTAssertEqual(Set(service.deleted), [sent.id, draft.id])
        store = Workspace(history: history, vault: vault, client: service, files: service)
        XCTAssertTrue(store.trashedChats.isEmpty)
        XCTAssertEqual(store.currentID, id)
        XCTAssertEqual(store.current?.turns.first?.files, [retained])
        XCTAssertEqual(store.attachments.compactMap(\.file), [retainedDraft])

        store.delete(id)
        store.clearAll()
        try await waitFor { self.service.deleted.count == 4 }
        XCTAssertEqual(Set(service.deleted), [sent.id, draft.id, retained.id, retainedDraft.id])
        XCTAssertTrue(try history.load().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.appending(path: "drafts.json").path))
    }

    func testFailedUploadCannotBeSilentlyOmittedFromPaidQuestion() async throws {
        let url = try sample("无法解析.pdf")
        store.draft = "核实合同金额"
        store.upload([url], richLayout: false)
        try await waitFor { self.store.attachments.first?.error != nil }
        store.send(model: flash, thinking: false)
        XCTAssertNil(store.activeID)
        XCTAssertTrue(service.calls.isEmpty)
        XCTAssertEqual(store.draft, "核实合同金额")
        XCTAssertTrue(store.chats.isEmpty)
    }
}

private final class AttachmentVault: KeyStore {
    var key: String? = "attachment-fixture"
    func read() throws -> String? { key }
    func save(_ key: String) { self.key = key }
    func remove() { key = nil }
}

private final class AttachmentService: FileService, ChatService {
    typealias Stream = AsyncThrowingStream<DeepSeekEvent, Error>
    struct Call: Sendable {
        let messages: [DeepSeekMessage]
        let title: Bool
        let sink: Stream.Continuation
    }

    private let requests = OSAllocatedUnfairLock(initialState: [Call]())
    private let uploaded = OSAllocatedUnfairLock(initialState: [ChatFile]())
    private let removed = OSAllocatedUnfairLock(initialState: [String]())
    var calls: [Call] { requests.withLock { $0 } }
    var uploads: [ChatFile] { uploaded.withLock { $0 } }
    var deleted: [String] { removed.withLock { $0 } }

    func stream(apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage],
                web: WebMode, title: Bool) -> Stream {
        let (stream, sink) = Stream.makeStream()
        requests.withLock { $0.append(Call(messages: messages, title: title, sink: sink)) }
        return stream
    }

    func uploadFile(apiKey: String, url: URL, purpose: FilePurpose, expiresAfter: Int) async throws -> ChatFile {
        if url.lastPathComponent == "无法解析.pdf" { throw FileServiceError.parseFailure }
        let bytes = try Data(contentsOf: url).count
        let now = Int(Date().timeIntervalSince1970)
        let file = ChatFile(id: "file-api-" + UUID().uuidString, filename: url.lastPathComponent,
                            bytes: bytes, purpose: purpose, createdAt: now, expiresAt: now + expiresAfter)
        uploaded.withLock { $0.append(file) }
        return file
    }

    func deleteFile(apiKey: String, id: String) async throws {
        removed.withLock { $0.append(id) }
    }

    func balance(apiKey: String) async throws -> DeepSeekBalance { throw DeepSeekError.invalidRequest }
}
