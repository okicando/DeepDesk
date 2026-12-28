/// Display environments whose rows and columns can be laid out without running TeX.
public enum MathEnvironment: String, Sendable {
    case matrix, pmatrix, bmatrix, Bmatrix, vmatrix, Vmatrix, cases, aligned, gathered

    init?(name: String) {
        switch name {
        case "align", "align*", "split": self = .aligned
        case "gather", "gather*", "equation", "equation*": self = .gathered
        case "smallmatrix": self = .matrix
        default: self.init(rawValue: name)
        }
    }

    public var delimiters: (left: String, right: String) {
        switch self {
        case .matrix, .aligned, .gathered: ("", "")
        case .pmatrix: ("(", ")")
        case .bmatrix: ("[", "]")
        case .Bmatrix: ("{", "}")
        case .vmatrix: ("|", "|")
        case .Vmatrix: ("‖", "‖")
        case .cases: ("{", "")
        }
    }
}
