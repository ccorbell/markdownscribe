//
//  VerseBlock.swift
//  MarkdownScribe
//
//  The extracted representation of a `:::verse` block (spec §5).
//

/// One line of verse content.
///
/// Text lines keep their leading and trailing whitespace as separate affixes
/// from the core: only the core is handed to the Markdown inline parser, and
/// the affixes are re-emitted literally. That split is what makes §5.1 work —
/// the parser would otherwise strip the indentation (Example 2) and turn the
/// trailing spaces into a hard break (Example 9).
enum VerseLine {
    /// A content line: `leading` + rendered(`core`) + `trailing`.
    case text(leading: String, core: String, trailing: String)
    /// A line with no content at all. Blank lines are content (§5.1) and render
    /// as empty line elements (§7.1), never omitted.
    case blank
    /// A nested verse block, opened with a shorter colon run (§3.4).
    case nested(VerseBlock)
    /// A line that is a host-dialect directive (`@pagebreak`, `@scenebreak`, …).
    /// Verse does not shadow directives (§5.5): such a line is a directive, not
    /// a verse line, and is rendered by the host's normal directive path.
    case directive(source: String)
}

/// An extracted verse block: its attributes and its lines, in source order.
struct VerseBlock {
    let attributes: VerseAttributes
    let lines: [VerseLine]
}
