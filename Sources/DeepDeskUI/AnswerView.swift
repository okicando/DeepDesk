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

private struct AnswerTable: View {
    let columns: [PresentationIntent.TableColumn]
    let rows: [[Int: AttributedString]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(columns.indices, id: \.self) { column in
                            Text(withBadges(rows[row][column] ?? AttributedString()))
                                .fontWeight(row == 0 ? .semibold : .regular)
                                .frame(maxWidth: 280, alignment: Alignment(horizontal: alignment(column), vertical: .center))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .gridColumnAlignment(alignment(column))
                        }
                    }
                    .background(.primary.opacity(row == 0 ? 0.07 : row.isMultiple(of: 2) ? 0.035 : 0))
                }
            }
            .font(.callout)
            .monospacedDigit()
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)))
        }
    }

    private func alignment(_ column: Int) -> HorizontalAlignment {
        switch columns[column].alignment {
        case .right: .trailing
        case .center: .center
        default: .leading
        }
    }
}
