//
//  MathNode.swift
//  MathScribe
//

// `String(format:)` and `trimmingCharacters(in:)` only; nothing platform-specific,
// so the zero-dependency, builds-everywhere constraint on this target still holds.
import Foundation

/// The in-memory object model for a piece of mathematical notation.
///
/// `MathNode` is the source of truth for MathScribe: editing operates on the tree,
/// and serializations (MathML, and LaTeX input on the way in) are derived from it.
/// It is a value type so that edits are explicit and trees are trivially copied and
/// compared.
///
/// **It is a semantic model, not a DOM mirror.** Presentation MathML carries dozens
/// of attributes; this type carries the few that change what an expression *means*
/// rather than how it is dressed — whether a fraction has a rule, how wide a space
/// is, how a table's columns line up. Everything else an author writes is dropped on
/// the way through ``MathMLParser``, which reports the loss rather than hiding it
/// (see ``MathMLParser/parseReportingAttributes(_:)``). A consumer who needs
/// byte-exact author markup wants `PassthroughMathDialect`, not this model.
///
/// Adding a construct touches four places in lockstep: a case here, a
/// ``MathMLSerializer`` branch, a ``MathMLParser`` branch, and usually a
/// ``MathSamples`` entry, which is what pulls it into the round-trip tests.
public indirect enum MathNode: Sendable, Equatable {
    /// A numeric literal, e.g. `2` or `3.14`. Serializes to `<mn>`.
    case number(String)

    /// An identifier such as a variable or function name, e.g. `x` or `sin`.
    /// Serializes to `<mi>`.
    ///
    /// No `mathvariant` is needed for the common cases: MathML Core already sets a
    /// single-character `<mi>` in italic and a multi-character one upright, which is
    /// exactly the convention that distinguishes a variable `x` from a function
    /// name `sin`.
    case identifier(String)

    /// An operator, fence, or separator, e.g. `+`, `=`, `∑`, `(`. Serializes to `<mo>`.
    case op(String)

    /// Ordinary prose set inside an expression, e.g. the "if" in `x if x > 0`.
    /// Serializes to `<mtext>`.
    ///
    /// Distinct from ``identifier(_:)`` in more than styling: text is not a
    /// mathematical symbol, so it takes no italic and its spaces are significant.
    case text(String)

    /// Explicit horizontal space. Serializes to `<mspace>`.
    case space(width: MathLength)

    /// A horizontal sequence of nodes treated as a single group. Serializes to `<mrow>`.
    case row([MathNode])

    /// A built-up fraction. Serializes to `<mfrac>`.
    ///
    /// - Parameter barred: whether the fraction draws its rule. `false` emits
    ///   `linethickness="0"`, which is what makes a binomial coefficient a
    ///   fraction-shaped stack with no line through it.
    case fraction(numerator: MathNode, denominator: MathNode, barred: Bool = true)

    /// A square root. Serializes to `<msqrt>`.
    case sqrt(MathNode)

    /// An nth root with an explicit index. Serializes to `<mroot>`.
    case root(radicand: MathNode, index: MathNode)

    /// A superscript / power. Serializes to `<msup>`.
    case superscript(base: MathNode, exponent: MathNode)

    /// A subscript. Serializes to `<msub>`.
    /// (`subscript` is a Swift keyword, hence the name.)
    case subscripted(base: MathNode, sub: MathNode)

    /// A base carrying both a subscript and a superscript, set beside it.
    /// Serializes to `<msubsup>`.
    ///
    /// The inline-style counterpart of ``underOver(base:under:over:)``: `\sum_{i=1}^{n}`
    /// stacks its limits in display style and tucks them beside the operator inline,
    /// and those are two different elements rather than two stylings of one.
    case subSuperscript(base: MathNode, sub: MathNode, sup: MathNode)

    /// A base with something set beneath it, e.g. the limit under `lim`.
    /// Serializes to `<munder>`.
    case under(base: MathNode, under: MathNode)

    /// A base with something set above it, e.g. a hat or an overbar.
    /// Serializes to `<mover>`.
    case over(base: MathNode, over: MathNode)

    /// A base with limits below and above, e.g. a summation index range.
    /// Serializes to `<munderover>`.
    case underOver(base: MathNode, under: MathNode, over: MathNode)

    /// A rectangular arrangement of cells: a matrix, or an aligned run of equations.
    /// Serializes to `<mtable>` / `<mtr>` / `<mtd>`.
    ///
    /// - Parameters:
    ///   - rows: cells in row-major order. Rows need not be the same length; MathML
    ///     pads short ones.
    ///   - alignment: per-column alignment. Empty — the default, and what every
    ///     matrix wants — emits no `columnalign` attribute at all, leaving MathML's
    ///     own centred default in place. A list is the right shape here because
    ///     `columnalign` genuinely is per-column: an aligned equation run is
    ///     `[.right, .left]`. Shorter than the widest row is legal; MathML repeats
    ///     the last entry.
    case table(rows: [[MathNode]], alignment: [MathColumnAlignment] = [])
}

// MARK: - Attribute value types

/// How one column of a ``MathNode/table(rows:alignment:)`` lines up.
///
/// The raw values are MathML's own `columnalign` keywords, so serialization is the
/// identity and the parser can map straight back.
public enum MathColumnAlignment: String, Sendable, Equatable, CaseIterable {
    case center
    case left
    case right
}

/// A length with a unit, as MathML attributes such as `width` take one.
///
/// Modelled as a value and a unit rather than as a string so that a consumer can
/// reason about it — scale it, compare it, or decide it is too small to bother
/// emitting — and so that serialization is deterministic. The named constants cover
/// LaTeX's fixed spacing commands, which are the only source of spaces this package
/// generates today.
public struct MathLength: Sendable, Equatable {

    /// The subset of CSS units MathML lengths are written in. `em` is the one that
    /// matters: math spacing is defined relative to the current font size, so an
    /// absolute unit would break as soon as the expression were set at another size.
    public enum Unit: String, Sendable, Equatable, CaseIterable {
        case em
        case ex
        case rem
        case px
        case pt
    }

    public var value: Double
    public var unit: Unit

    public init(_ value: Double, _ unit: Unit = .em) {
        self.value = value
        self.unit = unit
    }

    // MARK: LaTeX's fixed spaces

    /// `\,` — a thin space, 3/18 em.
    public static let thin = MathLength(0.1667)
    /// `\:` (also `\>`) — a medium space, 4/18 em.
    public static let medium = MathLength(0.2222)
    /// `\;` — a thick space, 5/18 em.
    public static let thick = MathLength(0.2778)
    /// `\!` — a negative thin space, which pulls the neighbours together.
    public static let negativeThin = MathLength(-0.1667)
    /// `\quad` — one em.
    public static let quad = MathLength(1)
    /// `\qquad` — two em.
    public static let qquad = MathLength(2)

    // MARK: Text form

    /// The attribute form, e.g. `1em`, `0.1667em`, `-0.1667em`.
    ///
    /// Trailing zeros are trimmed and a whole number loses its fractional part, so
    /// the output is stable and comparable — a serializer that emitted `1.0em` here
    /// and `1em` there would make fixture tests depend on floating-point formatting.
    public var attributeValue: String {
        // Four places is past the precision any of the named spaces need, and past
        // what a renderer can distinguish.
        let rounded = (value * 10_000).rounded() / 10_000
        var digits: String
        if rounded == rounded.rounded(), abs(rounded) < 1e15 {
            digits = String(Int(rounded))
        } else {
            digits = String(format: "%.4f", rounded)
            while digits.hasSuffix("0") { digits.removeLast() }
            if digits.hasSuffix(".") { digits.removeLast() }
        }
        return digits + unit.rawValue
    }

    /// Parses the attribute form. Returns `nil` for anything unrecognized — a
    /// percentage, a named size, or a unit outside ``Unit`` — so the caller can
    /// report the attribute as unmodelled rather than guess at it.
    ///
    /// A bare number is read as `em`, matching MathML's own default for `width`.
    public static func parse(_ string: String) -> MathLength? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        // Longest suffix first, so `rem` is not read as `em` with a stray `r`.
        for unit in Unit.allCases.sorted(by: { $0.rawValue.count > $1.rawValue.count })
        where trimmed.hasSuffix(unit.rawValue) {
            guard let value = Double(trimmed.dropLast(unit.rawValue.count)) else { return nil }
            return MathLength(value, unit)
        }
        guard let value = Double(trimmed) else { return nil }
        return MathLength(value)
    }
}
