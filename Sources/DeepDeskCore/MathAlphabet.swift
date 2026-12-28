/// Unicode mathematical alphabets for display and inline math. The original TeX
/// is kept separately by MathMarkup for copying and exporting.
enum MathAlphabet {
    static func supports(_ command: String) -> Bool { alphabets[command] != nil }

    static func styled(_ input: String, command: String) -> String? {
        guard let alphabet = alphabets[command] else { return nil }
        // Map whole characters so that emoji and combining sequences stay intact.
        return String(input.map { alphabet[$0] ?? $0 })
    }

    private typealias Alphabet = [Character: Character]

    // Unicode Mathematical Alphanumeric Symbols, U+1D400…U+1D7FF. Some letters
    // are encoded only in Letterlike Symbols, leaving gaps in these sequences.
    private static let alphabets: [String: Alphabet] = {
        let script = alphabet(0x1D49C, exceptions: [
            "B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ",
            "M": "ℳ", "R": "ℛ", "e": "ℯ", "g": "ℊ", "o": "ℴ"
        ])
        let doubleStruck = alphabet(0x1D538, digits: 0x1D7D8, exceptions: [
            "C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ",
            "Γ": "ℾ", "γ": "ℽ", "Π": "ℿ", "π": "ℼ", "∑": "⅀"
        ])
        let boldItalic = alphabet(0x1D468, digits: 0x1D7CE, greek: 0x1D71C)
        return [
            "mathbb": doubleStruck, "Bbb": doubleStruck, "mathbbm": doubleStruck, "mathds": doubleStruck,
            "mathcal": script, "mathscr": script,
            "mathfrak": alphabet(0x1D504, exceptions: ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"]),
            "mathbf": alphabet(0x1D400, digits: 0x1D7CE, greek: 0x1D6A8, exceptions: ["Ϝ": "𝟊", "ϝ": "𝟋"]),
            "mathit": alphabet(0x1D434, greek: 0x1D6E2, exceptions: ["h": "ℎ", "ı": "𝚤", "ȷ": "𝚥"]),
            "mathsf": alphabet(0x1D5A0, digits: 0x1D7E2),
            "mathtt": alphabet(0x1D670, digits: 0x1D7F6),
            "boldsymbol": boldItalic, "bm": boldItalic, "mathbfit": boldItalic,
            "mathbfscr": alphabet(0x1D4D0),
            "mathbffrak": alphabet(0x1D56C),
            "mathbfsf": alphabet(0x1D5D4, digits: 0x1D7EC, greek: 0x1D756),
            "mathsfit": alphabet(0x1D608, digits: 0x1D7E2),
            "mathbfsfit": alphabet(0x1D63C, digits: 0x1D7EC, greek: 0x1D790)
        ]
    }()

    private static func alphabet(_ latin: UInt32, digits: UInt32? = nil, greek: UInt32? = nil,
                                 exceptions: Alphabet = [:]) -> Alphabet {
        var result = exceptions
        func add(_ letters: String, startingAt base: UInt32) {
            for (offset, letter) in letters.enumerated() where result[letter] == nil {
                if let scalar = Unicode.Scalar(base + UInt32(offset)) {
                    result[letter] = Character(scalar)
                }
            }
        }
        add("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz", startingAt: latin)
        if let digits { add("0123456789", startingAt: digits) }
        if let greek {
            // Each Greek block includes capital theta symbol, nabla, final sigma and variants.
            add("ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡϴΣΤΥΦΧΨΩ∇αβγδεζηθικλμνξοπρςστυφχψω∂ϵϑϰϕϱϖ", startingAt: greek)
        }
        return result
    }
}
