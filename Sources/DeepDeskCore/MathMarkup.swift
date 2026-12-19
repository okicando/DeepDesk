import Foundation

/// Hide math from CommonMark, which otherwise turns \[ into [ and interprets
/// underscores, asterisks, pipes and angle brackets inside the expression.
struct MathMarkup {
    struct Formula {
        let original: String
        let source: String
        let display: Bool
        let expression: MathExpression
    }

    let markdown: String
    private(set) var tokens: [Character: Formula] = [:]

    // Ignore code fences, inline code, link destinations and escaped dollars.
    // Bounded candidate lengths keep unfinished streamed delimiters inexpensive.
    private static let pattern = try! NSRegularExpression(pattern: #"""
    (?mx)
      ^[\t ]{0,3}(`{3,}|~{3,})[^\r\n]*(?:\R[\s\S]*?^[\t ]{0,3}\1[\t ]*$|[\s\S]*\z)
    | (`+)[^`\r\n]*?\2
    | \]\([^\r\n)]*\)
    | \\\$
    | \\\[([\s\S]{1,4096}?)\\\]
    | \$\$([\s\S]{1,4096}?)\$\$
    | \\\(([^\r\n]{1,4096}?)\\\)
    | (?<![\\$])\$(?![\s$])([^$\r\n`]{1,1024}?)(?<!\s)\$(?![$0-9])
    | ^[\t ]*\[[\t ]*\R([\s\S]{1,4096}?)\R[\t ]*\][\t ]*$
    """#)

    init(_ source: String) {
        guard source.contains(#"\["#) || source.contains(#"\("#) || source.contains("$") || source.contains("[") else {
            markdown = source
            return
        }
        var output = ""
        var previous = source.startIndex
        let used = Set(source.unicodeScalars.filter { (0xF0000...0xFFFFD).contains($0.value) })
        var scalar = 0xF0000
        for match in Self.pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let group = (3...7).first(where: { match.range(at: $0).location != NSNotFound }),
                  let body = Range(match.range(at: group), in: source), let whole = Range(match.range, in: source) else { continue }
            let raw = source[body].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            // Do not treat two prices as a formula or a bare JSON array as display math.
            if group == 6, raw.first?.isNumber == true,
               !raw.contains(where: { "+=^*/_\\".contains($0) }) { continue }
            if group == 7, raw.range(of: #"\\(?:d?frac|tfrac|sqrt|sum|times|cdot|approx|text|mathrm|int)\b|[\p{L}\p{N})]\s*[=^≈≤≥]\s*[{(\p{L}\p{N}\\+−-]"#, options: .regularExpression) == nil { continue }

            while scalar <= 0xFFFFD && used.contains(Unicode.Scalar(scalar)!) { scalar += 1 }
            guard scalar <= 0xFFFFD else { break }
            let placeholder = Character(Unicode.Scalar(scalar)!)
            scalar += 1
            tokens[placeholder] = Formula(original: String(source[whole]), source: raw,
                                          display: group == 3 || group == 4 || group == 7,
                                          expression: MathExpression(raw))
            output += source[previous..<whole.lowerBound]
            output.append(placeholder)
            previous = whole.upperBound
        }
        markdown = tokens.isEmpty ? source : output + source[previous...]
    }

    func restore(_ text: String, literal: Bool) -> String {
        guard !tokens.isEmpty else { return text }
        var result = ""
        for char in text {
            if let formula = tokens[char] { result += literal ? formula.original : formula.expression.linear }
            else { result.append(char) }
        }
        return result
    }
}
