import Foundation

/// User-facing metadata only. Call IDs, signatures and remote images stay out of the UI.
public struct WebReference: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let number: Int?
    public var isCited: Bool { number != nil }
    public private(set) var title: String
    public private(set) var siteName: String?
    public private(set) var snippet: String?
    public private(set) var publicationDate: String?

    // Keep the publisher's calendar day, even when its time zone differs from the device.
    private static func publicationDay(_ raw: String?) -> String? {
        guard let raw, raw.utf8.count <= 48 else { return nil }
        let day = raw.prefix(10)
        guard let match = day.wholeMatch(of: #/([0-9]{4})-([0-9]{2})-([0-9]{2})/#),
              let year = Int(match.1), year > 0, let month = Int(match.2), let date = Int(match.3) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard DateComponents(year: year, month: month, day: date).isValidDate(in: calendar) else { return nil }
        let suffix = raw.dropFirst(10)
        if !suffix.isEmpty {
            let time = #/T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?(?:Z|[+-](?:(?:0[0-9]|1[0-3]):[0-5][0-9]|14:00))/#
            guard suffix.wholeMatch(of: time) != nil else { return nil }
        }
        return String(day)
    }

    public static func destination(_ raw: String) -> URL? {
        guard !raw.contains(where: { $0.isWhitespace || $0 == "\\" }),
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// Assign numbers by first occurrence in annotations. Search order and completion
    /// order can differ, so they must never determine the numbering of citations.
    static func collect(_ citations: [WebCitation], steps: [WebStep] = []) -> [WebReference] {
        var indices: [URL: Int] = [:]
        var results: [WebReference] = []
        var conflictingDates = Set<URL>()

        func add(_ raw: String, title: String?, source: WebSource? = nil) {
            guard let url = destination(raw) else { return }
            let index = indices[url] ?? results.count
            if index == results.count {
                indices[url] = index
                let number = source == nil ? index + 1 : nil
                results.append(WebReference(url: url, number: number, title: url.absoluteString))
            }
            if let name = title?.trimmingCharacters(in: .whitespacesAndNewlines),
               !name.isEmpty, name != raw, results[index].title == url.absoluteString {
                results[index].title = name
            }
            if let site = source?.siteName, !site.isEmpty { results[index].siteName = site }
            if let snippet = source?.snippet, !snippet.isEmpty { results[index].snippet = snippet }
            if let day = publicationDay(source?.publishedAt), !conflictingDates.contains(url) {
                if let prior = results[index].publicationDate, prior != day {
                    conflictingDates.insert(url)
                    results[index].publicationDate = nil
                } else {
                    results[index].publicationDate = day
                }
            }
        }

        for citation in citations { add(citation.url, title: citation.title) }
        for step in steps {
            for call in step.calls where call.status == "completed" {
                for source in call.sources ?? [] { add(source.url, title: source.title, source: source) }
                if let page = call.page { add(page.url, title: page.title, source: page) }
            }
        }
        return results
    }
}

public extension Turn {
    var webReferences: [WebReference] {
        WebReference.collect(webCitations, steps: webSteps)
    }
}

/// Identifies a generated badge without confusing links in the original Markdown for citations.
public enum WebCitationMark: AttributedStringKey {
    public static let name = "DeepDesk.webCitation"
    public typealias Value = Int
}

extension AnswerBlock {
    /// Only decorate already parsed, unambiguous text runs. Never inject URLs into
    /// Markdown syntax, code, or equations. Unplaced citations stay in the source list.
    static func annotate(_ document: AttributedString, math: MathMarkup, citations: [WebCitation]) -> AttributedString {
        guard !citations.isEmpty else { return document }
        let references = WebReference.collect(citations)
        let numbers = Dictionary(uniqueKeysWithValues: references.enumerated().map { ($0.element.url, $0.offset + 1) })
        let byOffset = Dictionary(grouping: citations, by: \.endIndex)
        var unresolvedStarts = Set(citations.map(\.startIndex))

        // Offsets count Unicode scalars in the API's original text. Walk whole
        // characters so a malformed span cannot bisect an emoji or combining mark.
        var scalarOffset = 0
        var ends: [String.Index: [URL]] = [:]
        let markdown = math.markdown
        for index in markdown.indices {
            unresolvedStarts.remove(scalarOffset)
            let character = markdown[index]
            if let formula = math.tokens[character] {
                scalarOffset += formula.original.unicodeScalars.count
            } else {
                scalarOffset += character.unicodeScalars.count
                guard let candidates = byOffset[scalarOffset] else { continue }
                var seen: Set<URL> = []
                for candidate in candidates where !unresolvedStarts.contains(candidate.startIndex) {
                    guard let url = WebReference.destination(candidate.url), seen.insert(url).inserted else { continue }
                    ends[markdown.index(after: index), default: []].append(url)
                }
            }
        }

        guard !ends.isEmpty else { return document }
        var output = AttributedString()
        var cursor = document.startIndex
        for run in document.runs {
            guard run.link == nil, run.imageURL == nil,
                  run.inlinePresentationIntent?.contains(.code) != true,
                  let intent = run.presentationIntent, let kind = intent.components.first?.kind,
                  let position = run.markdownSourcePosition, let range = Range(position, in: markdown) else { continue }
            if case .codeBlock = kind { continue }
            let raw = markdown[range]
            let body = String(document[run.range].characters)
            guard raw.utf8.elementsEqual(body.utf8) else { continue }
            // A compact Chinese bold label is repaired later in AnswerBlock.inline.
            // Splitting the label itself would break it, but its following text is safe.
            let labelEnd = raw.range(of: "：**", options: .backwards)?.upperBound

            var point = run.range.lowerBound
            for index in raw.indices {
                guard point < run.range.upperBound else { break }
                point = document.characters.index(after: point)
                let anchor = markdown.index(after: index)
                if let labelEnd, anchor < labelEnd { continue }
                var urls = ends[anchor] ?? []
                // The parser's source range omits closing emphasis delimiters.
                if point == run.range.upperBound, let style = run.inlinePresentationIntent {
                    let delimiters = style.contains(.stronglyEmphasized) ? ["**", "__"] : ["*", "_"]
                    if let closing = delimiters.first(where: { markdown[anchor...].hasPrefix($0) }) {
                        let end = markdown.index(anchor, offsetBy: closing.count)
                        for url in ends[end] ?? [] where !urls.contains(url) { urls.append(url) }
                    }
                }
                guard !urls.isEmpty else { continue }
                output.append(document[cursor..<point])
                cursor = point
                for url in urls {
                    guard let number = numbers[url] else { continue }
                    var badge = AttributedString(" \(number) ")
                    badge[WebCitationMark.self] = number
                    badge.link = url
                    badge.presentationIntent = intent
                    output.append(badge)
                }
            }
        }
        guard cursor != document.startIndex else { return document }
        output.append(document[cursor...])
        return output
    }
}
