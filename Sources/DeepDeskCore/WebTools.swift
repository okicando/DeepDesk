import Foundation

/// Server tools for Chat Completions. Declaring a tool lets the model decide
/// whether to use it. No client-side search engine or second credential is needed.
public enum WebMode: String, Codable, CaseIterable, Sendable {
    case off, smart, readLinks

    var tools: [[String: String]]? {
        switch self {
        case .off: return nil
        case .smart: return [["type": "deepseek_web_search"], ["type": "deepseek_read_url"]]
        case .readLinks: return [["type": "deepseek_read_url"]]
        }
    }
}

/// The completed step, as returned in delta.server_tool_calls. Preserve these
/// fields across restarts so the API can restore previously read pages.
public struct WebStep: Codable, Equatable, Sendable {
    public var index: Int
    public var reasoningContent: String?
    public var calls: [WebCall]

    public init(index: Int, reasoningContent: String? = nil, calls: [WebCall] = []) {
        self.index = index
        self.reasoningContent = reasoningContent
        self.calls = calls
    }
}

public struct WebCall: Codable, Equatable, Sendable {
    public let index: Int
    public let id: String
    public let type: String
    public let kind: String
    public let action: WebAction
    public var status: String
    public let sources: [WebSource]?
    public let page: WebSource?
    /// Opaque continuation data for DeepSeek. Never render, export or log it.
    public let signature: String?
    public let error: WebToolError?

    public init(index: Int, id: String, type: String, kind: String, action: WebAction,
                status: String = "in_progress", sources: [WebSource]? = nil, page: WebSource? = nil,
                signature: String? = nil, error: WebToolError? = nil) {
        self.index = index
        self.id = id
        self.type = type
        self.kind = kind
        self.action = action
        self.status = status
        self.sources = sources
        self.page = page
        self.signature = signature
        self.error = error
    }
}

public struct WebAction: Codable, Equatable, Sendable {
    public let type: String
    public let queries: [String]?
    public let url: String?
    public let pattern: String?

    public init(type: String, queries: [String]? = nil, url: String? = nil, pattern: String? = nil) {
        self.type = type
        self.queries = queries
        self.url = url
        self.pattern = pattern
    }
}

public struct WebToolError: Codable, Equatable, Sendable {
    public let code: String
    public init(code: String) { self.code = code }
}

/// Sources and fetched pages share their display fields. URLs are data from the
/// service, not a request to load a page, favicon or image in the background.
public struct WebSource: Codable, Equatable, Sendable {
    public let type: String?
    public let url: String
    public let title: String?
    public let snippet: String?
    public let siteName: String?
    public let siteIcon: String?
    public let publishedAt: String?
    public let imageUrl: String?

    public init(type: String? = nil, url: String, title: String? = nil, snippet: String? = nil,
                siteName: String? = nil, siteIcon: String? = nil, publishedAt: String? = nil,
                imageUrl: String? = nil) {
        self.type = type
        self.url = url
        self.title = title
        self.snippet = snippet
        self.siteName = siteName
        self.siteIcon = siteIcon
        self.publishedAt = publishedAt
        self.imageUrl = imageUrl
    }
}

/// Offsets count Unicode scalars in the original response, before Markdown formatting.
public struct WebCitation: Codable, Equatable, Sendable {
    public let url: String
    public let title: String?
    public let startIndex: Int
    public let endIndex: Int

    public init(url: String, title: String? = nil, startIndex: Int, endIndex: Int) {
        self.url = url
        self.title = title
        self.startIndex = startIndex
        self.endIndex = endIndex
    }
}

public struct WebEvent: Codable, Equatable, Sendable {
    public let type: String
    public let step: Int
    public let call: WebCall?

    public init(type: String, step: Int, call: WebCall? = nil) {
        self.type = type
        self.step = step
        self.call = call
    }
}

public struct WebToolUsage: Codable, Equatable, Sendable {
    public let toolSearch: Int
    public let toolFetch: Int
    public let toolImageSearch: Int

    public init(toolSearch: Int = 0, toolFetch: Int = 0, toolImageSearch: Int = 0) {
        self.toolSearch = toolSearch
        self.toolFetch = toolFetch
        self.toolImageSearch = toolImageSearch
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        toolSearch = try fields.decodeIfPresent(Int.self, forKey: .toolSearch) ?? 0
        toolFetch = try fields.decodeIfPresent(Int.self, forKey: .toolFetch) ?? 0
        toolImageSearch = try fields.decodeIfPresent(Int.self, forKey: .toolImageSearch) ?? 0
    }
}
