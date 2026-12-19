import CoreGraphics
import CoreText
import XCTest
@testable import DeepDeskCore

final class DocumentReaderTests: XCTestCase {
    private func file(_ ext: String, _ contents: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString).appendingPathExtension(ext)
        try contents.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func expectError(_ expected: DocumentReader.ReadError, at url: URL) async {
        do {
            _ = try await DocumentReader.read(url)
            XCTFail("Import unexpectedly succeeded")
        } catch {
            XCTAssertEqual(error as? DocumentReader.ReadError, expected)
            XCTAssertFalse(error.localizedDescription.contains(url.lastPathComponent))
        }
    }

    func testPreservesMarkdownAndCSV() async throws {
        let text = "# 费用\n  合计,1.50\r\n"
        let data = Data(text.utf8)
        for (ext, bytes) in [
            ("TXT", data), ("md", Data([0xEF, 0xBB, 0xBF]) + data),
            ("markdown", data), ("csv", try XCTUnwrap(text.data(using: .utf16)))
        ] {
            let result = try await DocumentReader.read(file(ext, bytes))
            XCTAssertEqual(result, text)
        }
    }

    func testInvalidOrIncompleteTextNeverReturnsPartialContent() async throws {
        try await expectError(.encoding, at: file("txt", Data([0x61, 0xFF])))
        try await expectError(.encoding, at: file("csv", Data([0xFF, 0xFE, 0x61, 0x00, 0x62])))
        try await expectError(.encoding, at: file("txt", Data([0x00, 0x41])))
        try await expectError(.empty, at: file("md", Data("\t\n  ".utf8)))
        try await expectError(.unsupported, at: file("docx", Data()))
        await expectError(.unsupported, at: URL(string: "https://example.invalid/sample.pdf")!)
    }

    func testByteAndCharacterLimits() async throws {
        let atLimit = String(repeating: "汉", count: 50_000)
        let result = try await DocumentReader.read(file("txt", Data(atLimit.utf8)))
        XCTAssertEqual(result, atLimit)
        try await expectError(.tooLong, at: file("txt", Data((atLimit + "字").utf8)))
        let oversized = Data(repeating: 65, count: 10 * 1024 * 1024 + 1)
        try await expectError(.tooLarge, at: file("txt", oversized))
    }

    func testMaintainsPageReferences() async throws {
        let result = try await DocumentReader.read(pdf(["Clause A", "Clause B"]))
        XCTAssertEqual(result, "【第 1 页】\nClause A\n\n【第 2 页】\nClause B")
    }

    func testEmptyPageDoesNotSilentlyDisappear() async throws {
        try await expectError(.noTextOnPage(2), at: pdf(["Clause A", "", "Clause B"]))
        try await expectError(.tooManyPages, at: pdf(Array(repeating: "", count: 201)))
    }

    private func pdf(_ pages: [String]) throws -> URL {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 240, height: 120)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        for page in pages {
            context.beginPDFPage(nil)
            if !page.isEmpty {
                let string = NSAttributedString(
                    string: page, attributes: [.init(kCTFontAttributeName as String): font]
                )
                context.textPosition = CGPoint(x: 10, y: 70)
                CTLineDraw(CTLineCreateWithAttributedString(string), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return try file("pdf", data as Data)
    }
}
