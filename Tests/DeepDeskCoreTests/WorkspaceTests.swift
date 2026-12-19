import Security
import XCTest
import os
@testable import DeepDeskCore

@MainActor
final class WorkspaceTests: XCTestCase {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let vault = MemoryVault()
    private let service = OfflineChat()
    private let model = DeepSeekClient.models[0]
    private lazy var history = LocalHistoryStore<Conversation>(directory: directory)
    private lazy var workspace = Workspace(history: history, vault: vault, client: service)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    // The test owns both ends of each stream. Wait for a state change instead of
    // assuming the main actor has consumed a given number of events.
    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Workspace did not reach the expected state")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private func send(_ question: String, retry: Bool = false, web: WebMode = .off) async throws -> OfflineChat.Request {
        let index = service.requests.count
        if !retry { workspace.draft = question }
        workspace.send(model: model, thinking: true, retry: retry, web: web)
        try await waitFor { self.service.requests.count > index }
        let request = service.requests[index]
        XCTAssertEqual(request.messages.last, .init(role: .user, content: question))
        return request
    }

    private func complete(_ request: OfflineChat.Request, answer: String) async throws {
        request.sink.yield(.text(answer))
        request.sink.yield(.finished("stop"))
        request.sink.finish()
        try await waitFor { self.workspace.activeID == nil }
    }

    private func shanghaiTime(_ utc: String) throws -> RequestTime {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: utc))
        return RequestTime(date: date, timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
    }

    func testSmartSearchReplaysTheOriginalDateAndRefreshesTimeAfterMidnightAndRelaunch() async throws {
        let before = try shanghaiTime("2026-12-19T15:59:59Z")
        let after = try shanghaiTime("2026-12-19T17:14:00Z")
        var samples = 0
        let clock: @MainActor () -> RequestTime = {
            samples += 1
            return samples == 1 ? before : after
        }
        workspace = Workspace(history: history, vault: vault, client: service, requestTime: clock)
        let first = try await send("今天的日期", web: .smart)
        XCTAssertEqual(samples, 1)
        XCTAssertEqual(first.messages.map(\.role), [.system, .latestReminder, .user])
        try await complete(first, answer: "上一轮的日期")
        let id = workspace.currentID

        workspace = Workspace(history: history, vault: vault, client: service, requestTime: clock)
        workspace.select(id)
        XCTAssertEqual(samples, 1)
        let next = try await send("请联网查询现在的北京时间，包括日期和时间，给出来源", web: .smart)
        XCTAssertEqual(next.web, .smart)
        XCTAssertEqual(samples, 2)
        let system = try XCTUnwrap(next.messages.first?.content)
        XCTAssertTrue(system.contains("2026-12-20 01:14:00"))
        XCTAssertTrue(system.contains("UTC+08:00"))
        XCTAssertEqual(Array(next.messages.dropFirst()), [
            .init(role: .latestReminder, content: "2026-12-19,星期六,,App,中文"),
            .init(role: .user, content: "今天的日期"),
            .init(role: .assistant, content: "上一轮的日期"),
            .init(role: .latestReminder, content: "2026-12-20,星期日,,App,中文"),
            .init(role: .user, content: "请联网查询现在的北京时间，包括日期和时间，给出来源")
        ])
        try await complete(next, answer: "本轮的日期")
        let saved = try XCTUnwrap(history.load().first)
        XCTAssertEqual(saved.turns.compactMap { $0.requestTime?.date }, [before.date, after.date])
        XCTAssertFalse(saved.markdown.contains(before.reminder))
        XCTAssertFalse(saved.markdown.contains(after.reminder))
    }

    func testRegeneratingACompletedReplyReplacesItsRequestTime() async throws {
        let before = try shanghaiTime("2026-12-19T15:59:59Z")
        let after = try shanghaiTime("2026-12-19T16:00:01Z")
        var samples = 0
        workspace = Workspace(history: history, vault: vault, client: service, requestTime: {
            samples += 1
            return samples == 1 ? before : after
        })
        let first = try await send("现在几点")
        try await complete(first, answer: "旧答案")
        let retry = try await send("现在几点", retry: true)
        XCTAssertEqual(samples, 2)
        XCTAssertEqual(Array(retry.messages.dropFirst()), [
            .init(role: .latestReminder, content: after.reminder), .init(role: .user, content: "现在几点")
        ])
        XCTAssertTrue(try XCTUnwrap(retry.messages.first?.content).contains("2026-12-20 00:00:01"))
        try await complete(retry, answer: "新答案")
        let turns = try XCTUnwrap(history.load().first?.turns)
        XCTAssertEqual(turns.map(\.answer), ["新答案"])
        XCTAssertEqual(turns.first?.requestTime?.date, after.date)
    }

    func testSwitchingToProUsesTheDeviceClockWithoutFlashReminders() async throws {
        let now = try shanghaiTime("2026-12-19T17:14:00Z")
        workspace = Workspace(history: history, vault: vault, client: service, requestTime: { now })
        let first = try await send("第一条")
        try await complete(first, answer: "收到")
        workspace.draft = "今天的日期"
        workspace.send(model: "deepseek-v4-pro", thinking: false)
        try await waitFor { self.service.requests.count == 2 }
        let pro = service.requests[1]
        XCTAssertEqual(pro.messages.map(\.role), [.system, .user, .assistant, .user])
        let system = try XCTUnwrap(pro.messages.first?.content)
        XCTAssertTrue(system.contains("2026-12-20 01:14:00"))
        XCTAssertTrue(system.contains("UTC+08:00"))
        try await complete(pro, answer: "本轮日期")
    }

    func testExistingImportTitlesAreRepairedWithoutRewritingArchiveOrRenames() async throws {
        func legacy(_ title: String) -> Conversation {
            let prompt = "【材料】\n【第 1 页】\n星河采购协议"
            var chat = Conversation(id: UUID(), question: prompt)
            chat.title = title
            chat.turns = [Turn(question: prompt, model: model, thinking: false)]
            return chat
        }
        let originals = [legacy("【材料】"), legacy("我方合同"), legacy("【材料】")]
        try history.save(originals)
        XCTAssertEqual(workspace.chats.map(\.title), ["星河采购协议（2）", "我方合同", "星河采购协议"])
        XCTAssertEqual(workspace.chats.map(\.turns), originals.map(\.turns))
        XCTAssertEqual(try history.load(), originals)
        XCTAssertTrue(service.requests.isEmpty)

        let prompt = OfficeTemplate.contract.prompt + "【材料】\n星河采购协议"
        let request = try await send(prompt)
        try await complete(request, answer: "请说明立场")
        XCTAssertEqual(workspace.current?.title, "星河采购协议（3）")
        XCTAssertEqual(workspace.current?.turns.first?.question, prompt)
        let reopened = Workspace(history: history, vault: vault, client: service)
        XCTAssertEqual(reopened.chats, workspace.chats)
        XCTAssertEqual(service.requests.count, 1)
    }

    func testWebRoundTripFollowUpAndExportKeepBoundaries() async throws {
        let url = "https://example.org/contract"
        workspace.draft = "阅读 " + url
        workspace.send(model: model, thinking: true, web: .readLinks)
        try await waitFor { !self.service.requests.isEmpty }
        let request = try XCTUnwrap(service.requests.first)
        XCTAssertEqual(request.web, .readLinks)
        let action = WebAction(type: "read_link", url: url)
        let call = WebCall(index: 0, id: "s0", type: "deepseek_read_url", kind: "read_link",
                           action: action, status: "completed", page: .init(url: url, title: "合同"),
                           signature: "opaque-fixture")
        let step = WebStep(index: 0, reasoningContent: "先查。", calls: [call])
        let citation = WebCitation(url: url, startIndex: 0, endIndex: 2)
        request.sink.yield(.reasoning("先查。"))
        request.sink.yield(.web(.init(type: "step_reasoning_done", step: 0)))
        request.sink.yield(.web(.init(type: "call_completed", step: 0, call: call)))
        try await waitFor { self.workspace.current?.turns.last?.webSteps.first?.calls.first == call }
        request.sink.yield(.reasoning("再核对。"))
        try await waitFor { self.workspace.current?.turns.last?.reasoning == "先查。再核对。" }
        XCTAssertTrue(workspace.current?.turns.last?.answer.isEmpty == true)
        request.sink.yield(.text("已查"))
        request.sink.yield(.webResult(steps: [step], citations: [citation]))
        try await complete(request, answer: "。")
        let restored = Workspace(history: history, vault: vault, client: service)
        restored.select(workspace.currentID)
        let chat = try XCTUnwrap(restored.current)
        let turn = try XCTUnwrap(chat.turns.first)
        XCTAssertEqual(turn.webMode, .readLinks)
        XCTAssertEqual(turn.reasoning, "先查。再核对。")
        XCTAssertNotNil(turn.thinkingSeconds)
        XCTAssertEqual(turn.webSteps, [step])
        XCTAssertEqual(turn.webCitations, [citation])
        XCTAssertTrue(chat.markdown.contains("1. <" + url + ">"))
        XCTAssertFalse(chat.markdown.contains("opaque-fixture"))
        XCTAssertFalse(chat.markdown.contains("核对"))
        XCTAssertNil(chat.context(asking: "问题", includeFlashExtensions: false)[2].serverToolCalls)
        restored.draft = "请引用原文"
        restored.send(model: model, thinking: false)
        try await waitFor { self.service.requests.count == 2 }
        let second = service.requests[1]
        XCTAssertEqual(second.web, .off)
        XCTAssertEqual(second.messages.filter { $0.role == .assistant }, [
            .init(role: .assistant, content: "已查。", serverToolCalls: [step])
        ])
        restored.stop()
    }

    func testUnsupportedToolRequestKeepsDraftAndCreatesNoBillableTurn() async throws {
        workspace.draft = "问题"
        workspace.send(model: "deepseek-v4-pro", thinking: true, web: .smart)
        XCTAssertEqual(workspace.errorMessage, DeepSeekError.webUnsupported.localizedDescription)
        XCTAssertEqual(workspace.draft, "问题")
        XCTAssertTrue(service.requests.isEmpty)
        XCTAssertTrue(workspace.chats.isEmpty)
    }

    func testMissingKeyAndPastedKeyNeverStartOrPersistAChat() async throws {
        vault.key = nil
        XCTAssertFalse(workspace.configured)
        workspace.draft = "检查交付日期"
        workspace.send(model: model, thinking: false)
        XCTAssertTrue(workspace.showSettings)
        XCTAssertEqual(workspace.draft, "检查交付日期")
        try workspace.saveKey("fixture-key")
        XCTAssertTrue(workspace.configured)
        workspace.draft = "密钥为 fixture-key"
        workspace.send(model: model, thinking: false)
        let error = try XCTUnwrap(workspace.errorMessage)
        XCTAssertFalse(error.contains("fixture-key"))
        XCTAssertTrue(workspace.chats.isEmpty)
        XCTAssertNil(workspace.activeID)
        XCTAssertTrue(service.requests.isEmpty)
        XCTAssertTrue(try history.load().isEmpty)
        try workspace.removeKey()
        XCTAssertFalse(workspace.configured)
        XCTAssertNil(vault.key)
    }

    func testDeniedKeychainReadPreservesDraftUntilExplicitResend() async throws {
        let question = "核对交付期限"
        workspace.draft = question
        vault.readError = .system(errSecAuthFailed)
        workspace.send(model: model, thinking: false)
        XCTAssertEqual(workspace.errorMessage, "未获得钥匙串访问授权。")
        XCTAssertFalse(workspace.showSettings)
        XCTAssertEqual(workspace.draft, question)
        XCTAssertNil(workspace.activeID)
        XCTAssertTrue(workspace.chats.isEmpty)
        XCTAssertTrue(try history.load().isEmpty)
        XCTAssertTrue(service.requests.isEmpty)

        workspace.errorMessage = nil
        vault.readError = nil
        workspace.send(model: model, thinking: false)
        try await waitFor { !self.service.requests.isEmpty }
        let request = try XCTUnwrap(service.requests.first)
        XCTAssertEqual(request.messages.last, .init(role: .user, content: question))
        try await complete(request, answer: "两周")
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertTrue(workspace.draft.isEmpty)
        XCTAssertEqual(try history.load().first?.turns.map(\.question), [question])
    }

    func testOfflineFailureSurvivesRestartAndExplicitRetryReplacesIt() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DisconnectedProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let offline = Workspace(history: history, vault: vault, client: DeepSeekClient(session: session))
        let question = "汇总季度支出"
        offline.draft = question
        offline.send(model: model, thinking: true)
        try await waitFor { offline.activeID == nil }
        XCTAssertEqual(offline.current?.turns.last?.notice, DeepSeekError.network.localizedDescription)

        // The lazy workspace opens the same history with the controllable chat service.
        workspace.select(offline.currentID)
        XCTAssertEqual(workspace.current, offline.current)
        XCTAssertTrue(service.requests.isEmpty)
        let retry = try await send(question, retry: true)
        XCTAssertEqual(retry.messages.map(\.role), [.system, .latestReminder, .user])
        try await complete(retry, answer: "合计 30 元")
        let saved = try XCTUnwrap(history.load().first)
        XCTAssertEqual(saved.id, offline.currentID)
        XCTAssertEqual(saved.turns.map(\.answer), ["合计 30 元"])
        XCTAssertNil(saved.turns.last?.notice)
    }

    func testBalanceUsesEnteredOrStoredKeyWithoutChangingIt() async throws {
        _ = try await workspace.checkBalance(using: "  preview-key\n")
        _ = try await workspace.checkBalance(using: "  ")
        try workspace.removeKey()
        do {
            _ = try await workspace.checkBalance(using: "")
            XCTFail("A missing key should fail locally")
        } catch {
            XCTAssertEqual(error as? DeepSeekError, .invalidKey)
        }
        XCTAssertEqual(service.balanceKeys.withLock { $0 }, ["preview-key", "fixture-key"])
        XCTAssertTrue(service.requests.isEmpty)
    }

    func testStreamingAndRestartPersistUsageButKeepKeyOutOfHistory() async throws {
        let question = "复核金额\n已收款 10 元"
        workspace.draft = question
        workspace.flushDrafts()
        XCTAssertEqual(Workspace(history: history, vault: vault, client: service).draft, question)
        let request = try await send(question)
        XCTAssertEqual(request.key, vault.key)
        XCTAssertEqual(request.model, model)
        XCTAssertTrue(request.thinking)
        XCTAssertEqual(request.messages.first?.role, .system)
        XCTAssertEqual(workspace.draft, "")
        XCTAssertEqual(workspace.current?.title, "复核金额")
        XCTAssertNotNil(try history.load().first?.turns.first?.notice)
        request.sink.yield(.reasoning("核对"))
        try await waitFor { self.workspace.current?.turns.first?.reasoning == "核对" }
        let usage = DeepSeekUsage(promptTokens: 12, completionTokens: 3, totalTokens: 15)
        request.sink.yield(.text("共计"))
        request.sink.yield(.usage(usage))
        try await complete(request, answer: " 10 元")

        workspace.flushDrafts()
        let restored = Workspace(history: history, vault: vault, client: service)
        XCTAssertTrue(restored.draft.isEmpty)
        restored.select(workspace.currentID)
        XCTAssertTrue(restored.draft.isEmpty)
        XCTAssertEqual(restored.current, workspace.current)
        let turn = try XCTUnwrap(restored.current?.turns.first)
        XCTAssertEqual(turn.answer, "共计 10 元")
        XCTAssertEqual(turn.usage, usage)
        XCTAssertNil(turn.notice)
        let data = try Data(contentsOf: directory.appending(path: "conversations.json"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(try XCTUnwrap(vault.key)))
    }

    func testExistingChatsKeepDraftsSeparateAndOutOfSavedHistory() async throws {
        let first = try await send("第一份纪要")
        try await complete(first, answer: "已记录")
        let firstID = workspace.currentID
        workspace.draft = "first-private-draft"
        workspace.select()
        XCTAssertTrue(workspace.draft.isEmpty)

        let second = try await send("第二份纪要")
        try await complete(second, answer: "已核对")
        let secondID = workspace.currentID
        workspace.draft = "second-private-draft"
        workspace.select(firstID)
        XCTAssertEqual(workspace.draft, "first-private-draft")
        workspace.select(secondID)
        XCTAssertEqual(workspace.draft, "second-private-draft")

        // Force a normal history write while both drafts exist.
        workspace.rename(secondID, to: "已复核纪要")
        workspace.flushDrafts()
        let saved = try String(contentsOf: directory.appending(path: "conversations.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains("private-draft"))
        let reopened = Workspace(history: history, vault: vault, client: service)
        XCTAssertEqual(reopened.chats, workspace.chats)
        XCTAssertEqual(reopened.currentID, secondID)
        XCTAssertEqual(reopened.draft, "second-private-draft")
        for (id, text) in [(firstID, "first-private-draft"), (secondID, "second-private-draft")] {
            reopened.select(id)
            XCTAssertEqual(reopened.current?.id, id)
            XCTAssertEqual(reopened.draft, text)
            XCTAssertFalse(try XCTUnwrap(reopened.current?.markdown).contains("private-draft"))
        }
        XCTAssertEqual(service.requests.count, 2)
    }

    func testUnsentFirstMessageRestoresVerbatimUntilErased() async throws {
        let text = "  待核对\n\n第二项 📄\n"
        workspace.draft = text
        workspace.flushDrafts()
        let reopened = Workspace(history: history, vault: vault, client: service)
        XCTAssertNil(reopened.current)
        XCTAssertEqual(reopened.draft, text)
        XCTAssertTrue(try history.load().isEmpty)

        reopened.draft = ""
        reopened.flushDrafts()
        XCTAssertTrue(Workspace(history: history, vault: vault, client: service).draft.isEmpty)
        XCTAssertTrue(service.requests.isEmpty)
    }

    func testIdleAutosaveAndImmediateSwitchToTemporaryUseOnlyTheOrdinaryDraft() async throws {
        workspace.draft = "旧内容"
        workspace.draft = "新内容"
        let file = directory.appending(path: "drafts.json")
        try await waitFor { FileManager.default.fileExists(atPath: file.path) }
        XCTAssertEqual(Workspace(history: history, vault: vault, client: service).draft, "新内容")
        workspace.draft = "退出前的最后修改"
        workspace.select(temporary: true)
        workspace.draft = "temporary-only"
        let reopened = Workspace(history: history, vault: vault, client: service)
        XCTAssertEqual(reopened.draft, "退出前的最后修改")
        XCTAssertFalse(reopened.temporary)
        XCTAssertTrue(service.requests.isEmpty)
    }

    func testDeletingSelectedHistoryPreservesUnsentNewChat() async throws {
        let first = try await send("可删除")
        try await complete(first, answer: "收到")
        let id = workspace.currentID
        workspace.select()
        workspace.draft = "待办"
        workspace.select(id)
        workspace.delete(id)
        XCTAssertEqual(workspace.draft, "待办")
        XCTAssertEqual(Workspace(history: history, vault: vault, client: service).draft, "待办")
    }

    func testPastedKeySkipsOnlyItsOwnDraftAndEditingResumesSaving() async throws {
        let first = try await send("已有对话")
        try await complete(first, answer: "已记录")
        let id = workspace.currentID
        workspace.draft = "另一份草稿"
        workspace.select()
        let key = "sk-" + String(repeating: "a", count: 24)
        workspace.draft = "示例 " + key
        workspace.flushDrafts()
        XCTAssertTrue(workspace.draft.contains(key))
        XCTAssertTrue(workspace.errorMessage?.contains("暂停保存") == true)
        let saved = try String(contentsOf: directory.appending(path: "drafts.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains(key))
        let restored = Workspace(history: history, vault: vault, client: service)
        restored.select(id)
        XCTAssertEqual(restored.draft, "另一份草稿")
        workspace.draft = "task-123456789012345"
        workspace.flushDrafts()
        XCTAssertEqual(Workspace(history: history, vault: vault, client: service).draft, workspace.draft)
    }

    func testBlankDraftSurvivesVisitsToHistoryAndTemporaryChat() async throws {
        let first = try await send("已有记录")
        try await complete(first, answer: "已答")
        let id = workspace.currentID
        workspace.select()
        workspace.draft = "未发送的材料"
        workspace.select(id)
        XCTAssertTrue(workspace.draft.isEmpty)
        workspace.select(temporary: true)
        XCTAssertTrue(workspace.draft.isEmpty)
        workspace.draft = "temporary-private-draft"
        workspace.flushDrafts()
        let archive = try String(contentsOf: directory.appending(path: "drafts.json"), encoding: .utf8)
        XCTAssertFalse(archive.contains("temporary-private-draft"))
        let reopened = Workspace(history: history, vault: vault, client: service)
        XCTAssertFalse(reopened.temporary)
        if reopened.current != nil { reopened.select() }
        XCTAssertEqual(reopened.draft, "未发送的材料")
        workspace.select()
        XCTAssertEqual(workspace.draft, "未发送的材料")
        XCTAssertNil(workspace.current)
        workspace.select()
        XCTAssertTrue(workspace.draft.isEmpty)
        workspace.flushDrafts()
        XCTAssertTrue(Workspace(history: history, vault: vault, client: service).draft.isEmpty)
        XCTAssertEqual(try history.load().count, 1)
    }

    func testTemporaryChatStaysInMemoryAndCancelsOnExit() async throws {
        let now = try shanghaiTime("2026-12-19T17:14:00Z")
        workspace = Workspace(history: history, vault: vault, client: service, requestTime: { now })
        workspace.select(temporary: true)
        workspace.draft = "临时草稿"
        workspace.flushDrafts()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let first = try await send("现在的北京时间")
        XCTAssertTrue(try XCTUnwrap(first.messages.first?.content).contains("2026-12-20 01:14:00"))
        try await complete(first, answer: "临时回答")
        XCTAssertEqual(workspace.current?.turns.first?.answer, "临时回答")
        XCTAssertEqual(workspace.current?.turns.first?.requestTime?.date, now.date)
        let next = try await send("临时追问")
        XCTAssertEqual(Array(next.messages.dropFirst()), [
            .init(role: .latestReminder, content: now.reminder), .init(role: .user, content: "现在的北京时间"),
            .init(role: .assistant, content: "临时回答"),
            .init(role: .latestReminder, content: now.reminder), .init(role: .user, content: "临时追问")
        ])
        workspace.select()
        try await waitFor { self.service.cancellations == 1 }
        XCTAssertNil(workspace.activeID)
        XCTAssertNil(workspace.current)
        XCTAssertTrue(workspace.chats.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testContextExcludesFailuresAndExportOmitsReasoning() async throws {
        let first = try await send("原文是什么")
        first.sink.yield(.reasoning("隐藏思考"))
        try await complete(first, answer: "第 8 条")
        let failed = try await send("是否有例外")
        failed.sink.yield(.text("未完成内容"))
        failed.sink.finish(throwing: DeepSeekError.interrupted)
        try await waitFor { self.workspace.activeID == nil }

        let next = try await send("解释第 8 条")
        XCTAssertEqual(next.messages.map(\.role), [.system, .latestReminder, .user, .assistant, .latestReminder, .user])
        XCTAssertEqual(next.messages.filter { $0.role == .user || $0.role == .assistant }, [
            .init(role: .user, content: "原文是什么"), .init(role: .assistant, content: "第 8 条"),
            .init(role: .user, content: "解释第 8 条")
        ])
        try await complete(next, answer: "最终答案")
        let markdown = try XCTUnwrap(workspace.current?.markdown)
        XCTAssertTrue(markdown.contains("原文是什么"))
        XCTAssertTrue(markdown.contains("最终答案"))
        XCTAssertTrue(markdown.contains(DeepSeekError.interrupted.localizedDescription))
        XCTAssertFalse(markdown.contains("隐藏思考"))
        XCTAssertFalse(markdown.contains(try XCTUnwrap(vault.key)))
    }

    func testRetryReplacesFailureAndRespectsUnsentDraft() async throws {
        let failed = try await send("请核对")
        failed.sink.finish(throwing: DeepSeekError.http(429))
        try await waitFor { self.workspace.activeID == nil }
        XCTAssertEqual(workspace.current?.turns.last?.notice, DeepSeekError.http(429).localizedDescription)
        workspace.draft = "下次再问"
        let retry = try await send("请核对", retry: true)
        XCTAssertEqual(retry.messages.map(\.role), [.system, .latestReminder, .user])
        XCTAssertEqual(retry.messages.last, failed.messages.last)
        try await complete(retry, answer: "已核对")
        XCTAssertEqual(workspace.draft, "下次再问")
        XCTAssertEqual(workspace.current?.turns.count, 1)
        XCTAssertNil(workspace.current?.turns.last?.notice)
        XCTAssertEqual(try history.load().first?.turns.last?.answer, "已核对")
        workspace.flushDrafts()
        let reopened = Workspace(history: history, vault: vault, client: service)
        reopened.select(workspace.currentID)
        XCTAssertEqual(reopened.draft, "下次再问")
    }

    func testSwitchingKeepsReplyBoundToOriginalChatAndStopPreventsLateWrites() async throws {
        let request = try await send("第一份材料")
        let firstID = workspace.currentID
        workspace.select()
        workspace.draft = "第二份材料"
        workspace.send(model: model, thinking: false)
        XCTAssertEqual(workspace.activeID, firstID)
        XCTAssertEqual(workspace.draft, "第二份材料")
        try await complete(request, answer: "第一份批注")
        XCTAssertNil(workspace.current)
        XCTAssertEqual(service.requests.count, 1)
        let second = try await send("第二份材料")
        second.sink.yield(.text("部分批注"))
        try await waitFor { self.workspace.current?.turns.last?.answer == "部分批注" }
        workspace.stop()
        try await waitFor { self.service.cancellations == 1 }
        second.sink.yield(.text("迟到的增量"))
        XCTAssertNil(workspace.activeID)
        XCTAssertEqual(try history.load().first?.turns.last?.answer, "部分批注")
        XCTAssertNotNil(workspace.current?.turns.last?.notice)
        workspace.select(firstID)
        XCTAssertEqual(workspace.current?.turns.last?.answer, "第一份批注")
        XCTAssertFalse(try XCTUnwrap(workspace.current?.markdown).contains("第二份材料"))
    }

    func testRenameDeleteAndClearPreserveKey() async throws {
        let first = try await send("合同")
        try await complete(first, answer: "批注")
        let id = workspace.currentID
        workspace.rename(id, to: "  合同甲  ")
        workspace.rename(id, to: "  ")
        XCTAssertEqual(try history.load().first?.title, "合同甲")
        workspace.draft = "kept-draft"
        workspace.select()
        _ = try await send("还在分析")
        workspace.draft = "deleted-draft"
        workspace.flushDrafts()
        workspace.delete(workspace.currentID)
        try await waitFor { self.service.cancellations == 1 }
        XCTAssertEqual(try history.load().map(\.id), [id])
        XCTAssertNil(workspace.current)
        workspace.flushDrafts()
        let file = directory.appending(path: "drafts.json")
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("deleted-draft"))
        let reopened = Workspace(history: history, vault: vault, client: service)
        reopened.select(id)
        XCTAssertEqual(reopened.draft, "kept-draft")
        workspace.draft = "new-draft"
        workspace.flushDrafts()
        workspace.clearAll()
        workspace.flushDrafts()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(Workspace(history: history, vault: vault, client: service).draft.isEmpty)
        XCTAssertTrue(try history.load().isEmpty)
        XCTAssertTrue(workspace.configured)
        XCTAssertNotNil(vault.key)
    }

    func testCorruptArchivePreventsReplacementAndUnintendedAPICall() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "conversations.json")
        let original = Data("invalid".utf8)
        try original.write(to: file)
        XCTAssertNotNil(workspace.errorMessage)
        workspace.draft = "新问题"
        workspace.send(model: model, thinking: true)
        XCTAssertNil(workspace.activeID)
        XCTAssertTrue(service.requests.isEmpty)
        XCTAssertEqual(workspace.draft, "新问题")
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testEmptyFilteredAndTruncatedRepliesNeverBecomeContext() async throws {
        var chat = Conversation(id: UUID(), question: "审查")
        for reason in ["stop", "content_filter", "length", "insufficient_system_resource", "aborted"] {
            var turn = Turn(question: "审查", model: model, thinking: false)
            turn.answer = reason == "stop" ? "" : "不完整"
            turn.finish(reason)
            XCTAssertNotNil(turn.notice)
            chat.turns.append(turn)
        }
        let messages = chat.context(asking: "再问")
        XCTAssertEqual(messages.map(\.role), [.system, .latestReminder, .user])
        XCTAssertEqual(messages.last, .init(role: .user, content: "再问"))
    }

    func testHistoryGroupsUseCalendarBoundariesThroughDaylightSavingTime() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9)))
        var chat = Conversation(id: UUID(), question: "历史")
        for (offset, label) in [(0, "今天"), (1, "昨天"), (2, "近 7 天"), (7, "近 30 天"), (30, "2026 年 2 月")] {
            chat.updatedAt = try XCTUnwrap(calendar.date(byAdding: .day, value: -offset, to: today))
            XCTAssertEqual(chat.groupLabel(now: today, calendar: calendar), label)
        }
    }
}

private final class MemoryVault: KeyStore {
    var key: String? = "fixture-key"
    var readError: LocalKeychainError?
    func read() throws -> String? {
        if let readError { throw readError }
        return key
    }
    func save(_ key: String) { self.key = key }
    func remove() { key = nil }
}

private final class DisconnectedProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

private final class OfflineChat: ChatService {
    typealias Stream = AsyncThrowingStream<DeepSeekEvent, Error>
    struct Request: Sendable {
        let key: String
        let model: String
        let thinking: Bool
        let web: WebMode
        let messages: [DeepSeekMessage]
        let sink: Stream.Continuation
    }

    private let calls = OSAllocatedUnfairLock(initialState: [Request]())
    private let cancelled = OSAllocatedUnfairLock(initialState: 0)
    let balanceKeys = OSAllocatedUnfairLock(initialState: [String]())
    var requests: [Request] { calls.withLock { $0 } }
    var cancellations: Int { cancelled.withLock { $0 } }

    func stream(apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage], web: WebMode, title: Bool) -> Stream {
        let (stream, sink) = Stream.makeStream()
        sink.onTermination = { [cancelled] termination in
            if case .cancelled = termination { cancelled.withLock { $0 += 1 } }
        }
        let request = Request(key: apiKey, model: model, thinking: thinking, web: web, messages: messages, sink: sink)
        calls.withLock { $0.append(request) }
        return stream
    }

    func balance(apiKey: String) async throws -> DeepSeekBalance {
        balanceKeys.withLock { $0.append(apiKey) }
        return DeepSeekBalance(isAvailable: true, balances: [])
    }
}
