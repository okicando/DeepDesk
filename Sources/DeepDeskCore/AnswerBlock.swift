import Foundation

/// A native text block. Only inline typography and explicit web links reach SwiftUI.
public struct AnswerBlock: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case paragraph(AttributedString)
        case heading(level: Int, title: AttributedString)
        case code(language: String?, source: String)
        case table(columns: [PresentationIntent.TableColumn], rows: [[Int: AttributedString]])
        case formula(source: String, expression: MathExpression)
        case divider
    }

    public let kind: Kind
    public let quoted: Bool
    public let listDepth: Int
    public let marker: String?

    public static func parse(_ source: String, citations: [WebCitation] = []) -> [Self] {
        guard !source.isEmpty else { return [] }
        let math = MathMarkup(source)
        let options = AttributedString.MarkdownParsingOptions(appliesSourcePositionAttributes: !citations.isEmpty)
        guard let parsed = try? AttributedString(markdown: math.markdown, options: options), !parsed.characters.isEmpty else {
            return [Self(kind: .paragraph(AttributedString(source)), quoted: false, listDepth: 0, marker: nil)]
        }

        let document = annotate(parsed, math: math, citations: citations)
        var blocks: [Self] = []
        var seenItems = Set<Int>()
        // A presentation intent groups all inline runs belonging to a paragraph or cell.
        let spans = Array(document.runs[\.presentationIntent])
        var index = 0
        while index < spans.count {
            let (intent, range) = spans[index]
            let components = intent?.components ?? []
            var kinds: [Kind] = []
            switch components.first?.kind {
            case .header(let level):
                kinds = [.heading(level: level, title: inline(document[range], math: math))]
            case .codeBlock(let language):
                var code = String(document[range].characters)
                // Foundation adds a final newline even for a fence still being streamed.
                if code.last == "\n" { code.removeLast() }
                kinds = [.code(language: language, source: math.restore(code, literal: true))]
            case .thematicBreak:
                kinds = [.divider]
            case .tableCell where components.count >= 3:
                let table = components[2]
                guard case .table(let columns) = table.kind else {
                    kinds = [.paragraph(inline(document[range], math: math))]
                    break
                }
                // Empty cells have no run. Preserve original column indices to keep
                // amounts under the right headings, including while a row is incomplete.
                var rows: [[Int: AttributedString]] = []
                while index < spans.count, let cell = spans[index].0?.components,
                      cell.count >= 3, cell[2].identity == table.identity,
                      case .tableCell(let column) = cell[0].kind {
                    let row: Int
                    if case .tableRow(let number) = cell[1].kind { row = number } else { row = 0 }
                    while rows.count <= row { rows.append([:]) }
                    rows[row][column] = inline(document[spans[index].1], math: math)
                    index += 1
                }
                index -= 1
                kinds = [.table(columns: columns, rows: rows)]
            default:
                kinds = paragraphs(document[range], math: math)
            }

            let lists = components.filter { $0.kind == .orderedList || $0.kind == .unorderedList }
            var marker: String?
            for component in components {
                guard case .listItem(let number) = component.kind else { continue }
                if seenItems.insert(component.identity).inserted {
                    marker = lists.first?.kind == .orderedList ? "\(number)." : "•"
                }
                break
            }
            for (position, kind) in kinds.enumerated() {
                blocks.append(Self(kind: kind, quoted: components.contains { $0.kind == .blockQuote },
                                   listDepth: lists.count, marker: position == 0 ? marker : nil))
            }
            index += 1
        }
        return blocks
    }

    private static func paragraphs(_ slice: AttributedSubstring, math: MathMarkup) -> [Kind] {
        guard !math.tokens.isEmpty else { return [.paragraph(inline(slice, math: math))] }
        var sections: [Kind] = []
        var start = slice.startIndex
        func appendText(upTo end: AttributedString.Index) {
            guard start < end else { return }
            var body = inline(slice[start..<end], math: math)
            // Foundation represents Markdown soft breaks as styled spaces until inline() runs.
            while body.characters.first?.isNewline == true { body.characters.removeFirst() }
            while body.characters.last?.isNewline == true { body.characters.removeLast() }
            if !body.characters.isEmpty { sections.append(.paragraph(body)) }
        }
        for index in slice.characters.indices {
            guard let match = math.tokens[slice.characters[index]], match.display,
                  slice.runs[index].inlinePresentationIntent?.contains(.code) != true else { continue }
            appendText(upTo: index)
            sections.append(.formula(source: match.source, expression: match.expression))
            start = slice.characters.index(after: index)
        }
        appendText(upTo: slice.endIndex)
        return sections
    }

    private static func inline(_ slice: AttributedSubstring, math: MathMarkup) -> AttributedString {
        var result = AttributedString()
        for run in slice.runs {
            if run.inlinePresentationIntent?.contains(.softBreak) == true {
                result.append(AttributedString("\n"))
                continue
            }
            let raw = math.restore(String(slice[run.range].characters),
                                   literal: run.inlinePresentationIntent?.contains(.code) == true)
            // CommonMark leaves compact Chinese labels like **风险：**未核实
            // unstyled. Only repair plain runs, never code or link targets.
            if run.inlinePresentationIntent == nil, run.link == nil, raw.contains("：**") {
                var rest = raw[...]
                while let label = rest.range(of: #"\*\*[^*\r\n]+：\*\*"#, options: .regularExpression) {
                    result.append(AttributedString(String(rest[..<label.lowerBound])))
                    var bold = AttributedString(String(rest[label].dropFirst(2).dropLast(2)))
                    bold.inlinePresentationIntent = .stronglyEmphasized
                    result.append(bold)
                    rest = rest[label.upperBound...]
                }
                result.append(AttributedString(String(rest)))
                continue
            }
            var text = AttributedString(raw)
            text.inlinePresentationIntent = run.inlinePresentationIntent
            text[WebCitationMark.self] = run[WebCitationMark.self]
            if let url = run.link, let scheme = url.scheme?.lowercased(),
               ["https", "http"].contains(scheme), let host = url.host, !host.isEmpty {
                text.link = url
            }
            result.append(text)
        }
        return result
    }
}
