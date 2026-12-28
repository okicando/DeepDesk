import SwiftUI
import DeepDeskCore

struct MathView: View {
    let source: String
    let expression: MathExpression
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 17

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                Term(expression: expression, size: size)
                    .fixedSize()
                    .padding(.vertical, 5)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(expression.linear)
            }
            CopyTextButton(title: "复制公式", text: source)
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .font(.caption)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private struct Term: View {
        let expression: MathExpression
        let size: CGFloat

        private func child(_ value: MathExpression, scale: CGFloat = 1) -> Term {
            Term(expression: value, size: max(11, size * scale))
        }

        var body: some View {
            switch expression {
            case .text(let value):
                if value.contains(where: \.isNewline) {
                    // Unsupported, multiline TeX stays literal and must not be truncated.
                    Text(verbatim: value).font(.system(.body, design: .monospaced)).fixedSize()
                } else {
                    Text(verbatim: value).font(.system(size: size, design: .serif)).lineLimit(1).fixedSize()
                }
            case .row(let terms):
                HStack(spacing: 0) {
                    ForEach(terms.indices, id: \.self) { index in child(terms[index]) }
                }
            case let .grid(rows, environment):
                MathGrid(rows: rows, environment: environment) { child($0) }
            case let .binomial(top, bottom):
                MathGrid(rows: [[top], [bottom]], environment: .pmatrix) { child($0, scale: 0.9) }
            case let .indexedRoot(index, radicand):
                HStack(alignment: .top, spacing: -size * 0.1) {
                    child(index, scale: 0.65)
                    child(.root(radicand)).padding(.top, size * 0.24)
                }
            case let .stacked(base, label, below):
                VStack(spacing: 0) {
                    if !below { child(label, scale: 0.73) }
                    child(base)
                    if below { child(label, scale: 0.73) }
                }
            case let .line(inner, below):
                child(inner)
                    .padding(below ? .bottom : .top, 2)
                    .overlay(alignment: below ? .bottom : .top) {
                        Rectangle().frame(height: 1)
                    }
            case .fraction(let top, let bottom):
                Grid(verticalSpacing: 3) {
                    GridRow { child(top, scale: 0.92).padding(.horizontal, 5) }
                    Rectangle().frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow { child(bottom, scale: 0.92).padding(.horizontal, 5) }
                }
                .padding(.horizontal, 2)
            case .root(let inner):
                child(inner).padding(.horizontal, 3).padding(.top, 3)
                    .padding(.leading, size * 0.7)
                    .overlay {
                        GeometryReader { geo in
                            Path { path in
                                let h = geo.size.height
                                path.move(to: CGPoint(x: 0, y: h * 0.54))
                                path.addLine(to: CGPoint(x: size * 0.15, y: h * 0.5))
                                path.addLine(to: CGPoint(x: size * 0.4, y: h))
                                path.addLine(to: CGPoint(x: size * 0.7, y: 1))
                                path.addLine(to: CGPoint(x: geo.size.width, y: 1))
                            }.stroke(lineWidth: 1.3)
                        }
                    }
            case .scripts(let lower, let upper):
                VStack(alignment: .leading, spacing: 0) {
                    child(upper, scale: 0.73)
                    child(lower, scale: 0.73)
                }
            case .script(let value, let upper):
                child(value, scale: 0.73).padding(upper ? .bottom : .top, size * 0.79)
            }
        }
    }
}
