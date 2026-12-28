import Foundation

/// A non-executing subset of TeX. Unknown commands retain their literal source.
public indirect enum MathExpression: Equatable, Sendable {
    case text(String)
    case row([Self])
    case fraction(Self, Self)
    case root(Self)
    case indexedRoot(index: Self, radicand: Self)
    case binomial(Self, Self)
    case stacked(base: Self, label: Self, below: Bool)
    case line(Self, below: Bool)
    case grid([[Self]], MathEnvironment)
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
        case .indexedRoot(let index, let radicand):
            return Self.script(index, upper: true).linear + "√(" + radicand.linear + ")"
        case .binomial(let n, let k):
            return "C(" + n.linear + ", " + k.linear + ")"
        case let .stacked(base, label, below):
            return base.linear + Self.script(label, upper: !below).linear
        case let .line(inner, below):
            let mark = below ? "\u{0332}" : "\u{0305}"
            return inner.linear.map { String($0) + mark }.joined()
        case let .grid(rows, environment):
            let pair = environment.delimiters
            let separator = environment == .aligned ? "" : "  "
            let lines = rows.map { $0.map(\.linear).joined(separator: separator) }
            return pair.left + lines.joined(separator: "; ") + pair.right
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
        var alphabet: String?
        enum Failure: Error { case invalid, limit }

        mutating func row(depth: Int, until end: Character? = nil, inGrid: Bool = false) throws -> MathExpression {
            var terms: [MathExpression] = []
            var literal = ""
            while index < input.count, input[index] != "}", input[index] != end {
                if inGrid && (input[index] == "&" || starts(with: #"\\"#) || starts(with: #"\end{"#)) { break }
                if !"\\{^_".contains(input[index]) {
                    let character = input[index]
                    if !character.isWhitespace {
                        if alphabet == nil { literal.append(character) }
                        else { literal += styled(String(character)) }
                    } else if literal.last != " " { literal.append(" ") }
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
            skipSpaces()
            guard depth < 12, operations < 256 else { throw Failure.limit }
            guard index < input.count else { throw Failure.invalid }
            let char = input[index]
            index += 1
            switch char {
            case "{":
                let body = try row(depth: depth + 1)
                guard take("}") else { throw Failure.invalid }
                return body
            case "}": throw Failure.invalid
            case "^", "_": return .script(try atom(depth: depth + 1), upper: char == "^")
            case "\\":
                guard index < input.count else { return .text("\\") }
                let start = index
                while index < input.count, input[index].isASCII && input[index].isLetter { index += 1 }
                if start == index { index += 1 }
                let name = String(input[start..<index])
                let end = index
                do {
                    return try command(name, depth: depth, from: start - 1)
                } catch Failure.invalid {
                    // Recover just this command, including optional and braced arguments.
                    // Never retry recursion/operation limit failures.
                    index = end
                    return .text(literalCommand(from: start - 1))
                }
            default: return .text(styled(String(char)))
            }
        }

        mutating func command(_ name: String, depth: Int, from start: Int) throws -> MathExpression {
            let next = depth + 1
            switch name {
            case "frac", "dfrac", "tfrac", "cfrac":
                return .fraction(try atom(depth: next), try atom(depth: next))
            case "binom", "dbinom", "tbinom":
                return .binomial(try atom(depth: next), try atom(depth: next))
            case "sqrt":
                skipSpaces()
                if take("[") {
                    let degree = try row(depth: next, until: "]")
                    guard take("]") else { throw Failure.invalid }
                    return .indexedRoot(index: degree, radicand: try atom(depth: next))
                }
                return .root(try atom(depth: next))
            case "overset", "underset", "stackrel":
                let label = try atom(depth: next)
                return .stacked(base: try atom(depth: next), label: label, below: name == "underset")
            case "overline", "underline", "bar":
                return .line(try atom(depth: next), below: name == "underline")
            case "begin":
                return try grid(depth: next, from: start)
            case "not":
                guard case .text(let symbol) = try atom(depth: next), symbol.count == 1 else {
                    throw Failure.invalid
                }
                return .text((symbol + "\u{0338}").precomposedStringWithCanonicalMapping)
            case "pmod":
                return .row([.text(" (mod "), try atom(depth: next), .text(")")])
            case "operatorname":
                _ = take("*")
                return try atom(depth: next)
            case "text", "mathrm", "textbf", "textrm", "textit", "mbox", "boxed", "mathop", "mathrel", "mathbin":
                return try atom(depth: next)
            case "left", "right", "middle":
                if index < input.count, input[index] == "." { index += 1 }
                return .text("")
            case "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "limits", "nolimits",
                 "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "!":
                return .text("")
            case ",", ";", ":", " ", "quad", "qquad", "enspace", "thinspace": return .text(" ")
            case "%", "$", "#", "&", "_", "{", "}": return .text(name)
            default:
                if let symbol = MathSymbols.symbols[name] { return .text(styled(symbol)) }
                if let accent = Self.accents[name] {
                    let base = try atom(depth: next)
                    if case .text(let value) = base, value.count == 1 {
                        return .text(value + accent.combining)
                    }
                    return .stacked(base: base, label: .text(accent.mark), below: false)
                }
                if MathAlphabet.supports(name) {
                    let previous = alphabet
                    defer { alphabet = previous }
                    alphabet = name
                    return try atom(depth: next)
                }
                return .text(literalCommand(from: start))
            }
        }

        private func styled(_ text: String) -> String {
            guard let alphabet else { return text }
            return MathAlphabet.styled(text, command: alphabet) ?? text
        }

        private static let accents: [String: (combining: String, mark: String)] = [
            "vec": ("\u{20D7}", "→"), "overrightarrow": ("\u{20D7}", "→"),
            "overleftarrow": ("\u{20D6}", "←"), "overleftrightarrow": ("\u{20E1}", "↔"),
            "hat": ("\u{0302}", "ˆ"), "widehat": ("\u{0302}", "ˆ"),
            "dot": ("\u{0307}", "˙"), "ddot": ("\u{0308}", "¨"), "dddot": ("\u{20DB}", "⋯"),
            "tilde": ("\u{0303}", "˜"), "widetilde": ("\u{0303}", "˜"),
            "check": ("\u{030C}", "ˇ"), "breve": ("\u{0306}", "˘"),
            "acute": ("\u{0301}", "´"), "grave": ("\u{0300}", "ˋ")
        ]

        private mutating func grid(depth: Int, from commandStart: Int) throws -> MathExpression {
            guard take("{") else { throw Failure.invalid }
            let start = index
            while index < input.count, input[index].isLetter || input[index] == "*" { index += 1 }
            let name = String(input[start..<index])
            guard take("}"), let environment = MathEnvironment(name: name) else { throw Failure.invalid }
            let close = "\\end{\(name)}"
            var rows: [[MathExpression]] = []
            var cells: [MathExpression] = []
            var count = 0
            while index < input.count {
                skipSpaces()
                if cells.isEmpty && starts(with: close) { break }
                guard count < 256 else { throw Failure.limit }
                cells.append(try row(depth: depth, inGrid: true))
                count += 1
                if take("&") { continue }
                rows.append(cells)
                cells = []
                guard take(#"\\"#) else { break }
            }
            guard take(close) else { throw Failure.invalid }
            if rows.isEmpty || (environment == .cases && !rows.contains(where: { $0.count > 1 })) {
                // A partial cases block may not have a condition yet. Preserve its line breaks.
                return .text(String(input[commandStart..<index]))
            }
            return .grid(rows, environment)
        }

        private mutating func skipSpaces() {
            while index < input.count, input[index].isWhitespace { index += 1 }
        }

        private func starts(with token: String) -> Bool {
            input[index...].starts(with: token)
        }

        private mutating func take(_ token: String) -> Bool {
            guard starts(with: token) else { return false }
            index += token.count
            return true
        }

        /// An opaque command may carry nested arguments. Do not evaluate macros,
        /// discard braces, or consume any following independent math.
        private mutating func literalCommand(from start: Int) -> String {
            if index < input.count, input[index] == "*" { index += 1 }
            while index < input.count {
                let end = index
                skipSpaces()
                guard index < input.count, input[index] == "{" || input[index] == "[" else {
                    index = end
                    break
                }
                var closers: [Character] = []
                repeat {
                    let char = input[index]
                    index += 1
                    if char == "\\" {
                        if index < input.count { index += 1 }
                    } else if char == closers.last {
                        closers.removeLast()
                    } else if char == "{" {
                        closers.append("}")
                    } else if char == "[", closers.last != "}" {
                        closers.append("]")
                    }
                } while index < input.count && !closers.isEmpty
            }
            return String(input[start..<index])
        }
    }
}
