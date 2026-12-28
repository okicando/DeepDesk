import XCTest
@testable import DeepDeskCore

final class MathSymbolsTests: XCTestCase {
    func testGreekAlphabetAndCaseSensitiveVariants() {
        let alphabet = """
        alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega
        """
        let names = alphabet.split(separator: " ").map(String.init)
        XCTAssertEqual(names.compactMap { MathSymbols.symbols[$0] }.joined(), "αβγδεζηθικλμνξοπρστυφχψω")
        XCTAssertEqual(names.compactMap { MathSymbols.symbols[$0.capitalized] }.joined(), "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ")
        for base in ["epsilon", "theta", "kappa", "pi", "rho", "sigma", "phi"] {
            let variant = MathSymbols.symbols["var" + base]
            XCTAssertNotNil(variant, base)
            XCTAssertNotEqual(variant, MathSymbols.symbols[base], base)
        }
    }

    func testCommonOperatorsDelimitersAndAliases() {
        let examples = [
            "nabla": "∇", "partial": "∂", "iint": "∬", "oiint": "∯", "limsup": "lim sup",
            "arccos": "arccos", "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rceil": "⌉",
            "notin": "∉", "forall": "∀", "subseteq": "⊆", "cup": "∪", "neg": "¬",
            "hbar": "ℏ", "aleph": "ℵ", "triangle": "△", "perp": "⊥", "parallel": "∥",
            "otimes": "⊗", "bigoplus": "⨁", "rightarrow": "→", "Rightarrow": "⇒",
            "rightleftharpoons": "⇌", "mapsto": "↦", "ddots": "⋱", "leqslant": "⩽"
        ]
        for (name, symbol) in examples {
            XCTAssertEqual(MathSymbols.symbols[name], symbol, name)
        }
        for (lhs, rhs) in [("to", "rightarrow"), ("neq", "ne"), ("land", "wedge"), ("lVert", "rVert")] {
            XCTAssertNotNil(MathSymbols.symbols[lhs])
            XCTAssertEqual(MathSymbols.symbols[lhs], MathSymbols.symbols[rhs])
        }
        XCTAssertNil(MathSymbols.symbols["UnknownCommand"])
    }

    func testEveryNamedSymbolCanBeReadAsOneCommand() {
        for (name, value) in MathSymbols.symbols {
            XCTAssertFalse(value.isEmpty, name)
            XCTAssertTrue(name.count == 1 || name.allSatisfy { $0.isASCII && $0.isLetter }, name)
            XCTAssertEqual(MathExpression("\\" + name).linear, value, name)
        }
    }
}
