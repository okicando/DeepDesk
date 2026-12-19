import Foundation

/// A small non-executing subset of TeX. Unknown or malformed input stays readable as source.
public indirect enum MathExpression: Equatable, Sendable {
    case text(String)
    case row([Self])
    case fraction(Self, Self)
    case root(Self)
    case script(Self, upper: Bool)
    case scripts(lower: Self, upper: Self)

    init(_ source: String) {
        guard source.utf8.count <= 4096 else { self = .text(source); return }
        var parser = Parser(input: Array(source))
        self = (try? parser.row(depth: 0)) ?? .text(source)
    }

    /// Unicode fallback for inline text, table cells and assistive technology.
    public var linear: String {
        switch self {
        case .text(let text): return text
        case .row(let items): return items.map(\.linear).joined()
        case .fraction(let top, let bottom):
            func operand(_ value: String) -> String {
                value.contains(where: { "+-−×÷/ ".contains($0) }) ? "(\(value))" : value
            }
            return operand(top.linear) + " / " + operand(bottom.linear)
        case .root(let inner): return "√(" + inner.linear + ")"
        case .scripts(let lower, let upper):
            return Self.script(lower, upper: false).linear + Self.script(upper, upper: true).linear
        case .script(let inner, let upper):
            let symbols = upper ? Self.superscripts : Self.subscripts
            let raw = inner.linear
            let mapped = raw.compactMap { symbols[$0] }
            if mapped.count == raw.count { return String(mapped) }
            return (upper ? "^" : "_") + (raw.count == 1 ? raw : "(\(raw))")
        }
    }

    private static let superscripts = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()inxt", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁱⁿˣᵗ"))
    private static let subscripts = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()aehijklmnoprstuvx", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ"))

    private struct Parser {
        let input: [Character]
        var index = 0
        var operations = 0
        enum Failure: Error { case invalid }

        mutating func row(depth: Int) throws -> MathExpression {
            var terms: [MathExpression] = []
            var literal = ""
            while index < input.count, input[index] != "}" {
                if !"\\{^_".contains(input[index]) {
                    let character = input[index]
                    if !character.isWhitespace { literal.append(character) }
                    else if literal.last != " " { literal.append(" ") }
                    index += 1
                    continue
                }
                let term = try atom(depth: depth)
                if case .text(let text) = term {
                    literal += text
                } else {
                    if !literal.isEmpty { terms.append(.text(literal)); literal = "" }
                    if case .script(let second, let isUpper) = term,
                       case .script(let first, let wasUpper) = terms.last, wasUpper != isUpper {
                        terms[terms.count - 1] = .scripts(lower: isUpper ? first : second, upper: isUpper ? second : first)
                    } else {
                        terms.append(term)
                    }
                }
            }
            if depth == 0 && index != input.count { throw Failure.invalid }
            if !literal.isEmpty { terms.append(.text(literal)) }
            return terms.count == 1 ? terms[0] : .row(terms)
        }

        mutating func atom(depth: Int) throws -> MathExpression {
            operations += 1
            while index < input.count, input[index].isWhitespace { index += 1 }
            guard index < input.count, depth < 12, operations < 256 else { throw Failure.invalid }
            let char = input[index]
            index += 1
            switch char {
            case "{":
                let body = try row(depth: depth + 1)
                guard index < input.count, input[index] == "}" else { throw Failure.invalid }
                index += 1
                return body
            case "}": throw Failure.invalid
            case "^", "_": return .script(try atom(depth: depth + 1), upper: char == "^")
            case "\\":
                guard index < input.count else { throw Failure.invalid }
                let start = index
                while index < input.count, input[index].isASCII && input[index].isLetter { index += 1 }
                if start == index { index += 1 }
                let name = String(input[start..<index])
                switch name {
                case "frac", "dfrac", "tfrac":
                    return .fraction(try atom(depth: depth + 1), try atom(depth: depth + 1))
                case "sqrt":
                    if index < input.count && input[index] == "[" { throw Failure.invalid }
                    return .root(try atom(depth: depth + 1))
                case "text", "mathrm", "mathbf", "mathit", "operatorname", "textbf", "boxed":
                    return try atom(depth: depth + 1)
                case "left", "right", "displaystyle", "!": return .text("")
                case ",", ";", ":", " ", "quad", "qquad": return .text(" ")
                case "%", "$", "#", "&", "_", "{", "}": return .text(name)
                default:
                    guard let symbol = Self.symbols[name] else { throw Failure.invalid }
                    return .text(symbol)
                }
            default: return .text(String(char))
            }
        }

        static let symbols = [
            "times": "×", "cdot": "·", "div": "÷", "pm": "±", "mp": "∓", "approx": "≈",
            "neq": "≠", "ne": "≠", "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥",
            "to": "→", "rightarrow": "→", "Rightarrow": "⇒", "infty": "∞", "sum": "∑",
            "prod": "∏", "int": "∫", "in": "∈", "partial": "∂", "sim": "∼", "equiv": "≡",
            "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "theta": "θ",
            "lambda": "λ", "mu": "μ", "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ", "phi": "φ",
            "omega": "ω", "Delta": "Δ", "Sigma": "Σ", "Omega": "Ω", "ldots": "…", "cdots": "⋯",
            "log": "log", "ln": "ln", "sin": "sin", "cos": "cos", "tan": "tan", "lim": "lim",
            "min": "min", "max": "max", "exp": "exp"
        ]
    }
}
