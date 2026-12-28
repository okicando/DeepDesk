import DeepDeskCore
import SwiftUI

struct MathGrid<Cell: View>: View {
    let rows: [[MathExpression]]
    let environment: MathEnvironment
    let cell: (MathExpression) -> Cell

    var body: some View {
        let delimiters = environment.delimiters
        Grid(horizontalSpacing: environment == .aligned ? 4 : 14, verticalSpacing: 5) {
            ForEach(rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(rows[row].indices, id: \.self) { column in
                        cell(rows[row][column])
                            .fixedSize()
                            .gridCellAnchor(anchor(for: column))
                    }
                }
            }
        }
        .fixedSize()
        .padding(.leading, delimiters.left.isEmpty ? 0 : 12)
        .padding(.trailing, delimiters.right.isEmpty ? 0 : 12)
        .overlay(alignment: .leading) {
            if !delimiters.left.isEmpty { bracket }
        }
        .overlay(alignment: .trailing) {
            if !delimiters.right.isEmpty { bracket.scaleEffect(x: -1, y: 1) }
        }
    }

    private func anchor(for column: Int) -> UnitPoint {
        switch environment {
        case .cases: .leading
        case .aligned: column.isMultiple(of: 2) ? .trailing : .leading
        default: .center
        }
    }

    private var bracket: some View {
        MathBracket(environment: environment)
            .stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            .frame(width: 8)
            .accessibilityHidden(true)
    }
}

// Overlays take their height from the completed grid, including nested fractions.
private struct MathBracket: Shape {
    let environment: MathEnvironment

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: 0.8, dy: 0.8)
        let left = box.minX, center = box.midX, right = box.maxX
        let top = box.minY, mid = box.midY, bottom = box.maxY
        var path = Path()
        switch environment {
        case .pmatrix:
            path.move(to: CGPoint(x: right, y: top))
            path.addQuadCurve(to: CGPoint(x: left, y: mid), control: CGPoint(x: left, y: top + box.height * 0.12))
            path.addQuadCurve(to: CGPoint(x: right, y: bottom), control: CGPoint(x: left, y: bottom - box.height * 0.12))
        case .bmatrix:
            path.move(to: CGPoint(x: right, y: top))
            path.addLine(to: CGPoint(x: left, y: top))
            path.addLine(to: CGPoint(x: left, y: bottom))
            path.addLine(to: CGPoint(x: right, y: bottom))
        case .Bmatrix, .cases:
            let bend = min(box.height / 4, box.width)
            path.move(to: CGPoint(x: right, y: top))
            path.addQuadCurve(to: CGPoint(x: center, y: top + bend), control: CGPoint(x: center, y: top))
            path.addLine(to: CGPoint(x: center, y: mid - bend))
            path.addQuadCurve(to: CGPoint(x: left, y: mid), control: CGPoint(x: center, y: mid))
            path.addQuadCurve(to: CGPoint(x: center, y: mid + bend), control: CGPoint(x: center, y: mid))
            path.addLine(to: CGPoint(x: center, y: bottom - bend))
            path.addQuadCurve(to: CGPoint(x: right, y: bottom), control: CGPoint(x: center, y: bottom))
        case .vmatrix, .Vmatrix:
            for x in environment == .vmatrix ? [center] : [center - 1.8, center + 1.8] {
                path.move(to: CGPoint(x: x, y: top))
                path.addLine(to: CGPoint(x: x, y: bottom))
            }
        default:
            break
        }
        return path
    }
}
