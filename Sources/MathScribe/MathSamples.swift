//
//  MathSamples.swift
//  MathScribe
//

/// Canonical sample expressions used by the first spike.
///
/// Defined once here so the tests and the workbench exercise the very same trees,
/// and so the model→MathML→render path is proven against a known set of constructs.
public enum MathSamples {

    /// A simple fraction `a / b`.
    public static let fraction = MathNode.fraction(
        numerator: .identifier("a"),
        denominator: .identifier("b")
    )

    /// The square root of `x² + 1`.
    public static let root = MathNode.sqrt(
        .row([
            .superscript(base: .identifier("x"), exponent: .number("2")),
            .op("+"),
            .number("1"),
        ])
    )

    /// The summation `∑_{i=1}^{n} i`.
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

    /// All samples, paired with short human-readable titles (for the workbench list).
    public static let all: [(title: String, node: MathNode)] = [
        ("Fraction", fraction),
        ("Square root", root),
        ("Sum with limits", sumWithLimits),
    ]
}
