//
//  MathNode.swift
//  MathScribe
//

/// The in-memory object model for a piece of mathematical notation.
///
/// `MathNode` is the source of truth for MathScribe: editing operates on the tree,
/// and serializations (MathML now, possibly LaTeX later) are derived from it. It is a
/// value type so that edits are explicit and trees are trivially copied and compared.
///
/// The case set here is deliberately minimal — enough to express the first spike's
/// sample expressions (a fraction, an nth root, a sum with limits). It is expected to
/// grow as notation coverage is defined.
public indirect enum MathNode: Sendable, Equatable {
    /// A numeric literal, e.g. `2` or `3.14`. Serializes to `<mn>`.
    case number(String)

    /// An identifier such as a variable or function name, e.g. `x` or `sin`.
    /// Serializes to `<mi>`.
    case identifier(String)

    /// An operator, fence, or separator, e.g. `+`, `=`, `∑`, `(`. Serializes to `<mo>`.
    case op(String)

    /// A horizontal sequence of nodes treated as a single group. Serializes to `<mrow>`.
    case row([MathNode])

    /// A built-up fraction. Serializes to `<mfrac>`.
    case fraction(numerator: MathNode, denominator: MathNode)

    /// A square root. Serializes to `<msqrt>`.
    case sqrt(MathNode)

    /// An nth root with an explicit index. Serializes to `<mroot>`.
    case root(radicand: MathNode, index: MathNode)

    /// A superscript / power. Serializes to `<msup>`.
    case superscript(base: MathNode, exponent: MathNode)

    /// A subscript. Serializes to `<msub>`.
    /// (`subscript` is a Swift keyword, hence the name.)
    case subscripted(base: MathNode, sub: MathNode)

    /// A base with limits below and above, e.g. a summation index range.
    /// Serializes to `<munderover>`.
    case underOver(base: MathNode, under: MathNode, over: MathNode)
}
