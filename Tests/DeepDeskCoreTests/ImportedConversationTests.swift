import CoreGraphics
import CoreText
import XCTest
@testable import DeepDeskCore

@MainActor
final class ImportedConversationTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testPDFPageMarkersRemainInQuestionButNotInTitle() async throws {
        let url = folder.appending(path: "fixture.pdf")
        var box = CGRect(x: 0, y: 0, width: 240, height: 120)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        for line in ["Orchid Supply Agreement", "Clause A"] {
            pdf.beginPDFPage(nil)
            let text = NSAttributedString(string: line, attributes: [.init(kCTFontAttributeName as String): font])
            pdf.textPosition = CGPoint(x: 10, y: 70)
            CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        try await checkImport(url, expected: "【第 1 页】\nOrchid Supply Agreement\n\n【第 2 页】\nClause A",
                              title: "Orchid Supply Agreement")
    }

    func testNewTextImportsKeepDistinctTitlesAcrossRestarts() async throws {
        for (name, text, title) in [
            ("a.txt", "星河项目纪要\n已核对预算", "星河项目纪要"),
            ("b.md", "# 星河项目纪要\n- 跟进交付", "星河项目纪要（2）"),
            ("c.csv", "费用类别,金额\r\n差旅,12", "费用类别,金额")
        ] {
            let url = folder.appending(path: name)
            try Data(text.utf8).write(to: url)
            try await checkImport(url, expected: text, title: title, prefix: OfficeTemplate.report.prompt)
        }
    }

    private func checkImport(_ url: URL, expected: String, title: String, prefix: String = "") async throws {
        let history = LocalHistoryStore<Conversation>(directory: folder.appending(path: "history"))
        let workspace = Workspace(history: history, vault: Echo(), client: Echo())
        let text = try await DocumentReader.read(url)
        // Mirror ComposerView's append action after accepting the review unchanged.
        workspace.draft = prefix
        workspace.draft += (workspace.draft.isEmpty ? "" : "\n\n") + "【材料】\n" + text
        let question = (prefix.isEmpty ? "" : prefix + "\n\n") + "【材料】\n" + expected
        workspace.send(model: DeepSeekClient.models[0], thinking: false)
        XCTAssertEqual(workspace.current?.title, title)
        let deadline = ContinuousClock.now + .seconds(3)
        while workspace.activeID != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertNil(workspace.activeID)
        let reopened = Workspace(history: history, vault: Echo(), client: Echo())
        XCTAssertEqual(reopened.chats, workspace.chats)
        reopened.select(workspace.currentID)
        let turn = try XCTUnwrap(reopened.current?.turns.first)
        XCTAssertEqual(turn.question, question)
        XCTAssertEqual(turn.answer, question)
        XCTAssertNil(turn.notice)
    }
}

/// Echo the actual request content to verify what left the workspace without a network connection.
private struct Echo: KeyStore, ChatService {
    func read() -> String? { "fixture-key" }
    func save(_ key: String) { XCTFail("Unexpected key change") }
    func remove() { XCTFail("Unexpected key deletion") }
    func balance(apiKey: String) async throws -> DeepSeekBalance { throw DeepSeekError.interrupted }
    func stream(apiKey: String, model: String, thinking: Bool, messages: [DeepSeekMessage], web: WebMode, title: Bool) -> AsyncThrowingStream<DeepSeekEvent, Error> {
        AsyncThrowingStream { sink in
            sink.yield(.text(messages.last?.content ?? ""))
            sink.yield(.finished("stop"))
            sink.finish()
        }
    }
}
