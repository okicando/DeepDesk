import XCTest
@testable import DeepDeskCore

final class DeepSeekFilesTests: XCTestCase {
    private func fixture(_ name: String = "合同.pdf", data: Data = Data("%PDF-fixture".utf8)) throws -> URL {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: name)
        try data.write(to: file)
        return file
    }

    private func offlineClient() -> DeepSeekClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FilesFixture.self]
        let session = URLSession(configuration: config)
        addTeardownBlock { session.invalidateAndCancel() }
        return DeepSeekClient(session: session)
    }

    func testResolutionAndLimits() throws {
        for ext in ["PDF", "doc", "docx", "ppt", "PPTX", "png", "JPG", "jpeg", "gif", "WEBP", "bmp", "tiff"] {
            XCTAssertEqual(try FilePurpose.resolve(filename: "材料." + ext, richLayout: true), .richLayoutRecognition)
            XCTAssertEqual(try FilePurpose.resolve(filename: "材料." + ext, richLayout: false), .textRecognition)
        }
        for ext in ["TXT", "md", "csv", "json", "swift", "xlsx", "xls", "EPUB", "MOBI"] {
            XCTAssertEqual(try FilePurpose.resolve(filename: "附件." + ext, richLayout: true), .userData)
        }
        for name in ["", "文档", "a.azw3", "a.zip", "a\r\nb.pdf", "../a.txt", String(repeating: "字", count: 170) + ".md"] {
            XCTAssertThrowsError(try FilePurpose.resolve(filename: name, richLayout: true))
        }
        XCTAssertEqual(FilePurpose.userData.maxBytes, 32 * 1_048_576)
        XCTAssertEqual(FilePurpose.textRecognition.maxBytes, 100 * 1_048_576)
        XCTAssertEqual(FilePurpose.richLayoutRecognition.maxBytes, 100 * 1_048_576)
    }

    func testMultipartContainsOnlyBasenameAndOriginalBytesWithPurposeBeforeFile() throws {
        let payload = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0) })
        let source = try fixture("合同 \"A\".pdf", data: payload)
        let body = try MultipartFile(url: source, purpose: .richLayoutRecognition, expiresAfter: 3600)
        defer { body.remove() }
        let bytes = try Data(contentsOf: body.url)
        let boundary = "--" + body.boundary
        let prefix = [
            boundary, "Content-Disposition: form-data; name=\"purpose\"", "", "rich_layout_recognition",
            boundary, "Content-Disposition: form-data; name=\"expires_after[anchor]\"", "", "created_at",
            boundary, "Content-Disposition: form-data; name=\"expires_after[seconds]\"", "", "3600",
            boundary, "Content-Disposition: form-data; name=\"file\"; filename=\"合同 %22A%22.pdf\"",
            "Content-Type: application/pdf", "", ""
        ].joined(separator: "\r\n")
        let expected = Data(prefix.utf8) + payload + Data(("\r\n" + boundary + "--\r\n").utf8)
        XCTAssertEqual(bytes, expected)
        body.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: body.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testRejectsOversizeEmptyRemoteAndPurposeMismatchBeforeUpload() throws {
        let file = try fixture("table.xlsx", data: Data())
        func prepare(_ url: URL, _ purpose: FilePurpose = .userData, _ seconds: Int = 3600) throws {
            let body = try MultipartFile(url: url, purpose: purpose, expiresAfter: seconds)
            body.remove()
        }
        XCTAssertThrowsError(try prepare(file)) { XCTAssertEqual($0 as? FileServiceError, .empty) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(FilePurpose.userData.maxBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try prepare(file)) { XCTAssertEqual($0 as? FileServiceError, .tooLarge(32)) }
        XCTAssertThrowsError(try prepare(file, .textRecognition)) { XCTAssertEqual($0 as? FileServiceError, .unsupported) }
        let remote = try XCTUnwrap(URL(string: "https://example.org/report.txt"))
        XCTAssertThrowsError(try prepare(remote)) { XCTAssertEqual($0 as? DeepSeekError, .invalidRequest) }
        for seconds in [0, 3599, 2_592_001] {
            XCTAssertThrowsError(try prepare(file, .userData, seconds)) { XCTAssertEqual($0 as? DeepSeekError, .invalidRequest) }
        }
    }

    func testUploadReceivesParsedFileAndDeleteValidatesConfirmation() async throws {
        let client = offlineClient()
        let url = try fixture()
        let file = try await client.uploadFile(apiKey: "success", url: url, purpose: .textRecognition, expiresAfter: 2_592_000)
        XCTAssertEqual(file, ChatFile(id: "file-api-demo", filename: "合同.pdf", bytes: 12, purpose: .textRecognition,
                                     createdAt: 1_700_000_000, expiresAt: 1_702_592_000))
        let archived = try JSONEncoder().encode(file)
        XCTAssertEqual(try JSONDecoder().decode(ChatFile.self, from: archived), file)
        try await client.deleteFile(apiKey: "success", id: file.id)
        try await client.deleteFile(apiKey: "expired", id: file.id)
        do {
            try await client.deleteFile(apiKey: "wrong-id", id: file.id)
            XCTFail("Accepted a different deletion receipt")
        } catch {
            XCTAssertEqual(error as? DeepSeekError, .invalidResponse)
        }
        for id in ["", "../x", "file-api-a/b", "file-api-%2F", "file-api-x?q=1"] {
            do {
                try await client.deleteFile(apiKey: "no-request", id: id)
                XCTFail("Accepted an invalid file ID")
            } catch {
                XCTAssertEqual(error as? DeepSeekError, .invalidRequest)
            }
        }
    }

    func testFailuresAreActionableAndDoNotExposeFilePathsOrResponses() async throws {
        let client = offlineClient()
        let url = try fixture()
        let cases: [(String, FileServiceError)] = [
            ("400", .parseFailure), ("quota", .quotaExceeded), ("408", .uploadTimeout),
            ("413", .tooLarge(100)), ("429", .tooManyUploads), ("500", .parseFailure), ("504", .parseTimeout)
        ]
        for (key, result) in cases {
            do {
                _ = try await client.uploadFile(apiKey: key, url: url, purpose: .textRecognition, expiresAfter: 3600)
                XCTFail("Accepted a failed upload")
            } catch {
                XCTAssertEqual(error as? FileServiceError, result)
                XCTAssertFalse(error.localizedDescription.contains("sensitive"))
                XCTAssertFalse(error.localizedDescription.contains(url.lastPathComponent))
            }
        }
        for (key, result) in [("invalid", DeepSeekError.invalidResponse), ("401", .http(401)), ("503", .http(503))] {
            do {
                _ = try await client.uploadFile(apiKey: key, url: url, purpose: .textRecognition, expiresAfter: 3600)
                XCTFail("Accepted a failed upload")
            } catch {
                XCTAssertEqual(error as? DeepSeekError, result)
            }
        }
    }
}

/// All requests terminate locally, including unexpected methods or URLs.
private final class FilesFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
        XCTAssertTrue(authorization.hasPrefix("Bearer "))
        let key = String(authorization.dropFirst("Bearer ".count))
        var status = Int(key) ?? 200
        var body = #"{"error":{"message":"sensitive"}}"#
        switch request.httpMethod {
        case "POST":
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/files")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
            XCTAssertGreaterThan(request.timeoutInterval, 240)
            if key == "quota" {
                status = 400
                body = #"{"error":{"message":"User storage quota exceeded: sensitive"}}"#
            } else if key == "success" {
                body = #"{"id":"file-api-demo","object":"file","filename":"合同.pdf","bytes":12,"purpose":"text_recognition","created_at":1700000000,"expires_at":1702592000}"#
            }
        case "DELETE":
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/files/file-api-demo")
            if key == "expired" { status = 404 }
            let id = key == "success" ? "file-api-demo" : "file-api-other"
            body = #"{"id":"\#(id)","object":"file","deleted":true}"#
        default: XCTFail("Unexpected method")
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
