//
//  LaTeXMathDialect.swift
//  MathScribe
//

import Foundation

/// A dialect whose delimiters hold LaTeX.
///
/// A thin conformance over ``LaTeXParser`` and ``MathMLSerializer``, exactly as
/// ``MathMLDialect`` is one over ``MathMLParser``. Both notations meet in
/// ``MathNode``, so the two paths produce the same markup for the same expression and
/// everything downstream is written once.
///
/// This is the dialect `$$` was always implying: the delimiter is a LaTeX convention,
/// and an author who types `$$` expects to be able to write `\frac{a}{b}` inside it.
public struct LaTeXMathDialect: MathDialect {

    public init() {}

    public func mathML(for source: String, display: MathDisplay) throws -> String {
        // `display` reaches the *parser*, not just the wrapper: limit placement on
        // `\sum` and `\lim` is a parse-time decision, not a styling one.
        let node = try LaTeXParser.parse(source, display: display)
        return MathMLSerializer.mathMLDocument(for: node, displayBlock: display == .block)
    }
}

/// Reads the source and picks the dialect: MathML if it opens with `<`, LaTeX
/// otherwise.
///
/// **The default**, and the reason is that both notations are legitimately written
/// inside `$$` in a source editor. MathML got there first in this package and raw
/// `<math>` is a documented path; LaTeX is what the delimiter itself suggests.
/// Requiring a flag to choose would mean a document could not hold both, and would
/// make one of the two documented paths silently fail for anyone who did not know to
/// set it.
///
/// The discrimination is narrow enough to be safe: no LaTeX expression begins with
/// `<`. A relation like `a < b` starts with its left operand, and an author who
/// genuinely wants a leading `<` writes `\lt` or braces it.
public struct AutoMathDialect: MathDialect {

    private let mathML: MathMLDialect
    private let laTeX: LaTeXMathDialect

    public init(mathML: MathMLDialect = MathMLDialect(),
                laTeX: LaTeXMathDialect = LaTeXMathDialect()) {
        self.mathML = mathML
        self.laTeX = laTeX
    }

    /// Whether `source` should be read as MathML.
    ///
    /// Static and public so a caller can ask the same question this asks — a live
    /// preview showing which notation it thinks it is looking at, say.
    public static func looksLikeMathML(_ source: String) -> Bool {
        source.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<")
    }

    private func dialect(for source: String) -> any MathDialect {
        Self.looksLikeMathML(source) ? mathML : laTeX
    }

    public func mathML(for source: String, display: MathDisplay) throws -> String {
        try dialect(for: source).mathML(for: source, display: display)
    }

    public func mathML(for source: String,
                       display: MathDisplay,
                       diagnostics: inout [String]) throws -> String {
        try dialect(for: source).mathML(for: source, display: display, diagnostics: &diagnostics)
    }
}
