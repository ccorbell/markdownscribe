//
//  VerseHTML.swift
//  MarkdownScribe
//
//  Verse block → HTML, and the splice that puts it back into the fragment.
//

/// Renders extracted verse blocks and substitutes them for their sentinels.
enum VerseHTML {

    /// How a verse line's core text becomes inline HTML, and how a directive
    /// line renders. Both are supplied by `HTMLRenderer`, so verse lines get
    /// the same emitter — image inlining, the math seam, `==marks==`, links —
    /// as the rest of the document.
    struct Renderers {
        let inline: (String) -> String
        let directive: (String) -> String
        /// Wraps the rendering of one block so its lines share a quote-pairing
        /// scope (see `TypographicPunctuation`).
        var quoteScope: (() -> String) -> String = { $0() }
    }

    // MARK: - Emission

    /// A verse block as a container element with one element per line.
    ///
    /// Blank lines emit empty line elements rather than being omitted, so
    /// vertical spacing is a consequence of the content and not of a stylesheet
    /// rule. Whitespace is emitted literally — never as `&nbsp;` — because
    /// entity substitution defeats selection, search, and screen readers;
    /// `white-space: pre-wrap` in the stylesheet is what preserves it.
    ///
    /// Note: no ARIA role is emitted on the container. The conformance cases
    /// expect none, and matching them exactly is what makes the suite
    /// meaningful. Accessibility affordances are left to the stylesheet's
    /// `.verse` hook.
    static func html(for block: VerseBlock, renderers: Renderers) -> String {
        renderers.quoteScope { lines(of: block, renderers: renderers) }
    }

    private static func lines(of block: VerseBlock, renderers: Renderers) -> String {
        var output = "<div class=\"verse\""
        for (key, value) in block.attributes.ordered {
            output += " data-\(HTMLEscaping.attribute(key))=\"\(HTMLEscaping.attribute(value))\""
        }
        output += ">\n"

        for line in block.lines {
            switch line {
            case let .text(leading, core, trailing):
                let body = HTMLEscaping.text(leading)
                    + renderers.inline(core)
                    + HTMLEscaping.text(trailing)
                output += "<span class=\"verse-line\">\(body)</span>\n"
            case .blank:
                output += "<span class=\"verse-line\"></span>\n"
            case let .nested(child):
                output += html(for: child, renderers: renderers)
            case let .directive(source):
                output += renderers.directive(source)
            }
        }

        output += "</div>\n"
        return output
    }

    // MARK: - Block-start neutralization

    /// Backslash-escapes the first character of a verse line's core when — and
    /// only when — the line would otherwise open a block construct. Block
    /// syntax is inactive inside verse: a line beginning `#`, `-`, or `>` is a
    /// verse line whose first character is that literal character.
    ///
    /// Deliberately pattern-gated rather than blanket-escaping every
    /// punctuation opener: `*all is calm,*` must still be emphasis,
    /// and it is only `*` **followed by a space** that starts a list. Setext
    /// headings can't arise because each line is parsed on its own, and
    /// indented code blocks can't because leading whitespace was split off
    /// before this point.
    static func neutralizingBlockStart(_ core: String) -> String {
        guard let first = core.first else { return core }

        func escaped() -> String { "\\" + core }

        // Blockquote.
        if first == ">" { return escaped() }

        // ATX heading: up to six `#`, then whitespace or end of line.
        if first == "#" {
            let hashes = core.prefix { $0 == "#" }
            if hashes.count <= 6, isBreakOrEnd(core[hashes.endIndex...]) { return escaped() }
        }

        // Thematic break: three or more of `*`, `-`, or `_`, plus spaces only.
        if first == "*" || first == "-" || first == "_" {
            let marks = core.filter { $0 == first }
            if marks.count >= 3,
               core.allSatisfy({ $0 == first || $0 == " " || $0 == "\t" }) {
                return escaped()
            }
        }

        // Bullet list: `-`, `+`, or `*`, then whitespace or end of line.
        if first == "-" || first == "+" || first == "*" {
            if isBreakOrEnd(core.dropFirst()) { return escaped() }
        }

        // Ordered list: digits, then `.` or `)`, then whitespace or end of line.
        if first.isNumber, first.isASCII {
            let digits = core.prefix { $0.isNumber && $0.isASCII }
            let rest = core[digits.endIndex...]
            if digits.count <= 9, let delimiter = rest.first,
               delimiter == "." || delimiter == ")",
               isBreakOrEnd(rest.dropFirst()) {
                return escaped()
            }
        }

        // Fenced code block: three or more backticks or tildes.
        if first == "`" || first == "~" {
            if core.prefix(while: { $0 == first }).count >= 3 { return escaped() }
        }

        return core
    }

    private static func isBreakOrEnd(_ rest: Substring) -> Bool {
        guard let next = rest.first else { return true }
        return next == " " || next == "\t"
    }

    // MARK: - Splice

    /// Replaces each sentinel paragraph in `fragment` with its rendered verse
    /// block. The line-based substitution itself is `SourceSentinel`'s, shared
    /// with every other source pre-pass.
    static func splicing(_ fragment: String,
                         blocks: [VerseBlock],
                         renderers: Renderers) -> String {
        SourceSentinel.splicing(fragment,
                                tag: VerseExtractor.tag,
                                rendered: blocks.map { html(for: $0, renderers: renderers) })
    }
}
