import Foundation

/// An app-owned directory is required. Call load and save on the same serial executor.
public struct LocalHistoryStore<Item: Codable>: Sendable {
    private let directory: URL
    private var file: URL { directory.appending(path: "conversations.json") }

    public init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory
            .appending(path: "DeepDesk", directoryHint: .isDirectory)
    }

    public func load() throws -> [Item] {
        try readExisting() ?? []
    }

    public func save(_ items: [Item]) throws {
        // A failed load must never turn an unreadable archive into an empty history.
        let hasArchive = try readExisting() != nil
        if items.isEmpty {
            if hasArchive {
                do { try FileManager.default.removeItem(at: file) }
                catch { throw LocalHistoryError.removalFailed }
            }
            return
        }

        do {
            let data = try JSONEncoder().encode(items)
            let manager = FileManager.default
            let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
            try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: permissions)
            try manager.setAttributes(permissions, ofItemAtPath: directory.path)
            try excludeFromBackup(directory)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            try excludeFromBackup(file)
        } catch {
            throw LocalHistoryError.writeFailed
        }
    }

    private func readExisting() throws -> [Item]? {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw LocalHistoryError.readFailed }

        do { return try JSONDecoder().decode([Item].self, from: data) }
        catch { throw LocalHistoryError.invalidArchive }
    }

    private func excludeFromBackup(_ url: URL) throws {
        var resource = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try resource.setResourceValues(values)
    }
}

public enum LocalHistoryError: LocalizedError, Equatable {
    case readFailed, invalidArchive, writeFailed, removalFailed

    public var errorDescription: String? {
        switch self {
        case .readFailed: return "无法读取对话记录，请解锁设备并检查文件权限。"
        case .invalidArchive: return "对话记录已损坏或格式不兼容。已保留原文件，暂停写入。"
        case .writeFailed: return "无法保存对话记录，请检查可用空间和文件权限。"
        case .removalFailed: return "无法清除本地对话记录，请检查文件权限。"
        }
    }
}
