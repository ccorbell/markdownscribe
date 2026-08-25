//
//  MathDialect.swift
//  MarkdownScribe
//

import Foundation
import MathScribe

/// Whether an expression is set in its own block or run into a line of prose.
///
/// This is the notation's own distinction, not a styling one: display style sets
/// limits above and below an operator and uses full-size fractions, while inline
/// style tucks them beside it to keep the line height sane.
public enum MathDisplay: Sendable {
    case block
    case inline

    /// The value MathML's `display` attribute takes.
    var attributeValue: String { self == .block ? "block" : "inline" }
}

/// Turns the source written between math delimiters into MathML.
///
/// The delimiters (`$…$`, `$$…$$`) are fixed by the authoring conventions this
/// package supports; what is written *between* them is not. Separating the two
/// is what lets a consumer bring another notation — LaTeX, most obviously —
/// without this package growing a parser for it, and it is why the extractor
/// hands over a string rather than a parsed tree.
///
/// An implementation should be stateless: a renderer may be used from any
/// thread, and rendering must stay side-effect-free.
public protocol MathDialect: Sendable {

    /// - Parameters:
    ///   - source: the text between the delimiters, with surrounding whitespace
    ///     already trimmed. Never empty — an empty construct is left literal
    ///     before a dialect is consulted.
    ///   - display: block or inline, from which delimiter matched.
    /// - Returns: a complete `<math>` element.
    /// - Throws: anything; the renderer treats a failure as "leave the source
    ///   visible" rather than as fatal, so an implementation may throw freely.
    func mathML(for source: String, display: MathDisplay) throws -> String
}

// MARK: - MathML

/// The default dialect: the delimiters hold MathML, which is validated and
/// normalized on the way through.
///
/// The round trip is the point. Source goes through `MathMLParser` into a
/// `MathNode` and back out through `MathMLSerializer`, so what reaches the page
/// is canonical markup this package can also reason about — not whatever the
/// author happened to type. Malformed input fails here, where it can be
/// reported, instead of silently laying out wrong.
///
/// Input may be a bare fragment (`<mfrac>…</mfrac>`) or a complete `<math>`
/// element; `MathMLParser` unwraps the latter. Output is always the wrapped,
/// namespaced form with `display` set from the delimiter that matched — so the
/// same expression written either way renders identically, and an author cannot
/// get block layout by hand-writing `display="block"` inside `$…$`.
public struct MathMLDialect: MathDialect {

    public init() {}

    public func mathML(for source: String, display: MathDisplay) throws -> String {
        let node = try MathMLParser.parse(source)
        return MathMLSerializer.mathMLDocument(for: node, displayBlock: display == .block)
    }
}

// MARK: - Passthrough

/// Emits the source unchanged, wrapping a bare fragment in a `<math>` element.
///
/// For a consumer who wants what raw MathML in a document already did — nothing
/// checked, nothing normalized — but still wants the block-level layout and the
/// pagination treatment the construct brings. Also the escape hatch for MathML
/// using elements `MathScribe`'s parser does not yet cover: this renders it,
/// where `MathMLDialect` would reject it.
public struct PassthroughMathDialect: MathDialect {

    public init() {}

    public func mathML(for source: String, display: MathDisplay) throws -> String {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.lowercased().hasPrefix("<math") else { return trimmed }
        return "<math xmlns=\"\(MathMLSerializer.namespace)\" "
             + "display=\"\(display.attributeValue)\">\(trimmed)</math>"
    }
}
