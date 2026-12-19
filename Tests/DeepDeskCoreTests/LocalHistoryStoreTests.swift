import XCTest
@testable import DeepDeskCore

final class LocalHistoryStoreTests: XCTestCase {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var store: LocalHistoryStore<String> { .init(directory: directory) }
    private var file: URL { directory.appending(path: "conversations.json") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testRoundTripReplacementAndRemoval() throws {
        XCTAssertEqual(try store.load(), [])
        try store.save([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))

        try store.save(["合同审阅\n自然人", "现金流"])
        XCTAssertEqual(try store.load(), ["合同审阅\n自然人", "现金流"])
        try store.save(["第二版"])
        XCTAssertEqual(try store.load(), ["第二版"])
        for (url, permissions) in [(directory, 0o700), (file, 0o600)] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, permissions)
            let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values.isExcludedFromBackup, true)
        }
        try store.save([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try store.load(), [])
    }

    func testDraftsUseIndependentProtectedArchive() throws {
        let drafts = store.draftStore(for: String.self)
        let draftFile = directory.appending(path: "drafts.json")
        try drafts.save(["草稿一"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: draftFile.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try draftFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        try store.save(["已发送"])
        XCTAssertEqual(try store.draftStore(for: String.self).load(), ["草稿一"])
        try drafts.save([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftFile.path))
        XCTAssertEqual(try store.load(), ["已发送"])
    }

    func testCorruptDraftsSurviveAutosaveButNotExplicitDiscard() throws {
        try store.save(["原始记录"])
        let drafts = store.draftStore(for: String.self)
        let draftFile = directory.appending(path: "drafts.json")
        let damaged = Data("incomplete".utf8)
        try damaged.write(to: draftFile)
        XCTAssertThrowsError(try drafts.load())
        XCTAssertThrowsError(try drafts.save(["未发送"]))
        XCTAssertThrowsError(try drafts.save([]))
        XCTAssertEqual(try Data(contentsOf: draftFile), damaged)
        try store.discardDrafts()
        try store.discardDrafts()
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftFile.path))
        XCTAssertEqual(try store.load(), ["原始记录"])
    }

    func testUnreadableArchiveSurvivesWritesAndClear() throws {
        try store.save(["原始记录"])
        for damaged in [Data(), Data("[\"unfinished".utf8), Data("[123]".utf8)] {
            try damaged.write(to: file, options: .atomic)
            XCTAssertThrowsError(try store.load()) {
                XCTAssertEqual($0 as? LocalHistoryError, .invalidArchive)
            }
            XCTAssertThrowsError(try store.save(["新记录"]))
            XCTAssertThrowsError(try store.save([]))
            XCTAssertEqual(try Data(contentsOf: file), damaged)
        }
    }

    func testFailedEncodingDoesNotReplaceExistingHistory() throws {
        let numbers = LocalHistoryStore<Double>(directory: directory)
        try numbers.save([1.5])
        XCTAssertThrowsError(try numbers.save([.nan])) {
            XCTAssertEqual($0 as? LocalHistoryError, .writeFailed)
        }
        XCTAssertEqual(try numbers.load(), [1.5])
    }
}
