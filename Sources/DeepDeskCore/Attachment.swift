import Foundation

/// The only files owned by DeepDesk are the protected staging copies it makes
/// from camera/photo data. Never remove the user's source document.
public final class UploadSource: Identifiable, Sendable {
    public let id = UUID()
    public let url: URL
    private let owned: Bool

    public init(url: URL) {
        self.url = url
        owned = false
    }

    public init(jpeg: Data) throws {
        let dir = URL.temporaryDirectory.appending(path: "DeepDesk-Photos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        url = dir.appending(path: "照片-\(id.uuidString.prefix(8)).jpg")
        owned = true
        try jpeg.write(to: url, options: [.atomic, .completeFileProtection])
    }

    deinit {
        if owned { try? FileManager.default.removeItem(at: url) }
    }
}

public struct DraftAttachment: Identifiable, Sendable {
    public let id = UUID()
    public let name: String
    public let purpose: FilePurpose
    public internal(set) var file: ChatFile?
    public internal(set) var error: String?
    public internal(set) var uploading = false
    var source: UploadSource?

    init(_ source: UploadSource, purpose: FilePurpose) {
        self.source = source
        name = source.url.lastPathComponent
        self.purpose = purpose
    }

    init(restoring file: ChatFile) {
        self.file = file
        name = file.filename
        purpose = file.purpose
    }
}

public extension ChatFile {
    func expired(at date: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return date.timeIntervalSince1970 >= Double(expiresAt)
    }
}
