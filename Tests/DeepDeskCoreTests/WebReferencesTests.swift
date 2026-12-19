import XCTest
@testable import DeepDeskCore

final class WebReferencesTests: XCTestCase {
    private let a = "https://example.org/abc"
    private let b = "https://example.org/def"
    private let c = "http://example.org/ghi"

    private func cite(_ url: String, _ end: Int, start: Int = 0) -> WebCitation {
        WebCitation(url: url, startIndex: start, endIndex: end)
    }

    func testReferencesAreUniqueCitationsFirstWithPageAndSearchMetadata() {
        var turn = Turn(question: "复核资料", model: "deepseek-flash", thinking: true)
        turn.webCitations = [cite(b, 1), cite(a, 1), cite(b, 2)]
        turn.webSteps = [WebStep(index: 0, calls: [
            WebCall(index: 0, id: "s", type: "deepseek_web_search", kind: "search",
                    action: WebAction(type: "search"), status: "completed", sources: [
                        WebSource(url: c, title: "补充材料"), WebSource(url: a, title: "公告", snippet: "资料一"),
                        WebSource(url: a), WebSource(url: "file:///private", title: "本机")
                    ]),
            WebCall(index: 1, id: "r", type: "deepseek_read_url", kind: "read_link",
                    action: WebAction(type: "read_link", url: b), status: "completed",
                    page: WebSource(url: b, title: "财报"), signature: "private-fixture"),
            WebCall(index: 2, id: "f", type: "deepseek_read_url", kind: "read_link",
                    action: WebAction(type: "read_link"), status: "failed",
                    page: WebSource(url: "https://example.org/failed"))
        ])]
        let references = turn.webReferences
        XCTAssertEqual(references.map(\.url.absoluteString), [b, a, c])
        XCTAssertEqual(references.map(\.number), [1, 2, nil])
        XCTAssertEqual(references.map(\.isCited), [true, true, false])
        XCTAssertEqual(references.map(\.title), ["财报", "公告", "补充材料"])
        XCTAssertEqual(references[1].snippet, "资料一")
    }

    func testPublicationDayStaysInSourceZoneAcrossArchiveAndCitationMerge() throws {
        var turn = Turn(question: "今天日期", model: "deepseek-flash", thinking: false, web: .smart)
        turn.webCitations = [cite(b, 1), cite(a, 2)]
        turn.webSteps = [WebStep(index: 0, calls: [
            WebCall(index: 0, id: "s", type: "deepseek_web_search", kind: "search",
                    action: WebAction(type: "search"), status: "completed", sources: [
                        WebSource(url: a, publishedAt: "2026-07-13T23:59:59.123-07:00"),
                        WebSource(url: a), WebSource(url: c, publishedAt: "2024-02-29T00:00:00Z")
                    ]),
            WebCall(index: 1, id: "r", type: "deepseek_read_url", kind: "read_link",
                    action: WebAction(type: "read_link", url: b), status: "completed",
                    page: WebSource(url: b, publishedAt: "2026-12-20"))
        ])]
        let saved = try JSONDecoder().decode(Turn.self, from: JSONEncoder().encode(turn))
        XCTAssertEqual(saved.webReferences.map(\.publicationDate), ["2026-12-20", "2026-07-13", "2024-02-29"])
    }

    func testPublicationDayIgnoresMissingMalformedOrConflictingMetadata() {
        let invalid: [String?] = [
            nil, "", "今天", "2026-02-29", "2026-07-13 其他文字", "2026-12-20T24:00:00Z", "2026-12-20T12:34:56+25:00"
        ]
        let sources = invalid.enumerated().map {
            WebSource(url: a + "/\($0.offset)", title: "2026-07-13 黄历", publishedAt: $0.element)
        } + ["2026-07-13", "2026-12-20", "2026-12-20"].map { WebSource(url: b, publishedAt: $0) }
        let call = WebCall(index: 0, id: "s", type: "deepseek_web_search", kind: "search",
                           action: WebAction(type: "search"), status: "completed", sources: sources)
        let references = WebReference.collect([], steps: [WebStep(index: 0, calls: [call])])
        XCTAssertEqual(references.count, invalid.count + 1)
        XCTAssertTrue(references.allSatisfy { $0.publicationDate == nil })
    }

    func testScalarPositionsAndRepeatedSourcesKeepTheSameNumbers() throws {
        let source = "😀数据。结论。"
        let citations = [cite(a, 4), cite(a, 4), cite(b, 4), cite(a, 7, start: 4)]
        let result = AnswerBlock.parse(source, citations: citations)
        guard case let .paragraph(value) = result.first?.kind else { return XCTFail() }
        XCTAssertEqual(String(value.characters), "😀数据。 1  2 结论。 1 ")
        XCTAssertEqual(value.runs.compactMap { $0[WebCitationMark.self] }, [1, 2, 1])
        XCTAssertEqual(value.runs.compactMap { $0.link?.absoluteString }, [a, b, a])
    }

    func testMalformedPositionsAndNonWebSchemesNeverAddLinks() {
        let raw = "e\u{301}。"
        let unsafe = ["file:///tmp/abc", "app://open", "javascript:alert(1)", "/local",
                      "data:image/jpeg;base64,abc", "https://", "https://account@example.org/",
                      "https://example.org/\nmore", "https://example.org\\other"]
        for url in unsafe { XCTAssertNil(WebReference.destination(url), url) }
        let citations = unsafe.map { cite($0, 3) } + [
            cite(a, 1), cite(a, 3, start: 1), cite(a, -1), cite(a, 3, start: 3),
            cite(a, 3, start: -1), cite(a, .max)
        ]
        XCTAssertEqual(AnswerBlock.parse(raw, citations: citations), AnswerBlock.parse(raw))
        XCTAssertEqual(WebReference.collect(citations).map(\.url.absoluteString), [a])
    }

    func testStrongAndChineseLabelsKeepTheirFormattingWithCitations() {
        for source in ["**需复核**", "**结论：**需复核"] {
            let result = AnswerBlock.parse(source, citations: [cite(a, source.unicodeScalars.count)])
            guard case let .paragraph(body) = result.first?.kind else { return XCTFail() }
            XCTAssertTrue(body.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
            XCTAssertEqual(body.runs.last?.link?.absoluteString, a)
            XCTAssertEqual(String(body.characters), source.replacingOccurrences(of: "**", with: "") + " 1 ")
        }
    }

    func testMarkdownAndMathAreNotRewritten() {
        let before = "**数据**与 $x_1$ 对应。"
        let answer = before + "后续。"
        let end = before.unicodeScalars.count
        let result = AnswerBlock.parse(answer, citations: [cite(b, end)])
        guard case let .paragraph(body) = result.first?.kind else { return XCTFail() }
        XCTAssertEqual(String(body.characters), "数据与 x₁ 对应。 1 后续。")
        XCTAssertTrue(body.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        XCTAssertEqual(body.runs.compactMap { $0.link?.absoluteString }, [b])

        for (raw, offset) in [("~~~text\n内容\n~~~", 9), ("`code`", 3), ("[链接](https://example.org)", 3),
                              ("[链接](https://example.org)", 18), ("$$x_i = 2$$", 5), ("行内 $x_i$", 5)] {
            XCTAssertEqual(AnswerBlock.parse(raw, citations: [cite(a, offset)]), AnswerBlock.parse(raw), raw)
        }
    }
}
