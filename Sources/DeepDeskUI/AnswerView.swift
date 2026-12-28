import DeepDeskCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct AnswerView: View {
    private struct Input: Equatable, Sendable {
        let text: String
        let citations: [WebCitation]
    }

    private let input: Input
    @State private var blocks: [AnswerBlock] = []

    init(text: String, citations: [WebCitation] = []) {
        input = Input(text: text, citations: citations)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty { Text(verbatim: input.text) }
            ForEach(blocks.indices, id: \.self) { index in
                row(blocks[index])
            }
        }
        .lineSpacing(4)
        .textSelection(.enabled)
        .task(id: input) {
            let parsed = await Self.parse(input)
            guard !Task.isCancelled else { return }
            blocks = parsed
        }
    }

    private nonisolated static func parse(_ input: Input) async -> [AnswerBlock] {
        AnswerBlock.parse(input.text, citations: input.citations)
    }

    private func row(_ block: AnswerBlock) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if block.listDepth > 0 {
                Text(verbatim: block.marker ?? "")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 15, alignment: .trailing)
            }
            content(block.kind)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, CGFloat(min(4, max(0, block.listDepth - 1))) * 16)
        .padding(.leading, block.quoted ? 12 : 0)
        .overlay(alignment: .leading) {
            if block.quoted { Capsule().fill(.tint.opacity(0.55)).frame(width: 3) }
        }
    }

    @ViewBuilder
    private func content(_ kind: AnswerBlock.Kind) -> some View {
        switch kind {
        case .paragraph(let text):
            Text(withBadges(text))
        case let .heading(level, title):
            Text(withBadges(title))
                .font(level == 1 ? .title2 : level == 2 ? .title3 : .headline)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
        case let .code(language, source):
            CodeBlock(language: language, source: source)
        case let .table(columns, rows):
            AnswerTable(columns: columns, rows: rows)
        case let .formula(source, expression):
            MathView(source: source, expression: expression)
        case .divider:
            Divider()
        }
    }
}

private func withBadges(_ value: AttributedString) -> AttributedString {
    var styled = value
    for (number, range) in value.runs[WebCitationMark.self] where number != nil {
        styled[range].font = .caption2.monospacedDigit().weight(.medium)
        styled[range].baselineOffset = 4
        styled[range].backgroundColor = Color.secondary.opacity(0.13)
    }
    return styled
}

struct CopyTextButton: View {
    let title: String
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
            copied = true
        } label: {
            Label(copied ? "已复制" : title, systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .labelStyle(.iconOnly)
                .foregroundStyle(copied ? Color.green : Color.secondary)
                .frame(minWidth: 30, minHeight: 28)
                .contentShape(Rectangle())
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
        .help(copied ? "已复制" : title)
    }
}

private struct CodeBlock: View {
    let language: String?
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: language ?? "代码").lineLimit(1)
                Spacer()
                CopyTextButton(title: "复制代码", text: source).buttonStyle(.borderless)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            ScrollView(.horizontal) {
                Text(verbatim: source)
                    .font(.system(.callout, design: .monospaced))
                    .fixedSize()
                    .padding(12)
            }
        }
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct AnswerTable: View {
    let columns: [PresentationIntent.TableColumn]
    let rows: [[Int: AttributedString]]
    @State private var viewportWidth: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            AnswerTableLayout(columnCount: columns.count, viewportWidth: viewportWidth) {
                ForEach(rows.indices, id: \.self) { row in
                    ForEach(columns.indices, id: \.self) { column in
                        let alignment = cellAlignment(column)
                        Text(withBadges(rows[row][column] ?? AttributedString()))
                            .fontWeight(row == 0 ? .semibold : .regular)
                            .multilineTextAlignment(alignment.text)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment.frame)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.primary.opacity(row == 0 ? 0.07 : row.isMultiple(of: 2) ? 0.035 : 0))
                    }
                }
            }
            .font(.callout)
            .monospacedDigit()
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)))
        }
        .onGeometryChange(for: CGFloat.self) { floor($0.size.width) } action: { viewportWidth = $0 }
    }

    private func cellAlignment(_ column: Int) -> (text: TextAlignment, frame: Alignment) {
        switch columns[column].alignment {
        case .right: (.trailing, .topTrailing)
        case .center: (.center, .top)
        default: (.leading, .topLeading)
        }
    }
}

/// A horizontal scroll view proposes no width. Resolve each column first, then
/// measure every cell at its final width so wrapped lines contribute to row height.
private struct AnswerTableLayout: Layout {
    let columnCount: Int
    let viewportWidth: CGFloat

    struct Metrics {
        let widths: [CGFloat]
        let heights: [CGFloat]
    }

    func makeCache(subviews: Subviews) -> Metrics {
        guard columnCount > 0 else { return Metrics(widths: [], heights: []) }
        let limit: CGFloat = 280  // Includes the cell's horizontal padding.
        var widths = Array(repeating: CGFloat(44), count: columnCount)
        for (index, cell) in subviews.enumerated() {
            let column = index % columnCount
            guard widths[column] < limit else { continue }
            widths[column] = max(widths[column], min(limit, ceil(cell.sizeThatFits(.unspecified).width)))
        }

        // Leave short tables alone. On a phone keep two columns readable at once,
        // with a minimum wrap width for split views and very narrow windows.
        if viewportWidth > 0, columnCount > 1, widths.reduce(0, +) > viewportWidth {
            let half = max(144, floor(viewportWidth / 2))
            widths = widths.map { min($0, half) }
        }

        var heights = Array(repeating: CGFloat.zero, count: (subviews.count + columnCount - 1) / columnCount)
        for (index, cell) in subviews.enumerated() {
            let row = index / columnCount
            let width = widths[index % columnCount]
            let size = cell.sizeThatFits(ProposedViewSize(width: width, height: nil))
            heights[row] = max(heights[row], ceil(size.height))
        }
        return Metrics(widths: widths, heights: heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Metrics) -> CGSize {
        CGSize(width: cache.widths.reduce(0, +), height: cache.heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Metrics) {
        var origin = bounds.origin
        for (index, cell) in subviews.enumerated() {
            let column = index % columnCount
            let width = cache.widths[column]
            let height = cache.heights[index / columnCount]
            cell.place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            origin.x += width
            if column == columnCount - 1 {
                origin.x = bounds.minX
                origin.y += height
            }
        }
    }
}
