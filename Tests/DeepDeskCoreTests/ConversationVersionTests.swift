import XCTest
@testable import DeepDeskCore

final class ConversationVersionTests: XCTestCase {
    private func turn(_ question: String, files: [ChatFile] = []) -> Turn {
        var turn = Turn(question: question, model: "deepseek-flash", thinking: false, files: files)
        turn.answer = "\(question)的回答"
        turn.finish("stop")
        return turn
    }

    private func reload(_ chat: Conversation) throws -> Conversation {
        try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(chat))
    }

    func testLegacyConversationHasOnePathWithoutVersionMetadata() throws {
        let data = Data("""
        {"id":"\(UUID())","title":"原有记录","updatedAt":42,"turns":[
          {"id":"\(UUID())","question":"问题","model":"deepseek-flash","thinking":false,"answer":"回答","reasoning":""}
        ]}
        """.utf8)
        var chat = try JSONDecoder().decode(Conversation.self, from: data)
        let first = try XCTUnwrap(chat.turns.first)
        XCTAssertTrue(chat.versions.isEmpty)
        XCTAssertEqual(chat.savedTurnCount, 1)
        XCTAssertFalse(chat.switchVersion(of: first.id, to: 0))
        XCTAssertFalse(chat.startVersion(of: UUID()))
        XCTAssertTrue(chat.startVersion(of: first.id))
        XCTAssertTrue(chat.turns.isEmpty)
        let other = turn("新问题")
        chat.turns.append(other)
        chat = try reload(chat)
        XCTAssertEqual(chat.versions, [other.id: TurnVersion(index: 1, count: 2)])
        XCTAssertTrue(chat.switchVersion(of: other.id, to: 0))
        XCTAssertEqual(chat.turns, [first])
    }

    func testCreatingFromAnOlderVersionAppendsAndPreservesEveryContinuation() throws {
        let root = turn("共同前缀"), a = turn("旧问题"), tailA = turn("原后续")
        let b = turn("修订问题"), tailB = turn("修订后续"), c = turn("再次修订")
        var chat = Conversation(id: UUID(), question: root.question)
        chat.turns = [root, a, tailA]
        XCTAssertTrue(chat.startVersion(of: a.id))
        XCTAssertEqual(chat.turns, [root])
        let context = chat.context(asking: b.question, includeFlashExtensions: false)
        XCTAssertEqual(context.dropFirst().map(\.content), [root.question, root.answer, b.question])
        chat.turns += [b, tailB]
        XCTAssertFalse(chat.markdown.contains(tailA.question))
        XCTAssertTrue(chat.switchVersion(of: b.id, to: 0))
        XCTAssertEqual(chat.turns, [root, a, tailA])
        XCTAssertTrue(chat.startVersion(of: a.id))
        chat.turns.append(c)
        XCTAssertEqual(chat.versions, [c.id: TurnVersion(index: 2, count: 3)])

        let before = chat
        XCTAssertFalse(chat.switchVersion(of: a.id, to: 0))
        XCTAssertFalse(chat.startVersion(of: b.id))
        for index in [-1, 2, 3, Int.max] {
            XCTAssertFalse(chat.switchVersion(of: c.id, to: index))
        }
        XCTAssertEqual(chat, before)
        let paths = [[root, a, tailA], [root, b, tailB], [root, c]]
        for index in [0, 2, 1, 0, 1, 2] {
            let id = try XCTUnwrap(chat.turns.dropFirst().first).id
            XCTAssertTrue(chat.switchVersion(of: id, to: index))
            chat = try reload(chat)
            XCTAssertEqual(chat.turns, paths[index])
            XCTAssertEqual(chat.versions, [paths[index][1].id: TurnVersion(index: index, count: 3)])
            XCTAssertEqual(chat.savedTurnCount, 6)
        }
    }

    func testNestedBranchesRememberTheirOwnSelectionAfterSwitchingAncestors() throws {
        let a = turn("合同"), a0 = turn("交期"), a1 = turn("付款"), followUp = turn("尾款")
        let b = turn("财报"), b0 = turn("现金流"), b1 = turn("增长率")
        var chat = Conversation(id: UUID(), question: a.question)
        chat.turns = [a, a0]
        XCTAssertTrue(chat.startVersion(of: a0.id))
        chat.turns += [a1, followUp]
        XCTAssertTrue(chat.startVersion(of: a.id))
        chat.turns += [b, b0]
        XCTAssertTrue(chat.startVersion(of: b0.id))
        chat.turns.append(b1)
        XCTAssertTrue(chat.switchVersion(of: b1.id, to: 0))
        chat = try reload(chat)
        let first = TurnVersion(index: 0, count: 2), second = TurnVersion(index: 1, count: 2)
        XCTAssertEqual(chat.versions, [b.id: second, b0.id: first])
        XCTAssertTrue(chat.switchVersion(of: b.id, to: 0))
        XCTAssertEqual(chat.turns, [a, a1, followUp])
        XCTAssertEqual(chat.versions, [a.id: first, a1.id: second])
        XCTAssertTrue(chat.switchVersion(of: a1.id, to: 0))
        XCTAssertTrue(chat.switchVersion(of: a.id, to: 1))
        XCTAssertEqual(chat.turns, [b, b0])
        XCTAssertEqual(chat.versions, [b.id: second, b0.id: first])
        XCTAssertTrue(chat.switchVersion(of: b.id, to: 0))
        XCTAssertEqual(chat.turns, [a, a0])
        XCTAssertEqual(chat.versions, [a.id: first, a0.id: first])
        XCTAssertEqual(chat.savedTurnCount, 7)
    }

    func testFilesAreCountedOnceAndRemovedAcrossNestedHiddenPaths() throws {
        func file(_ id: String) -> ChatFile {
            ChatFile(id: id, filename: "\(id).pdf", bytes: 1, purpose: .textRecognition, createdAt: 1)
        }
        let shared = file("shared"), hidden = file("hidden")
        let a = turn("原问题"), a0 = turn("文档", files: [shared, hidden])
        let a1 = turn("文档修订", files: [shared]), b = turn("新问题", files: [shared])
        var chat = Conversation(id: UUID(), question: a.question)
        chat.turns = [a, a0]
        XCTAssertTrue(chat.startVersion(of: a0.id))
        chat.turns.append(a1)
        XCTAssertTrue(chat.startVersion(of: a.id))
        chat.turns.append(b)
        XCTAssertEqual(chat.referenceFiles, [shared])
        XCTAssertEqual(chat.allFiles, [shared, hidden])
        chat.removeFileFromAllVersions(shared.id)
        chat = try reload(chat)
        XCTAssertTrue(chat.referenceFiles.isEmpty)
        XCTAssertEqual(chat.allFiles, [hidden])
        XCTAssertTrue(chat.switchVersion(of: b.id, to: 0))
        XCTAssertTrue(chat.referenceFiles.isEmpty)
        XCTAssertTrue(chat.switchVersion(of: a1.id, to: 0))
        XCTAssertEqual(chat.referenceFiles, [hidden])
    }
}
