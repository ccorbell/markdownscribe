//
//  VerseBlock.swift
//  MarkdownScribe
//
//  The extracted representation of a `:::verse` block.
//

/// One line of verse content.
///
/// Text lines keep their leading and trailing whitespace as separate affixes
/// from the core: only the core is handed to the Markdown inline parser, and
/// the affixes are re-emitted literally. That split is what preserves a line's
/// whitespace exactly: the parser would otherwise strip the indentation and
/// turn the trailing spaces into a hard break.
enum VerseLine {
    /// A content line: `leading` + rendered(`core`) + `trailing`.
    case text(leading: String, core: String, trailing: String)
    /// A line with no content at all. Blank lines are content and render as
    /// empty line elements, never omitted.
    case blank
    /// A nested verse block, opened with a shorter colon run.
    case nested(VerseBlock)
    /// A line that is a host-dialect directive (`@pagebreak`, `@scenebreak`, …).
    /// Verse does not shadow directives: such a line is a directive, not
    /// a verse line, and is rendered by the host's normal directive path.
    case directive(source: String)
}

/// An extracted verse block: its attributes and its lines, in source order.
struct VerseBlock {
    let attributes: VerseAttributes
    let lines: [VerseLine]
}
