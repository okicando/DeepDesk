import Foundation
import PDFKit

/// Test-only reader for recreating legacy imports. Production sends originals to Files API.
public enum DocumentReader {
    private static let byteLimit = 10 * 1024 * 1024
    private static let characterLimit = 50_000
    private static let pageLimit = 200

    public static func read(_ url: URL) async throws -> String {
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let ext = url.pathExtension.lowercased()
            guard url.isFileURL, ["", "localhost"].contains(url.host ?? ""),
                  ["pdf", "txt", "md", "markdown", "csv"].contains(ext) else {
                throw ReadError.unsupported
            }
            let bytes = try readFile(url)
            try Task.checkCancellation()
            if ext == "pdf" { return try pdfText(bytes) }
            return try plainText(bytes)
        }
        return try await withTaskCancellationHandler {
            let text = try await task.value
            try Task.checkCancellation()
            return text
        } onCancel: {
            task.cancel()
        }
    }

    private static func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        var result: Result<Data, Error>?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { file in
            result = Result { try readBounded(file) }
        }
        guard let result, coordinationError == nil else { throw ReadError.inaccessible }
        do { return try result.get() }
        catch let error as ReadError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw ReadError.inaccessible }
    }

    private static func readBounded(_ file: URL) throws -> Data {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw ReadError.inaccessible }
        guard (values.fileSize ?? 0) <= byteLimit else { throw ReadError.tooLarge }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var bytes = Data()
        // Enforce the limit again while reading in case the file size was unavailable or stale.
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard bytes.count + chunk.count <= byteLimit else { throw ReadError.tooLarge }
            bytes.append(chunk)
        }
        return bytes
    }

    private static func plainText(_ bytes: Data) throws -> String {
        let text: String?
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            guard bytes.count.isMultiple(of: 2) else { throw ReadError.encoding }
            text = String(data: bytes, encoding: .utf16)
        } else {
            let skip = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
            text = String(data: bytes.dropFirst(skip), encoding: .utf8)
        }
        guard let text, !text.utf8.contains(0) else { throw ReadError.encoding }
        guard text.count <= characterLimit else { throw ReadError.tooLong }
        guard text.contains(where: { !$0.isWhitespace }) else { throw ReadError.empty }
        return text
    }

    private static func pdfText(_ bytes: Data) throws -> String {
        guard let document = PDFDocument(data: bytes) else { throw ReadError.invalidPDF }
        guard !document.isLocked, document.allowsCopying else { throw ReadError.protectedPDF }
        guard document.pageCount > 0 else { throw ReadError.empty }
        guard document.pageCount <= pageLimit else { throw ReadError.tooManyPages }

        var text = ""
        var remaining = characterLimit
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            let pageText = autoreleasepool { document.page(at: index)?.string }
            guard let pageText, pageText.contains(where: { !$0.isWhitespace }) else {
                throw ReadError.noTextOnPage(index + 1)
            }
            let prefix = (index == 0 ? "" : "\n\n") + "【第 \(index + 1) 页】\n"
            remaining -= prefix.count + pageText.count
            guard remaining >= 0 else { throw ReadError.tooLong }
            text += prefix
            text += pageText
        }
        return text
    }

    enum ReadError: LocalizedError, Equatable {
        case unsupported, inaccessible, tooLarge, tooLong, empty, encoding
        case invalidPDF, protectedPDF, tooManyPages, noTextOnPage(Int)

        var errorDescription: String? {
            switch self {
            case .unsupported: return "请选择 PDF、TXT、Markdown 或 CSV 文件。"
            case .inaccessible: return "无法读取文件，请检查访问权限和下载状态。"
            case .tooLarge: return "文件超过 10 MiB，请拆分后导入。"
            case .tooLong: return "提取的文字超过 50,000 个字符，请缩小范围后导入。"
            case .empty: return "文件中没有可导入的文字。"
            case .encoding: return "无法识别文字编码，请另存为 UTF-8 或带 BOM 的 UTF-16 文件。"
            case .invalidPDF: return "无法解析 PDF，请检查文件是否完整。"
            case .protectedPDF: return "该 PDF 已锁定或限制复制，无法提取文字。"
            case .tooManyPages: return "PDF 超过 200 页，请拆分后导入。"
            case .noTextOnPage(let page):
                return "PDF 第 \(page) 页未提取到文字。请去除空白页，或先对扫描件进行文字识别。"
            }
        }
    }
}
