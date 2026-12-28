/// Argument-free math commands. The parser handles groups, accents and layout separately.
/// Names are case-sensitive. Space-separated names on the left are aliases for the same glyph.
/// References: https://katex.org/docs/supported.html and https://www.unicode.org/reports/tr25/
enum MathSymbols {
    static let symbols: [String: String] = {
        var result: [String: String] = [:]
        for (names, value) in aliases {
            for name in names.split(separator: " ") {
                result[String(name)] = value
            }
        }
        for name in operators.split(whereSeparator: { $0.isWhitespace }) {
            result[String(name)] = String(name)
        }
        return result
    }()

    private static let operators = """
    sin cos tan cot sec csc arcsin arccos arctan arccot arcsec arccsc
    sinh cosh tanh coth sech csch arcsinh arccosh arctanh arccoth arcsech arccsch
    arsinh arcosh artanh log ln lg exp arg deg dim ker hom det gcd lcm sgn sign
    Pr tr Tr rank diag min max inf sup lim mod erfc erf
    """

    private static let aliases: [(String, String)] = [
        // Greek letters, including the conventional alternative shapes.
        ("alpha", "α"), ("beta", "β"), ("gamma", "γ"), ("delta", "δ"),
        ("epsilon", "ε"), ("zeta", "ζ"), ("eta", "η"), ("theta", "θ"),
        ("iota", "ι"), ("kappa", "κ"), ("lambda", "λ"), ("mu", "μ"),
        ("nu", "ν"), ("xi", "ξ"), ("omicron", "ο"), ("pi", "π"),
        ("rho", "ρ"), ("sigma", "σ"), ("tau", "τ"), ("upsilon", "υ"),
        ("phi", "φ"), ("chi", "χ"), ("psi", "ψ"), ("omega", "ω"),
        ("Alpha", "Α"), ("Beta", "Β"), ("Gamma", "Γ"), ("Delta", "Δ"),
        ("Epsilon", "Ε"), ("Zeta", "Ζ"), ("Eta", "Η"), ("Theta", "Θ"),
        ("Iota", "Ι"), ("Kappa", "Κ"), ("Lambda", "Λ"), ("Mu", "Μ"),
        ("Nu", "Ν"), ("Xi", "Ξ"), ("Omicron", "Ο"), ("Pi", "Π"),
        ("Rho", "Ρ"), ("Sigma", "Σ"), ("Tau", "Τ"), ("Upsilon", "Υ"),
        ("Phi", "Φ"), ("Chi", "Χ"), ("Psi", "Ψ"), ("Omega", "Ω"),
        ("varbeta", "ϐ"), ("varepsilon", "ϵ"), ("vartheta", "ϑ"), ("varkappa", "ϰ"),
        ("varpi", "ϖ"), ("varrho", "ϱ"), ("varsigma", "ς"), ("varphi", "ϕ"),
        ("varTheta", "ϴ"), ("digamma", "ϝ"), ("Digamma", "Ϝ"), ("backepsilon", "϶"),

        // Other letter-like symbols and constants.
        ("aleph", "ℵ"), ("beth", "ℶ"), ("gimel", "ℷ"), ("daleth", "ℸ"),
        ("hbar", "ℏ"), ("hslash", "ℏ"), ("ell", "ℓ"), ("wp", "℘"),
        ("Re", "ℜ"), ("Im", "ℑ"), ("mho", "℧"), ("Finv", "Ⅎ"), ("Game", "⅁"),
        ("imath", "ı"), ("jmath", "ȷ"), ("Bbbk", "𝕜"), ("eth", "ð"),
        ("angstrom AA", "Å"), ("Angstrom", "Å"), ("degree textdegree", "°"), ("circledR", "®"),
        ("circledS", "Ⓢ"), ("copyright", "©"), ("pounds sterling", "£"), ("yen", "¥"),
        ("euro", "€"), ("permil perthousand", "‰"), ("permyriad", "‱"), ("micro", "µ"),
        ("differentialD", "ⅅ"), ("differentiald", "ⅆ"), ("exponentiale", "ⅇ"),
        ("imaginaryi", "ⅈ"), ("imaginaryj", "ⅉ"),
        ("N natnums", "ℕ"), ("Z", "ℤ"), ("Q", "ℚ"), ("R Reals reals", "ℝ"), ("C Complex", "ℂ"),

        // Calculus and large operators.
        ("infty infinity", "∞"), ("partial", "∂"), ("nabla", "∇"), ("surd", "√"),
        ("sum", "∑"), ("prod", "∏"), ("coprod", "∐"), ("int intop smallint", "∫"),
        ("iint", "∬"), ("iiint", "∭"), ("iiiint", "⨌"), ("idotsint", "∫⋯∫"),
        ("oint ointop", "∮"), ("oiint", "∯"), ("oiiint", "∰"),
        ("intclockwise", "∱"), ("ointclockwise varointclockwise", "∲"),
        ("ointctrclockwise varointctrclockwise", "∳"), ("fint", "⨏"),
        ("dashint intbar", "⨍"), ("ddashint intBar", "⨎"), ("sumint", "⨋"), ("cirfnint", "⨐"),
        ("awint", "⨑"), ("rppolint", "⨒"), ("scpolint", "⨓"), ("npolint", "⨔"),
        ("pointint", "⨕"), ("sqint", "⨖"), ("upint", "⨛"), ("lowint", "⨜"),
        ("intcap", "⨙"), ("intcup", "⨚"), ("intx", "⨘"), ("intlarhk", "⨗"),
        ("bigcap", "⋂"), ("bigcup", "⋃"), ("bigwedge", "⋀"), ("bigvee", "⋁"),
        ("bigodot", "⨀"), ("bigoplus", "⨁"), ("bigotimes", "⨂"), ("biguplus", "⨄"),
        ("bigsqcap", "⨅"), ("bigsqcup", "⨆"), ("bigstar", "★"), ("bigtimes", "⨉"),
        ("conjquant", "⨇"), ("disjquant", "⨈"), ("bigcupdot", "⨃"), ("bmod", "mod"),
        ("liminf", "lim inf"), ("limsup", "lim sup"), ("injlim", "inj lim"),
        ("projlim", "proj lim"), ("argmin", "arg min"), ("argmax", "arg max"),

        // Arithmetic and binary operations.
        ("times", "×"), ("cdot cdotp", "·"), ("div", "÷"), ("pm", "±"), ("mp", "∓"),
        ("ast", "∗"), ("star", "⋆"), ("circ", "∘"), ("bullet", "•"), ("centerdot", "·"),
        ("diamond", "⋄"), ("oplus", "⊕"), ("ominus", "⊖"), ("otimes", "⊗"),
        ("oslash", "⊘"), ("odot", "⊙"), ("circledcirc", "⊚"), ("circledast", "⊛"),
        ("circleddash", "⊝"), ("circledequal", "⊜"), ("boxplus", "⊞"), ("boxminus", "⊟"),
        ("boxtimes", "⊠"), ("boxdot", "⊡"), ("divideontimes", "⋇"), ("ltimes", "⋉"),
        ("rtimes", "⋊"), ("leftthreetimes", "⋋"), ("rightthreetimes", "⋌"),
        ("dotplus", "∔"), ("dotminus", "∸"), ("amalg", "⨿"), ("Cap doublecap", "⋒"),
        ("Cup doublecup", "⋓"), ("wr", "≀"), ("intercal", "⊺"), ("barwedge", "⊼"),
        ("veebar", "⊻"), ("barvee", "⊽"), ("doublebarwedge", "⩞"), ("curlywedge", "⋏"),
        ("curlyvee", "⋎"), ("bigcirc", "◯"), ("circledtimes", "⊗"), ("modtwosum", "⨊"),
        ("plusmn", "±"), ("diamondcdot", "⟐"), ("wedgedot", "⟑"), ("minus", "−"), ("plusdot", "⨥"), ("plussim", "⨦"),
        ("plussubtwo", "⨧"), ("plustrif", "⨨"), ("commaminus", "⨩"), ("minusdot", "⨪"),
        ("minusfdots", "⨫"), ("minusrdots", "⨬"), ("timesbar", "⨱"), ("btimes", "⨲"),
        ("smashtimes", "⨳"), ("otimeslhrim", "⨴"), ("otimesrhrim", "⨵"),
        ("otimeshat", "⨶"), ("Otimes", "⨷"), ("odiv", "⨸"), ("triangleplus", "⨹"),
        ("triangleminus", "⨺"), ("triangletimes", "⨻"), ("intprod", "⨼"), ("intprodr", "⨽"),

        // Equality, similarity, order and comparison.
        ("ne neq", "≠"), ("equiv", "≡"), ("nequiv", "≢"), ("Equiv", "≣"),
        ("approx", "≈"), ("napprox", "≉"), ("sim", "∼"), ("nsim", "≁"),
        ("simeq sime", "≃"), ("nsimeq nsime", "≄"), ("cong", "≅"), ("ncong", "≇"),
        ("simneqq", "≆"), ("asymp", "≍"), ("nasymp", "≭"), ("propto varpropto", "∝"),
        ("approxeq", "≊"), ("backsim", "∽"), ("backsimeq", "⋍"), ("thicksim", "∼"),
        ("thickapprox", "≈"), ("eqsim", "≂"), ("eqcirc", "≖"), ("circeq", "≗"),
        ("doteq", "≐"), ("doteqdot Doteq", "≑"), ("fallingdotseq", "≒"), ("risingdotseq", "≓"),
        ("triangleq", "≜"), ("wedgeq", "≙"), ("veeeq", "≚"), ("stareq", "≛"),
        ("eqdef", "≝"), ("measeq", "≞"), ("questeq", "≟"), ("bumpeq", "≏"),
        ("Bumpeq", "≎"), ("between", "≬"), ("colon", ":"), ("coloneqq coloneq colonEquals", "≔"),
        ("eqqcolon eqcolon equalscolon", "≕"), ("dblcolon Colon", "∷"), ("colonequals", "≔"),
        ("colonapprox", ":≈"), ("colonsim", ":∼"), ("colonminus", "∹"), ("ratio", "∶"),
        ("lt less", "<"), ("gt greater", ">"), ("le leq", "≤"), ("ge geq", "≥"), ("ll", "≪"), ("gg", "≫"),
        ("lll llless", "⋘"), ("ggg gggtr", "⋙"), ("leqq", "≦"), ("geqq", "≧"),
        ("leqslant", "⩽"), ("geqslant", "⩾"), ("lesssim", "≲"), ("gtrsim", "≳"),
        ("lessapprox", "⪅"), ("gtrapprox", "⪆"), ("lessgtr", "≶"), ("gtrless", "≷"),
        ("lesseqgtr", "⋚"), ("gtreqless", "⋛"), ("lesseqqgtr", "⪋"), ("gtreqqless", "⪌"),
        ("eqless", "⋜"), ("eqgtr", "⋝"), ("eqslantless", "⪕"), ("eqslantgtr", "⪖"), ("lessdot", "⋖"), ("gtrdot", "⋗"),
        ("nless", "≮"), ("ngtr", "≯"), ("nleq", "≰"), ("ngeq", "≱"),
        ("lneq", "⪇"), ("gneq", "⪈"), ("lneqq", "≨"), ("gneqq", "≩"),
        ("lvertneqq", "≨︀"), ("gvertneqq", "≩︀"), ("nleqq", "≦̸"), ("ngeqq", "≧̸"),
        ("nleqslant", "⩽̸"), ("ngeqslant", "⩾̸"), ("lnsim", "⋦"), ("gnsim", "⋧"),
        ("lnapprox", "⪉"), ("gnapprox", "⪊"), ("nlessgtr", "≸"), ("ngtrless", "≹"),
        ("prec", "≺"), ("succ", "≻"), ("preceq", "⪯"), ("succeq", "⪰"),
        ("preccurlyeq", "≼"), ("succcurlyeq", "≽"), ("curlyeqprec", "⋞"), ("curlyeqsucc", "⋟"),
        ("precsim", "≾"), ("succsim", "≿"), ("precapprox", "⪷"), ("succapprox", "⪸"),
        ("nprec", "⊀"), ("nsucc", "⊁"), ("npreceq", "⪯̸"), ("nsucceq", "⪰̸"),
        ("precneqq", "⪵"), ("succneqq", "⪶"), ("precnsim", "⋨"), ("succnsim", "⋩"),
        ("precnapprox", "⪹"), ("succnapprox", "⪺"), ("npreccurlyeq", "⋠"), ("nsucccurlyeq", "⋡"),

        // Sets, logical connectives and entailment.
        ("emptyset varnothing", "∅"), ("complement", "∁"), ("in", "∈"),
        ("ni owns", "∋"), ("notin", "∉"), ("notni nni", "∌"), ("smallin", "∊"), ("smallni", "∍"),
        ("cap", "∩"), ("cup", "∪"), ("uplus", "⊎"), ("sqcap", "⊓"), ("sqcup", "⊔"),
        ("setminus smallsetminus", "∖"), ("subset", "⊂"), ("supset", "⊃"),
        ("subseteq", "⊆"), ("supseteq", "⊇"), ("subseteqq", "⫅"), ("supseteqq", "⫆"),
        ("subsetneq", "⊊"), ("supsetneq", "⊋"), ("subsetneqq", "⫋"), ("supsetneqq", "⫌"),
        ("varsubsetneq", "⊊︀"), ("varsupsetneq", "⊋︀"), ("varsubsetneqq", "⫋︀"), ("varsupsetneqq", "⫌︀"),
        ("nsubset", "⊄"), ("nsupset", "⊅"), ("nsubseteq", "⊈"), ("nsupseteq", "⊉"),
        ("nsubseteqq", "⫅̸"), ("nsupseteqq", "⫆̸"), ("Subset", "⋐"), ("Supset", "⋑"),
        ("sqsubset", "⊏"), ("sqsupset", "⊐"), ("sqsubseteq", "⊑"), ("sqsupseteq", "⊒"),
        ("nsqsubseteq", "⋢"), ("nsqsupseteq", "⋣"), ("sqsubsetneq", "⋤"), ("sqsupsetneq", "⋥"),
        ("forall", "∀"), ("exists", "∃"), ("nexists", "∄"), ("neg lnot", "¬"), ("land wedge", "∧"), ("lor vee", "∨"),
        ("top", "⊤"), ("bot", "⊥"), ("therefore", "∴"), ("because", "∵"), ("models", "⊨"),
        ("vdash", "⊢"), ("dashv", "⊣"), ("Vdash", "⊩"), ("vDash", "⊨"), ("Vvdash", "⊪"),
        ("VDash", "⊫"), ("nvdash", "⊬"), ("nvDash", "⊭"), ("nVdash", "⊮"), ("nVDash", "⊯"),
        ("vDdash", "⫢"), ("varVdash", "⫦"), ("multimap", "⊸"), ("interleave", "⫴"),
        ("pitchfork", "⋔"), ("equalparallel", "⋕"), ("Join", "⨝"), ("bigbot", "⟘"), ("bigtop", "⟙"),
        ("leftouterjoin", "⟕"), ("rightouterjoin", "⟖"), ("fullouterjoin", "⟗"),
        ("DashVDash", "⟚"), ("dashVdash", "⟛"), ("vlongdash", "⟝"), ("longdashv", "⟞"),

        // Arrows, maps and harpoons.
        ("to rightarrow", "→"), ("gets leftarrow", "←"), ("leftrightarrow", "↔"),
        ("Rightarrow", "⇒"), ("Leftarrow", "⇐"), ("Leftrightarrow", "⇔"),
        ("longrightarrow", "⟶"), ("longleftarrow", "⟵"), ("longleftrightarrow", "⟷"),
        ("Longrightarrow implies", "⟹"), ("Longleftarrow impliedby", "⟸"), ("Longleftrightarrow iff", "⟺"),
        ("mapsto", "↦"), ("mapsfrom", "↤"), ("longmapsto", "⟼"), ("longmapsfrom", "⟻"),
        ("Mapsto", "⤇"), ("Mapsfrom", "⤆"), ("Longmapsto", "⟾"), ("Longmapsfrom", "⟽"),
        ("uparrow", "↑"), ("downarrow", "↓"), ("updownarrow", "↕"),
        ("Uparrow", "⇑"), ("Downarrow", "⇓"), ("Updownarrow", "⇕"),
        ("nearrow", "↗"), ("nwarrow", "↖"), ("searrow", "↘"), ("swarrow", "↙"),
        ("nrightarrow", "↛"), ("nleftarrow", "↚"), ("nleftrightarrow", "↮"),
        ("nRightarrow", "⇏"), ("nLeftarrow", "⇍"), ("nLeftrightarrow", "⇎"),
        ("hookrightarrow", "↪"), ("hookleftarrow", "↩"), ("rightarrowtail", "↣"), ("leftarrowtail", "↢"),
        ("twoheadrightarrow", "↠"), ("twoheadleftarrow", "↞"), ("leadsto rightsquigarrow", "⇝"),
        ("leftsquigarrow", "⇜"), ("leftrightsquigarrow", "↭"), ("dashrightarrow rightdasharrow", "⇢"), ("dashleftarrow leftdasharrow", "⇠"),
        ("rightharpoonup", "⇀"), ("rightharpoondown", "⇁"), ("leftharpoonup", "↼"), ("leftharpoondown", "↽"),
        ("upharpoonleft", "↿"), ("upharpoonright restriction", "↾"), ("downharpoonleft", "⇃"), ("downharpoonright", "⇂"),
        ("rightleftharpoons", "⇌"), ("leftrightharpoons", "⇋"), ("rightleftarrows", "⇄"), ("leftrightarrows", "⇆"),
        ("rightrightarrows", "⇉"), ("leftleftarrows", "⇇"), ("upuparrows", "⇈"), ("downdownarrows", "⇊"),
        ("Rrightarrow", "⇛"), ("Lleftarrow", "⇚"), ("Lsh", "↰"), ("Rsh", "↱"),
        ("looparrowleft", "↫"), ("looparrowright", "↬"), ("curvearrowleft", "↶"), ("curvearrowright", "↷"),
        ("circlearrowleft", "↺"), ("circlearrowright", "↻"), ("leftrightwavearrow", "↭"),
        ("rightwavearrow", "↝"), ("leftwavearrow", "↜"), ("downuparrows", "⇵"), ("updownarrows", "⇅"),
        ("rightthreearrows", "⇶"), ("multimapinv", "⟜"), ("longrightsquigarrow", "⟿"),
        ("UUparrow", "⟰"), ("DDownarrow", "⟱"), ("acwgapcirclearrow", "⟲"), ("cwgapcirclearrow", "⟳"),

        // Geometry, shapes, punctuation and delimiters.
        ("angle", "∠"), ("measuredangle", "∡"), ("sphericalangle", "∢"), ("rightangle", "∟"),
        ("perp", "⊥"), ("parallel shortparallel", "∥"), ("nparallel nshortparallel", "∦"),
        ("mid shortmid divides", "∣"), ("nmid nshortmid ndivides", "∤"), ("bowtie", "⋈"),
        ("triangle bigtriangleup", "△"), ("bigtriangledown", "▽"), ("triangledown", "▿"),
        ("triangleleft", "◁"), ("triangleright", "▷"), ("vartriangle", "▵"),
        ("smalltriangleleft", "◃"), ("smalltriangleright", "▹"),
        ("vartriangleleft lhd", "⊲"), ("vartriangleright rhd", "⊳"),
        ("trianglelefteq unlhd", "⊴"), ("trianglerighteq unrhd", "⊵"),
        ("ntriangleleft nvartriangleleft", "⋪"), ("ntriangleright nvartriangleright", "⋫"), ("ntrianglelefteq", "⋬"), ("ntrianglerighteq", "⋭"),
        ("blacktriangle", "▴"), ("blacktriangledown", "▾"), ("blacktriangleleft", "◀"), ("blacktriangleright", "▶"),
        ("smallblacktriangleleft", "◂"), ("smallblacktriangleright", "▸"),
        ("square Box", "□"), ("blacksquare", "■"), ("QED", "∎"), ("Diamond lozenge", "◊"), ("blacklozenge", "⧫"),
        ("bigblacktriangleup", "▲"), ("bigblacktriangledown", "▼"), ("bigwhitestar", "☆"),
        ("bigblackcircle", "●"), ("bigcircle", "○"), ("bigdiamond", "◇"), ("bigblackdiamond", "◆"),
        ("ldots dots dotsc dotso mathellipsis", "…"), ("cdots dotsb dotsm dotsi", "⋯"),
        ("vdots", "⋮"), ("ddots", "⋱"), ("iddots adots", "⋰"), ("ldotp", "."),
        ("prime", "′"), ("dprime", "″"), ("trprime", "‴"), ("qprime", "⁗"),
        ("backprime", "‵"), ("backdprime", "‶"), ("backtrprime", "‷"),
        ("dag dagger", "†"), ("ddag ddagger", "‡"), ("S", "§"), ("P", "¶"),
        ("vert lvert rvert", "|"), ("Vert lVert rVert |", "‖"), ("langle", "⟨"), ("rangle", "⟩"),
        ("lfloor", "⌊"), ("rfloor", "⌋"), ("lceil", "⌈"), ("rceil", "⌉"),
        ("lbrace", "{"), ("rbrace", "}"), ("lbrack", "["), ("rbrack", "]"),
        ("lparen", "("), ("rparen", ")"), ("lgroup", "⟮"), ("rgroup", "⟯"),
        ("lmoustache", "⎰"), ("rmoustache", "⎱"), ("lBrack llbracket", "⟦"), ("rBrack rrbracket", "⟧"),
        ("lAngle", "⟪"), ("rAngle", "⟫"), ("lbag", "⟅"), ("rbag", "⟆"),
        ("ulcorner", "⌜"), ("urcorner", "⌝"), ("llcorner", "⌞"), ("lrcorner", "⌟"),
        ("backslash", "\\"), ("slash", "/"), ("flat", "♭"), ("natural", "♮"), ("sharp", "♯"),
        ("clubsuit", "♣"), ("diamondsuit", "♢"), ("heartsuit", "♡"), ("spadesuit", "♠"),
        ("maltese", "✠"), ("checkmark", "✓"), ("lightning", "↯"), ("smile", "⌣"),
        ("frown", "⌢"), ("smallsmile", "⌣"), ("smallfrown", "⌢"), ("diagup", "⟋"), ("diagdown", "⟍")
    ]
}
