//
//  MathDialect.swift
//  MathScribe
//

import Foundation

/// Whether an expression is set in its own block or run into a line of prose.
///
/// This is the notation's own distinction, not a styling one: display style sets
/// limits above and below an operator and uses full-size fractions, while inline
/// style tucks them beside it to keep the line height sane. A LaTeX parser has to
/// know which it is building *while* it parses, because `\sum_{i=1}^{n}` is
/// `<munderover>` in one and `<msubsup>` in the other — two elements, not two
/// stylings of one.
public enum MathDisplay: Sendable {
    case block
    case inline

    /// The value MathML's `display` attribute takes.
    public var attributeValue: String { self == .block ? "block" : "inline" }
}

/// Turns the source written between math delimiters into MathML.
///
/// The delimiters (`$…$`, `$$…$$`) are fixed by the authoring conventions
/// `MarkdownScribe` supports; what is written *between* them is not. Separating the
/// two is what lets a consumer bring another notation without the Markdown side
/// growing a parser for it, and it is why the extractor hands over a string rather
/// than a parsed tree.
///
/// It lives here, in the lower library, rather than beside the extractor that calls
/// it: nothing about "source → MathML, in block or inline style" is markdown-specific,
/// and a consumer with no Markdown parser — a flashcard app, a structured editor —
/// wants a pluggable notation input just as much. `MarkdownScribe` re-exports this
/// module, so every existing call site still reaches these types by name.
///
/// An implementation should be stateless: a renderer may be used from any thread, and
/// rendering must stay side-effect-free.
public protocol MathDialect: Sendable {

    /// - Parameters:
    ///   - source: the text between the delimiters, with surrounding whitespace
    ///     already trimmed. Never empty — an empty construct is left literal
    ///     before a dialect is consulted.
    ///   - display: block or inline, from which delimiter matched.
    /// - Returns: a complete `<math>` element.
    /// - Throws: anything; the caller treats a failure as "leave the source
    ///   visible" rather than as fatal, so an implementation may throw freely.
    func mathML(for source: String, display: MathDisplay) throws -> String

    /// The same conversion, with a channel for non-fatal problems.
    ///
    /// Separate from the required method, and defaulted to it, so that a conformer
    /// with nothing to report writes one function. The distinction it exists for is
    /// fidelity loss: `MathMLDialect` *rewrites* what it is handed, and an attribute
    /// the object model cannot carry disappears in the process. That is not an error
    /// — the expression still renders — but it should not be invisible either.
    ///
    /// - Parameter diagnostics: appended to, never read or cleared.
    func mathML(for source: String,
                display: MathDisplay,
                diagnostics: inout [String]) throws -> String
}

public extension MathDialect {
    func mathML(for source: String,
                display: MathDisplay,
                diagnostics: inout [String]) throws -> String {
        try mathML(for: source, display: display)
    }
}

// MARK: - MathML

/// A dialect whose delimiters hold MathML, which is validated and normalized on the
/// way through.
///
/// The round trip is the point. Source goes through ``MathMLParser`` into a
/// ``MathNode`` and back out through ``MathMLSerializer``, so what reaches the page
/// is canonical markup this package can also reason about — not whatever the
/// author happened to type. Malformed input fails here, where it can be
/// reported, instead of silently laying out wrong.
///
/// Input may be a bare fragment (`<mfrac>…</mfrac>`) or a complete `<math>`
/// element; ``MathMLParser`` unwraps the latter. Output is always the wrapped,
/// namespaced form with `display` set from the delimiter that matched — so the
/// same expression written either way renders identically, and an author cannot
/// get block layout by hand-writing `display="block"` inside `$…$`.
///
/// **Normalizing means discarding.** ``MathNode`` keeps only the attributes that
/// carry meaning, so `<mo stretchy="false">|</mo>` comes back out as `<mo>|</mo>`
/// and renders stretched. Those losses are reported through the diagnostics-taking
/// method rather than dropped in silence; a consumer that needs author markup
/// preserved byte for byte wants ``PassthroughMathDialect``.
public struct MathMLDialect: MathDialect {

    public init() {}

    public func mathML(for source: String, display: MathDisplay) throws -> String {
        let node = try MathMLParser.parse(source)
        return MathMLSerializer.mathMLDocument(for: node, displayBlock: display == .block)
    }

    public func mathML(for source: String,
                       display: MathDisplay,
                       diagnostics: inout [String]) throws -> String {
        let parsed = try MathMLParser.parseReportingAttributes(source)
        for attribute in parsed.unmodelledAttributes {
            diagnostics.append(
                "MathML attribute not carried by the object model and dropped: "
                + attribute.description)
        }
        return MathMLSerializer.mathMLDocument(for: parsed.node, displayBlock: display == .block)
    }
}

// MARK: - Passthrough

/// Emits the source unchanged, wrapping a bare fragment in a `<math>` element.
///
/// For a consumer who wants what raw MathML in a document already did — nothing
/// checked, nothing normalized — but still wants the block-level layout and the
/// pagination treatment the construct brings.
///
/// **It is the standing escape hatch**, and deliberately so: this package's object
/// model is a semantic one and will never carry every presentation attribute MathML
/// defines. Anything ``MathNode`` cannot express — a `mathvariant`, a `stretchy`
/// override, an `menclose`, an element the parser has not learned — renders correctly
/// through here and is rejected or rewritten by ``MathMLDialect``. Reach for it
/// rather than waiting for the model to grow.
public struct PassthroughMathDialect: MathDialect {

    public init() {}

    public func mathML(for source: String, display: MathDisplay) throws -> String {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.lowercased().hasPrefix("<math") else { return trimmed }
        return "<math xmlns=\"\(MathMLSerializer.namespace)\" "
             + "display=\"\(display.attributeValue)\">\(trimmed)</math>"
    }
}
