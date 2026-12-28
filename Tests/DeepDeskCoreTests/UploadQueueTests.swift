import XCTest
import os
@testable import DeepDeskCore

@MainActor
final class UploadQueueTests: XCTestCase {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let files = ControlledFiles()
    private let chat = QueueChat()
    private let vault = QueueVault()
    private let model = "deepseek-flash"
    private lazy var store = reopen()

    private func reopen() -> Workspace {
        Workspace(history: .init(directory: directory), vault: vault, client: chat, files: files)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func attach(_ names: String...) {
        store.upload(names.map { directory.appending(path: "local-only").appending(path: $0) }, richLayout: true)
    }

    private func waitFor(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !predicate() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Upload state did not settle")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func testThreeSlotsQueuedRemovalAndInFlightCancellationWithLateSuccess() async throws {
        attach("a.pdf", "b.pdf", "c.pdf", "d.pdf", "e.pdf")
        let entries = store.attachments
        XCTAssertEqual(entries.map(\.uploading), [true, true, true, false, false])
        try await waitFor { self.files.calls.count == 3 }
        XCTAssertEqual(Set(files.calls.map(\.name)), ["a.pdf", "b.pdf", "c.pdf"])
        store.draft = "核对"
        store.send(model: model, thinking: false)
        XCTAssertTrue(chat.requests.isEmpty)
        XCTAssertNil(store.activeID)
        XCTAssertEqual(store.draft, "核对")

        let queued = try XCTUnwrap(entries.first { $0.name == "d.pdf" })
        let active = try XCTUnwrap(entries.first { $0.name == "b.pdf" })
        store.removeAttachment(queued.id)
        store.removeAttachment(active.id)
        try files.finish("b.pdf") // The server responds despite local cancellation.
        try await waitFor { self.files.calls.count == 4 && self.files.deleted == ["file-b"] }
        XCTAssertEqual(files.calls.last?.name, "e.pdf")
        XCTAssertEqual(files.peak, 3)
        XCTAssertEqual(files.cancelled, ["b.pdf"])
        for name in ["e.pdf", "c.pdf", "a.pdf"] { try files.finish(name) }
        try await waitFor { self.store.attachments.allSatisfy { $0.file != nil } }
        XCTAssertEqual(store.attachments.compactMap { $0.file?.id }, ["file-a", "file-c", "file-e"])
        XCTAssertFalse(files.calls.contains { $0.name == "d.pdf" })
    }

    func testFailureBlocksSendAndRetryPreservesSuccessfullyParsedFiles() async throws {
        store.draft = "请对比"
        attach("a.pdf", "b.csv")
        try await waitFor { self.files.calls.count == 2 }
        try files.finish("b.csv")
        try files.finish("a.pdf", error: .parseFailure)
        try await waitFor { !self.store.attachments.contains { $0.uploading } }
        let failed = try XCTUnwrap(store.attachments.first { $0.error != nil })
        XCTAssertEqual(failed.error, FileServiceError.parseFailure.localizedDescription)
        XCTAssertEqual(store.attachments.map(\.purpose), [.richLayoutRecognition, .userData])
        store.send(model: model, thinking: false)
        XCTAssertEqual(store.draft, "请对比")
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertTrue(chat.requests.isEmpty)
        XCTAssertNotNil(store.errorMessage)
        store.errorMessage = nil
        store.retryAttachment(failed.id)
        try await waitFor { self.files.calls.count == 3 }
        XCTAssertEqual(files.calls.last?.name, "a.pdf")
        try files.finish("a.pdf")
        try await waitFor { self.store.attachments.allSatisfy { $0.file != nil } }
        store.send(model: model, thinking: false)
        try await waitFor { self.chat.requests.count == 1 && self.store.activeID == nil }
        XCTAssertEqual(chat.requests.first?.last?.fileIDs, ["file-a", "file-b"])
        XCTAssertEqual(chat.requests.first?.last?.content, "请对比")
        XCTAssertFalse(store.hasDraft)
        XCTAssertTrue(reopen().attachments.isEmpty)
    }

    func testResponsesFollowTheirOriginalDraftAcrossChatsAndTemporaryMode() async throws {
        store.draft = "开始"
        store.send(model: model, thinking: false)
        try await waitFor { self.store.activeID == nil && self.store.current != nil }
        let existing = store.currentID
        attach("existing.pdf")
        store.select()
        let unsent = store.currentID
        attach("unsent.pdf")
        store.select(temporary: true)
        attach("temporary.pdf")
        try await waitFor { self.files.calls.count == 3 }
        let calls = Dictionary(uniqueKeysWithValues: files.calls.map { ($0.name, $0.lifetime) })
        XCTAssertEqual(calls, ["existing.pdf": 2_592_000, "unsent.pdf": 2_592_000, "temporary.pdf": 3600])
        try files.finish("unsent.pdf")
        try files.finish("temporary.pdf")
        try files.finish("existing.pdf")
        try await waitFor {
            self.store.attachments.first?.file != nil && self.store.attachments.count == 1 &&
                self.reopen().attachments.first?.file?.id == "file-unsent"
        }
        XCTAssertEqual(store.attachments.first?.file?.id, "file-temporary")
        store.select(existing)
        try await waitFor { self.files.deleted == ["file-temporary"] && self.store.attachments.first?.file != nil }
        XCTAssertEqual(store.attachments.first?.file?.id, "file-existing")
        let restored = reopen()
        XCTAssertEqual(restored.currentID, existing)
        XCTAssertEqual(restored.attachments.first?.file?.id, "file-existing")
        restored.select()
        XCTAssertEqual(restored.currentID, unsent)
        XCTAssertEqual(restored.attachments.first?.file?.id, "file-unsent")
        XCTAssertFalse(restored.temporary)
        let archive = try String(contentsOf: directory.appending(path: "drafts.json"), encoding: .utf8)
        for forbidden in ["local-only", "temporary.pdf", "file-temporary", "test-credentials"] {
            XCTAssertFalse(archive.contains(forbidden))
        }
        XCTAssertEqual(files.calls.count, 3)
    }

    func testAbandoningRestoredFileOnlyDraftDoesNotResurrectDeletedRemoteFile() async throws {
        attach("pending.pdf")
        try await waitFor { self.files.calls.count == 1 }
        try files.finish("pending.pdf")
        try await waitFor { self.store.attachments.first?.file != nil }
        let restored = reopen()
        XCTAssertTrue(restored.hasDraft)
        XCTAssertEqual(restored.attachments.first?.file?.id, "file-pending")
        restored.select()
        try await waitFor { self.files.deleted == ["file-pending"] }
        XCTAssertFalse(restored.hasDraft)
        XCTAssertFalse(reopen().hasDraft)
        XCTAssertEqual(files.calls.count, 1)
    }

    func testChangingKeyStopsQueuedUploadsAndCleansLateReceiptsWithOriginalAccount() async throws {
        attach("a.pdf", "b.pdf", "c.pdf", "queued.pdf")
        try await waitFor { self.files.calls.count == 3 }
        try store.removeKey()
        XCTAssertTrue(store.attachments.allSatisfy { $0.error != nil && !$0.uploading })
        for name in ["a.pdf", "b.pdf", "c.pdf"] { try files.finish(name) }
        try await waitFor { self.files.deleted.count == 3 }
        XCTAssertEqual(files.calls.count, 3)
        XCTAssertEqual(Set(files.cancelled), ["a.pdf", "b.pdf", "c.pdf"])
        XCTAssertEqual(Set(files.deletionKeys), ["test-credentials"])
        try store.saveKey("other-credentials")
        let queued = try XCTUnwrap(store.attachments.last)
        store.retryAttachment(queued.id)
        try await waitFor { self.files.calls.count == 4 }
        XCTAssertEqual(files.calls.last?.key, "other-credentials")
        try files.finish("queued.pdf")
        try await waitFor { self.store.attachments.last?.file != nil }
        XCTAssertEqual(store.attachments.compactMap { $0.file?.id }, ["file-queued"])
    }

    func testTrashCancelsUnfinishedUploadAndKeepsCompletedFilesUntilPermanentDeletion() async throws {
        attach("sent.pdf")
        try await waitFor { self.files.calls.count == 1 }
        try files.finish("sent.pdf")
        try await waitFor { self.store.attachments.first?.file != nil }
        store.send(model: model, thinking: false)
        try await waitFor { self.chat.requests.count == 1 && self.store.activeID == nil }
        let id = store.currentID
        store.draft = "还需要核对"
        attach("ready.pdf", "pending.pdf")
        try await waitFor { self.files.calls.count == 3 }
        try files.finish("ready.pdf")
        try await waitFor { self.store.attachments.first?.file != nil }
        store.select()
        store.delete(id)
        try files.finish("pending.pdf")
        try await waitFor { !self.files.deleted.isEmpty }
        XCTAssertEqual(files.deleted, ["file-pending"])
        XCTAssertEqual(files.cancelled, ["pending.pdf"])

        store = reopen()
        XCTAssertFalse(store.hasDraft)
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertEqual(store.trashedChats.map(\.id), [id])
        store.restore(id)
        store.select(id)
        XCTAssertEqual(store.current?.turns.first?.files.map(\.id), ["file-sent"])
        XCTAssertEqual(store.draft, "还需要核对")
        XCTAssertEqual(store.attachments.count, 1)
        XCTAssertEqual(store.attachments.first?.file?.id, "file-ready")
        XCTAssertEqual(files.calls.count, 3)

        store.delete(id)
        store = reopen()
        store.deletePermanently(id)
        try await waitFor { self.files.deleted.count == 3 }
        XCTAssertEqual(Set(files.deleted), ["file-sent", "file-ready", "file-pending"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "drafts.json").path))
        let reopened = reopen()
        XCTAssertFalse(reopened.hasDraft)
        XCTAssertTrue(reopened.chats.isEmpty)
        XCTAssertTrue(reopened.trashedChats.isEmpty)
    }
}

// Record starts synchronously but only let a transfer return when the test
// explicitly finishes it. This also simulates a server accepting a cancelled item.
private final class ControlledFiles: FileService {
    struct Call: Sendable {
        let name: String
        let lifetime: Int
        let key: String
    }
    private struct State: Sendable {
        var calls: [Call] = []
        var pending: [String: CheckedContinuation<Void, Error>] = [:]
        var peak = 0
        var deleted: [String] = []
        var deletionKeys: [String] = []
        var cancelled: [String] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var calls: [Call] { state.withLock { $0.calls } }
    var peak: Int { state.withLock { $0.peak } }
    var deleted: [String] { state.withLock { $0.deleted } }
    var deletionKeys: [String] { state.withLock { $0.deletionKeys } }
    var cancelled: [String] { state.withLock { $0.cancelled } }

    func uploadFile(apiKey: String, url: URL, purpose: FilePurpose, expiresAfter: Int) async throws -> ChatFile {
        let name = url.lastPathComponent
        try await withCheckedThrowingContinuation { (sink: CheckedContinuation<Void, Error>) in
            state.withLock {
                $0.pending[name] = sink
                $0.calls.append(Call(name: name, lifetime: expiresAfter, key: apiKey))
                $0.peak = max($0.peak, $0.pending.count)
            }
        }
        if Task.isCancelled { state.withLock { $0.cancelled.append(name) } }
        let created = Int(Date().timeIntervalSince1970)
        return ChatFile(id: "file-" + url.deletingPathExtension().lastPathComponent, filename: name,
                        bytes: 256, purpose: purpose, createdAt: created, expiresAt: created + expiresAfter)
    }

    func finish(_ name: String, error: FileServiceError? = nil) throws {
        let sink = try XCTUnwrap(state.withLock { $0.pending.removeValue(forKey: name) })
        if let error { sink.resume(throwing: error) }
        else { sink.resume() }
    }

    func deleteFile(apiKey: String, id: String) async throws {
        state.withLock {
            $0.deleted.append(id)
            $0.deletionKeys.append(apiKey)
        }
    }
}

private final class QueueVault: KeyStore {
    var key: String? = "test-credentials"
    func read() -> String? { key }
    func save(_ key: String) { self.key = key }
    func remove() { key = nil }
}

private final class QueueChat: ChatService {
    private let history = OSAllocatedUnfairLock(initialState: [[DeepSeekMessage]]())
    var requests: [[DeepSeekMessage]] { history.withLock { $0 } }
    func balance(apiKey: String) async throws -> DeepSeekBalance { fatalError("Unexpected balance request") }

    func stream(apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage],
                web: WebMode, title: Bool) -> AsyncThrowingStream<DeepSeekEvent, Error> {
        history.withLock { $0.append(messages) }
        return AsyncThrowingStream { sink in
            sink.yield(.text("已答"))
            sink.yield(.finished("stop"))
            sink.finish()
        }
    }
}
