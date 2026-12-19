import Foundation

/// A local, best-effort preview. The lookup table only lives for this invocation.
/// Number patterns identify likely sensitive text, not valid accounts or identities.
public struct Redaction: Sendable, Equatable {
    public let text: String
    /// Number of occurrences replaced, including repeated values.
    public let count: Int

    public init(_ input: String) {
        let source = input as NSString
        let matches = Self.matcher.matches(in: input, range: NSRange(location: 0, length: source.length))
        var result = ""
        var offset = 0
        var labels: [String: String] = [:]
        var counters: [Field: Int] = [:]

        for match in matches {
            guard let index = Field.allCases.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound })
            else { continue }
            let field = Field.allCases[index]
            let value = source.substring(with: match.range)
            let key = field.rawValue + field.canonical(value)
            if labels[key] == nil {
                counters[field, default: 0] += 1
                labels[key] = "[\(field.rawValue)\(counters[field, default: 0])]"
            }
            result += source.substring(with: NSRange(location: offset, length: match.range.location - offset))
            result += labels[key]!
            offset = NSMaxRange(match.range)
        }
        result += source.substring(from: offset)
        text = result
        count = matches.count
    }

    // More specific forms come before bank cards, which may also have 18 digits.
    private enum Field: String, CaseIterable {
        case email = "邮箱"
        case identity = "身份证号"
        case bankCard = "银行卡号"
        case phone = "手机号"

        var pattern: String {
            let number: String
            switch self {
            case .email:
                return #"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]{1,64}@(?:[A-Za-z0-9-]{1,63}\.)+[A-Za-z]{2,63}(?![A-Za-z0-9-])"#
            case .identity:
                number = #"[1-9][0-9]{5}[ -]?(?:18|19|20)[0-9]{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01])[ -]?[0-9]{3}[0-9Xx]"#
            case .bankCard:
                number = #"(?:[1-9][0-9]{15,18}|(?!19|20)[1-9][0-9]{3}(?:[ -][0-9]{4}){3}(?:[ -]?[0-9]{1,3})?)"#
            case .phone:
                number = #"(?:(?:\+?86|0086)[ -]?)?1[3-9][0-9][ -]?[0-9]{4}[ -]?[0-9]{4}"#
            }
            // Numeric boundaries also leave currency values and decimal fractions untouched.
            return #"(?<![0-9¥￥$])(?<![0-9]\.)(?<![¥￥$] )"# + number + #"(?![0-9]|\.[0-9]|[万亿]?元)"#
        }

        func canonical(_ value: String) -> String {
            switch self {
            case .email: return value.lowercased()
            case .identity, .bankCard: return value.uppercased().filter { $0.isNumber || $0 == "X" }
            case .phone: return String(value.filter(\.isNumber).suffix(11))
            }
        }
    }

    // One pass prevents a mobile-looking email username or ID prefix from being replaced twice.
    private static let matcher = try! NSRegularExpression(
        pattern: Field.allCases.map { "(\($0.pattern))" }.joined(separator: "|")
    )
}
