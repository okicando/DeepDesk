import Foundation
import UniformTypeIdentifiers

public enum FilePurpose: String, Codable, Sendable {
    case textRecognition = "text_recognition"
    case richLayoutRecognition = "rich_layout_recognition"
    case userData = "user_data"

    // These images are parsed as documents, not passed through as vision inputs.
    public static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "tif", "tiff"]
    private static let documents = imageExtensions.union(["pdf", "doc", "docx", "ppt", "pptx"])
    public static let supportedExtensions = documents.union([
        "txt", "md", "markdown", "csv", "tsv", "json", "jsonl", "xml", "html", "htm", "log",
        "xlsx", "xls", "epub", "mobi", "yaml", "yml", "toml", "ini", "cfg", "tex", "sql",
        "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "cs", "java", "kt", "kts", "scala",
        "py", "rb", "go", "rs", "js", "mjs", "jsx", "ts", "tsx", "css", "vue", "php", "lua",
        "dart", "sh", "zsh", "bash", "r", "pl", "ipynb", "diff", "patch"
    ])

    public static func resolve(filename: String, richLayout: Bool) throws -> FilePurpose {
        guard !filename.contains("/"), filename.utf8.count <= 512,
              filename.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw FileServiceError.invalidName
        }
        let ext = (filename as NSString).pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw FileServiceError.unsupported }
        if documents.contains(ext) { return richLayout ? .richLayoutRecognition : .textRecognition }
        return .userData
    }

    public var maxBytes: Int { (self == .userData ? 32 : 100) * 1_048_576 }
}

public struct ChatFile: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let filename: String
    public let bytes: Int
    public let purpose: FilePurpose
    public let createdAt: Int
    public let expiresAt: Int?

    public init(id: String, filename: String, bytes: Int, purpose: FilePurpose,
                createdAt: Int, expiresAt: Int? = nil) {
        self.id = id
        self.filename = filename
        self.bytes = bytes
        self.purpose = purpose
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    static func validID(_ id: String) -> Bool {
        id.wholeMatch(of: #/[A-Za-z0-9_-]+/#) != nil
    }
}

protocol FileService: Sendable {
    func uploadFile(apiKey: String, url: URL, purpose: FilePurpose, expiresAfter: Int) async throws -> ChatFile
    func deleteFile(apiKey: String, id: String) async throws
}

public enum FileServiceError: LocalizedError, Equatable, Sendable {
    case unsupported, invalidName, inaccessible, empty, tooLarge(Int)
    case uploadTimeout, parseTimeout, parseFailure, quotaExceeded, tooManyUploads, interrupted

    public var errorDescription: String? {
        switch self {
        case .unsupported: return "不支持此文件格式，请选择文档、图片、表格或文本。"
        case .invalidName: return "文件名过长或含特殊字符，请重命名后重试。"
        case .inaccessible: return "无法读取或准备附件，请检查文件权限、下载状态和可用空间。"
        case .empty: return "文件为空，请选择其他文件。"
        case .tooLarge(let mib): return "此类文件不能超过 \(mib) MiB。"
        case .uploadTimeout: return "上传超时，请检查网络或缩小文件。"
        case .parseTimeout: return "DeepSeek 解析超时，请拆分文件后重试。"
        case .parseFailure: return "DeepSeek 无法解析此文件，请检查文件格式、密码和页数。"
        case .quotaExceeded: return "DeepSeek 文件数量或存储空间已达上限，请先删除不再使用的云端文件。"
        case .tooManyUploads: return "同时上传的文件过多，请稍后重试。"
        case .interrupted: return "未能确认上传结果，云端可能仍在解析。重传可能重复计费。"
        }
    }
}

extension DeepSeekClient: FileService {
    func uploadFile(apiKey: String, url: URL, purpose: FilePurpose, expiresAfter: Int) async throws -> ChatFile {
        try Task.checkCancellation()
        var request = try request(path: "files", apiKey: apiKey)
        request.httpMethod = "POST"
        // Recognition can take 120 s after a 120 s upload. Other files allow 10 min.
        request.timeoutInterval = purpose == .userData ? 660 : 300
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // File providers may block while fetching an iCloud item. Copy in bounded chunks
        // off the main actor and release the security scope before starting the network task.
        let task = Task.detached(priority: .userInitiated) {
            try MultipartFile(url: url, purpose: purpose, expiresAfter: expiresAfter)
        }
        let body = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        defer { body.remove() }
        try Task.checkCancellation()
        request.setValue("multipart/form-data; boundary=\(body.boundary)", forHTTPHeaderField: "Content-Type")
        let response: URLResponse
        let data: Data
        do {
            (data, response) = try await session.upload(for: request, fromFile: body.url, delegate: RejectRedirects())
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw FileServiceError.interrupted
        }
        try Self.checkFileResponse(response, data: data, purpose: purpose)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let file = try? decoder.decode(ChatFile.self, from: data),
              ChatFile.validID(file.id), file.purpose == purpose,
              file.bytes >= 0, !file.filename.isEmpty,
              file.filename.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw DeepSeekError.invalidResponse
        }
        return file
    }

    func deleteFile(apiKey: String, id: String) async throws {
        guard ChatFile.validID(id) else { throw DeepSeekError.invalidRequest }
        try Task.checkCancellation()
        var request = try request(path: "files/\(id)", apiKey: apiKey)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let response: URLResponse
        let data: Data
        do {
            (data, response) = try await session.data(for: request, delegate: RejectRedirects())
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw DeepSeekError.network
        }
        // An expired or already removed file needs no further deletion.
        if (response as? HTTPURLResponse)?.statusCode == 404 { return }
        try Self.checkFileResponse(response, data: data, purpose: nil)
        struct Deleted: Decodable { let id: String; let deleted: Bool }
        guard let result = try? JSONDecoder().decode(Deleted.self, from: data),
              result.id == id, result.deleted else { throw DeepSeekError.invalidResponse }
    }

    private static func checkFileResponse(_ response: URLResponse, data: Data, purpose: FilePurpose?) throws {
        guard let http = response as? HTTPURLResponse else { throw DeepSeekError.invalidResponse }
        if let purpose {
            switch http.statusCode {
            case 400:
                // Match the quota messages used by chat-demo without surfacing server text.
                let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let message = (body?["error"] as? [String: Any])?["message"] as? String ?? ""
                if message.localizedCaseInsensitiveContains("user storage quota exceeded") ||
                    message.localizedCaseInsensitiveContains("user file count limit exceeded") {
                    throw FileServiceError.quotaExceeded
                }
                throw FileServiceError.parseFailure
            case 408: throw FileServiceError.uploadTimeout
            case 413: throw FileServiceError.tooLarge(purpose.maxBytes / 1_048_576)
            case 429: throw FileServiceError.tooManyUploads
            case 500: throw FileServiceError.parseFailure
            case 504: throw FileServiceError.parseTimeout
            default: break
            }
        }
        guard (200..<300).contains(http.statusCode) else { throw DeepSeekError.http(http.statusCode) }
        guard http.mimeType?.lowercased() == "application/json" else { throw DeepSeekError.invalidResponse }
    }
}

/// Stream the multipart body to a temporary, application-private file. URLSession then
/// uploads from disk instead of allocating multiple copies of a 100 MiB document.
struct MultipartFile: Sendable {
    let boundary = "DeepDesk-" + UUID().uuidString
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".multipart")

    init(url source: URL, purpose: FilePurpose, expiresAfter: Int) throws {
        try Task.checkCancellation()
        guard source.isFileURL, ["", "localhost"].contains(source.host ?? ""),
              (3600...2_592_000).contains(expiresAfter) else { throw DeepSeekError.invalidRequest }
        let filename = source.lastPathComponent
        let actual = try FilePurpose.resolve(filename: filename, richLayout: purpose == .richLayoutRecognition)
        guard actual == purpose else { throw FileServiceError.unsupported }

        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var result: Result<Void, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &error) { file in
            result = Result { try write(file, filename: filename, purpose: purpose, expiresAfter: expiresAfter) }
        }
        do {
            guard let result, error == nil else { throw FileServiceError.inaccessible }
            try result.get()
        } catch {
            remove()
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw error as? FileServiceError ?? .inaccessible
        }
    }

    func remove() { try? FileManager.default.removeItem(at: url) }

    private func write(_ source: URL, filename: String, purpose: FilePurpose, expiresAfter: Int) throws {
        try Task.checkCancellation()
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw FileServiceError.inaccessible }
        let oversized = FileServiceError.tooLarge(purpose.maxBytes / 1_048_576)
        if let size = values.fileSize, size > purpose.maxBytes { throw oversized }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        #if os(iOS)
        attributes[.protectionKey] = FileProtectionType.complete
        #endif
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: attributes) else {
            throw FileServiceError.inaccessible
        }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        // RFC 7578. Keep UTF-8 and strip header syntax from the filename parameter.
        let safeName = filename.replacingOccurrences(of: "\"", with: "%22").replacingOccurrences(of: "\\", with: "%5C")
        let mime = UTType(filenameExtension: (filename as NSString).pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
        func field(_ name: String, _ value: String) throws {
            let part = "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
            try output.write(contentsOf: Data(part.utf8))
        }
        // DeepSeek must see purpose before reading the file part.
        try field("purpose", purpose.rawValue)
        try field("expires_after[anchor]", "created_at")
        try field("expires_after[seconds]", String(expiresAfter))
        let prefix = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: \(mime)\r\n\r\n"
        try output.write(contentsOf: Data(prefix.utf8))
        var total = 0
        while let bytes = try input.read(upToCount: 256 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            total += bytes.count
            guard total <= purpose.maxBytes else { throw oversized }
            try output.write(contentsOf: bytes)
        }
        guard total > 0 else { throw FileServiceError.empty }
        try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        try output.close()
    }
}
