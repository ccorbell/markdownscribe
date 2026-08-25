//
//  LaTeXSymbols.swift
//  MathScribe
//

/// What a control word stands for: the character it produces, and how that
/// character behaves.
public struct LaTeXSymbol: Sendable, Equatable {

    /// Which token element the symbol becomes.
    ///
    /// The distinction is not cosmetic. `<mo>` participates in MathML's operator
    /// dictionary — it gets spacing on both sides, and it stretches to its siblings
    /// when it is a fence — while `<mi>` is an operand and gets neither.
    public enum Role: Sendable, Equatable {
        /// `<mi>`: a variable, a constant, or a named function.
        case identifier
        /// `<mo>`: a relation, a binary operator, a fence, or a large operator.
        case op
    }

    /// The character (or, for a named function, the word) the command produces.
    public let output: String
    public let role: Role

    /// Whether scripts on this symbol stack above and below it in display style.
    ///
    /// True for `\sum`, `\lim` and the rest of LaTeX's `\limits` operators; false for
    /// the integrals, which take their limits at the side even in display style, and
    /// for `\log`-like functions. This is the single reason ``LaTeXParser`` needs to
    /// know the ``MathDisplay`` while it parses rather than after.
    public let movesLimits: Bool

    public init(_ output: String, _ role: Role, movesLimits: Bool = false) {
        self.output = output
        self.role = role
        self.movesLimits = movesLimits
    }
}

/// The control words ``LaTeXParser`` understands as symbols.
///
/// Deliberately bounded. A symbol table is the part of a LaTeX implementation that
/// grows without limit if nobody draws a line, so this one covers what mathematical
/// prose actually uses — the Greek alphabet, the common relations and operators, the
/// large operators, the arrows, and the named functions — and stops. Commands that
/// need an attribute the object model does not carry (`\mathbb`, `\mathcal`,
/// `\color`) are absent by decision rather than by oversight, and a consumer who
/// needs one can reach for `PassthroughMathDialect`.
///
/// Structural commands (`\frac`, `\sqrt`, `\left`, accents, spacing) are *not* here:
/// they take arguments, so they live in the parser where their arguments can be read.
public enum LaTeXSymbols {

    /// Looks up `name`, the control word without its backslash.
    public static subscript(name: String) -> LaTeXSymbol? { table[name] }

    /// Every supported symbol command, keyed by control word.
    public static let table: [String: LaTeXSymbol] = {
        var table: [String: LaTeXSymbol] = [:]
        for (name, output) in greek { table[name] = LaTeXSymbol(output, .identifier) }
        for (name, output) in constants { table[name] = LaTeXSymbol(output, .identifier) }
        for (name, output) in relations { table[name] = LaTeXSymbol(output, .op) }
        for (name, output) in operators { table[name] = LaTeXSymbol(output, .op) }
        for (name, output) in arrows { table[name] = LaTeXSymbol(output, .op) }
        for (name, output) in punctuation { table[name] = LaTeXSymbol(output, .op) }
        for (name, output) in largeOperators {
            table[name] = LaTeXSymbol(output, .op, movesLimits: true)
        }
        for (name, output) in integrals { table[name] = LaTeXSymbol(output, .op) }
        for name in limitFunctions {
            table[name] = LaTeXSymbol(name, .identifier, movesLimits: true)
        }
        for name in functions { table[name] = LaTeXSymbol(name, .identifier) }
        return table
    }()

    // MARK: - Greek

    /// Greek letters are identifiers, not operators: they stand for values. MathML
    /// Core italicizes a single-character `<mi>`, which is the convention for a
    /// variable, so no `mathvariant` is needed.
    static let greek: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ",
        "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
    ]

    // MARK: - Standalone symbols

    static let constants: [String: String] = [
        "infty": "∞", "partial": "∂", "nabla": "∇", "hbar": "ℏ",
        "ell": "ℓ", "aleph": "ℵ", "wp": "℘", "Re": "ℜ", "Im": "ℑ",
        "emptyset": "∅", "varnothing": "∅", "angle": "∠",
        "triangle": "△", "square": "□", "prime": "′", "degree": "°",
    ]

    // MARK: - Relations

    static let relations: [String: String] = [
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥",
        "ne": "≠", "neq": "≠", "equiv": "≡", "approx": "≈",
        "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝",
        "ll": "≪", "gg": "≫", "prec": "≺", "succ": "≻",
        "preceq": "⪯", "succeq": "⪰", "doteq": "≐",
        "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇",
        "perp": "⊥", "parallel": "∥", "mid": "∣",
        "models": "⊨", "vdash": "⊢", "dashv": "⊣",
        "forall": "∀", "exists": "∃", "nexists": "∄",
        "therefore": "∴", "because": "∵",
    ]

    // MARK: - Binary operators

    static let operators: [String: String] = [
        "times": "×", "div": "÷", "cdot": "⋅", "pm": "±", "mp": "∓",
        "ast": "∗", "star": "⋆", "circ": "∘", "bullet": "∙",
        "oplus": "⊕", "ominus": "⊖", "otimes": "⊗", "oslash": "⊘", "odot": "⊙",
        "cup": "∪", "cap": "∩", "setminus": "∖",
        "wedge": "∧", "land": "∧", "vee": "∨", "lor": "∨",
        "neg": "¬", "lnot": "¬", "surd": "√",
        "langle": "⟨", "rangle": "⟩",
        "lceil": "⌈", "rceil": "⌉", "lfloor": "⌊", "rfloor": "⌋",
        "backslash": "\\",
    ]

    // MARK: - Arrows

    static let arrows: [String: String] = [
        "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←",
        "leftrightarrow": "↔", "longrightarrow": "⟶", "longleftarrow": "⟵",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔",
        "implies": "⟹", "impliedby": "⟸", "iff": "⟺",
        "mapsto": "↦", "uparrow": "↑", "downarrow": "↓",
        "Uparrow": "⇑", "Downarrow": "⇓",
        "nearrow": "↗", "searrow": "↘", "swarrow": "↙", "nwarrow": "↖",
    ]

    // MARK: - Punctuation and ellipses

    static let punctuation: [String: String] = [
        "dots": "…", "ldots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱",
        "colon": ":",
    ]

    // MARK: - Large operators

    /// Operators whose scripts stack above and below in display style.
    static let largeOperators: [String: String] = [
        "sum": "∑", "prod": "∏", "coprod": "∐",
        "bigcup": "⋃", "bigcap": "⋂",
        "bigoplus": "⨁", "bigotimes": "⨂", "bigodot": "⨀",
        "bigvee": "⋁", "bigwedge": "⋀",
    ]

    /// Integrals take their limits at the side even in display style — LaTeX's own
    /// default — so they are large in appearance but not in limit placement.
    static let integrals: [String: String] = [
        "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
    ]

    // MARK: - Named functions

    /// Set upright and given movable limits, e.g. `\lim_{x \to 0}`. The output is the
    /// name itself: MathML Core sets a multi-character `<mi>` upright without any
    /// `mathvariant`, which is exactly the convention for an operator name.
    static let limitFunctions: [String] = [
        "lim", "limsup", "liminf", "max", "min", "sup", "inf",
        "gcd", "det", "Pr",
    ]

    /// Set upright, scripts at the side: `\log_2 n`, `\sin^2 x`.
    static let functions: [String] = [
        "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan",
        "sinh", "cosh", "tanh", "coth",
        "exp", "ln", "log", "arg", "deg", "dim", "hom", "ker",
    ]
}
