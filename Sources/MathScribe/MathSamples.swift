//
//  MathSamples.swift
//  MathScribe
//

/// Canonical sample expressions, one per construct the model can express.
///
/// Defined once here so that every construct is exercised by the same trees, and so
/// that adding a ``MathNode`` case without adding a sample is a visible omission
/// rather than an invisible one: ``all`` is what drives the round-trip suite, so an
/// unsampled construct is an unproven one.
///
/// Public API, though nothing outside the tests consumes it today. It is cheap to
/// keep public and it is the natural fixture set for a consumer building a picker,
/// a palette, or a rendering smoke test of its own.
public enum MathSamples {

    // MARK: Structure

    /// A simple fraction `a / b`.
    public static let fraction = MathNode.fraction(
        numerator: .identifier("a"),
        denominator: .identifier("b")
    )

    /// The binomial coefficient `(n choose k)` — a fraction with no rule, fenced.
    public static let binomial = MathNode.row([
        .op("("),
        .fraction(numerator: .identifier("n"), denominator: .identifier("k"), barred: false),
        .op(")"),
    ])

    /// The square root of `x² + 1`.
    public static let root = MathNode.sqrt(
        .row([
            .superscript(base: .identifier("x"), exponent: .number("2")),
            .op("+"),
            .number("1"),
        ])
    )

    /// The cube root of `x`.
    public static let cubeRoot = MathNode.root(
        radicand: .identifier("x"),
        index: .number("3")
    )

    // MARK: Scripts

    /// The summation `∑_{i=1}^{n} i`, with its limits stacked — display style.
    public static let sumWithLimits = MathNode.row([
        .underOver(
            base: .op("∑"),
            under: .row([
                .identifier("i"),
                .op("="),
                .number("1"),
            ]),
            over: .identifier("n")
        ),
        .identifier("i"),
    ])

    /// The same summation with its limits set beside the operator — inline style.
    /// The pair exists to keep the two elements honest about being different
    /// elements rather than one element styled two ways.
    public static let sumWithInlineLimits = MathNode.row([
        .subSuperscript(
            base: .op("∑"),
            sub: .row([
                .identifier("i"),
                .op("="),
                .number("1"),
            ]),
            sup: .identifier("n")
        ),
        .identifier("i"),
    ])

    /// `x_i^2` — one base carrying both scripts.
    public static let subSuperscript = MathNode.subSuperscript(
        base: .identifier("x"),
        sub: .identifier("i"),
        sup: .number("2")
    )

    /// `lim_{x → 0}` — a limit set beneath its operator.
    public static let limit = MathNode.under(
        base: .identifier("lim"),
        under: .row([
            .identifier("x"),
            .op("→"),
            .number("0"),
        ])
    )

    /// `x̂` — an accent set above its base.
    public static let hat = MathNode.over(
        base: .identifier("x"),
        over: .op("^")
    )

    // MARK: Text and spacing

    /// `x  if  x > 0` — prose set inside an expression, spaced away from it.
    public static let conditional = MathNode.row([
        .identifier("x"),
        .space(width: .quad),
        .text("if"),
        .space(width: .quad),
        .identifier("x"),
        .op(">"),
        .number("0"),
    ])

    // MARK: Tables

    /// A 2×2 matrix in round fences, columns centred by default.
    public static let matrix = MathNode.row([
        .op("("),
        .table(rows: [
            [.identifier("a"), .identifier("b")],
            [.identifier("c"), .identifier("d")],
        ]),
        .op(")"),
    ])

    /// A two-row table with explicit per-column alignment — the shape an aligned
    /// run of equations takes.
    public static let alignedRows = MathNode.table(
        rows: [
            [.identifier("x"), .row([.op("="), .identifier("a"), .op("+"), .identifier("b")])],
            [.identifier("y"), .row([.op("="), .identifier("c")])],
        ],
        alignment: [.right, .left]
    )

    /// All samples, paired with short human-readable titles.
    ///
    /// The round-trip and serializer suites iterate this, so a construct listed here
    /// is a construct proven to survive `MathNode → MathML → MathNode`.
    public static let all: [(title: String, node: MathNode)] = [
        ("Fraction", fraction),
        ("Binomial coefficient", binomial),
        ("Square root", root),
        ("Cube root", cubeRoot),
        ("Sum with limits", sumWithLimits),
        ("Sum with inline limits", sumWithInlineLimits),
        ("Sub- and superscript", subSuperscript),
        ("Limit", limit),
        ("Accent", hat),
        ("Conditional with text", conditional),
        ("Matrix", matrix),
        ("Aligned rows", alignedRows),
    ]
}
