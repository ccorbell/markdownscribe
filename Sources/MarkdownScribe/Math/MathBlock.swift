//
//  MathBlock.swift
//  MarkdownScribe
//
//  The extracted representation of a `$$` display-math block.
//

/// One display-math block lifted out of the source.
///
/// Deliberately thin: unlike verse, which has line structure the renderer has to
/// preserve, a math block is one opaque run of source handed to a `MathDialect`.
/// This type exists to carry it alongside the diagnostics position rather than
/// to model anything about the notation — `MathNode` does that, on the other
/// side of the dialect.
struct MathBlock {
    /// The text between the fences, with the blank lines the fences leave
    /// behind trimmed off. Interior newlines survive: they are significant to
    /// some dialects and harmless to MathML.
    let source: String

    /// One-based line number of the opening fence, for diagnostics.
    let line: Int
}
