//
//  VerseExtractor.swift
//  MarkdownScribe
//
//  The source pre-pass: lifts `:::verse` blocks out of the Markdown source and
//  leaves a sentinel paragraph in their place.
//

import Foundation

/// The result of the verse pre-pass.
struct VerseExtraction {
    /// The source with each verse block replaced by a sentinel paragraph.
    let source: String
    /// Extracted blocks, indexed by the number in their sentinel.
    let blocks: [VerseBlock]
    /// Recoverable problems worth surfacing to a batch tool.
    /// A live preview should ignore these; nothing here is fatal.
    let diagnostics: [String]

    var isEmpty: Bool { blocks.isEmpty }
}

/// Lifts verse blocks out of Markdown source.
///
/// **Why a source pre-pass rather than an AST node:** swift-markdown's `Markup`
/// types are structs over an opaque backing store with internal initializers —
/// the AST is closed, so a new node kind cannot be introduced. And `:::` is not
/// swift-markdown's block-directive syntax (that is DocC-style `@Name`), so
/// `.parseBlockDirectives` never sees these fences. Verse must therefore be
/// handled ahead of the parser, which is the same layer Pandoc and remark
/// implement `:::` at.
///
/// Each block's source lines are replaced **in place, preserving the line
/// count**, so every source range in the rest of the document stays valid:
///
/// ```
/// blank                       ← separates from whatever precedes
/// \u{E000}MSVERSE:0\u{E000}   ← the sentinel, alone in its own paragraph
/// blank × (lineCount - 2)     ← separates from whatever follows
/// ```
///
/// The sentinel parses as an ordinary paragraph and therefore lands inside any
/// container the fence was in (a `<blockquote>`, say); `VerseHTML` then swaps
/// `<p>sentinel</p>` for the rendered verse. Going through a sentinel rather
/// than injecting raw HTML into the source keeps verse independent of
/// `HTMLRenderOptions.rawHTMLPolicy`, which would otherwise silently destroy
/// verse content under `.escape` / `.strip`.
enum VerseExtractor {

    /// This pre-pass's sentinel tag. See `SourceSentinel` for the delimiter
    /// and for why a sentinel is used rather than raw HTML in the source.
    static let tag = "MSVERSE"

    static let delimiter = SourceSentinel.delimiter

    static func sentinel(_ index: Int) -> String {
        SourceSentinel.make(tag: tag, index: index)
    }

    // MARK: - Entry point

    /// `source` is expected to have been through `SourceSentinel.sanitized`
    /// already — `HTMLRenderer.renderBody` does that once for the whole
    /// pipeline. This pass deliberately does **not** sanitize: display math
    /// extracts before it, and stripping delimiters here would destroy the
    /// sentinels `MathExtractor` has just written, leaving their marker text
    /// stranded in the output.
    static func extract(_ source: String) -> VerseExtraction {
        guard source.contains(":::") else {
            return VerseExtraction(source: source, blocks: [], diagnostics: [])
        }

        var lines = splitLines(source)
        var blocks: [VerseBlock] = []
        var diagnostics: [String] = []
        var codeFence: (character: Character, count: Int)?
        var index = 0

        while index < lines.count {
            let content = Substring(lines[index].content)

            // Skip fenced code blocks, or a `:::verse` shown as a code sample
            // would be extracted as real verse.
            if let open = codeFence {
                if VerseFence.closesCodeFence(body(of: content, depth: quoteDepth(content)) ?? content,
                                              character: open.character, count: open.count) {
                    codeFence = nil
                }
                index += 1
                continue
            }
            let depth = quoteDepth(content)
            let lineBody = body(of: content, depth: depth) ?? content
            if let open = VerseFence.codeFence(lineBody) {
                codeFence = open
                index += 1
                continue
            }

            guard let fence = VerseFence.opening(lineBody, diagnostics: &diagnostics) else {
                index += 1
                continue
            }

            var cursor = index + 1
            let block = parseBlock(fence: fence,
                                   depth: depth,
                                   lines: lines,
                                   cursor: &cursor,
                                   diagnostics: &diagnostics)
            let end = min(cursor, lines.count)  // one past the closing fence
            blocks.append(block)
            let replacementCount = replace(range: index..<end,
                                           in: &lines,
                                           withSentinel: sentinel(blocks.count - 1),
                                           depth: depth)
            index += replacementCount
        }

        return VerseExtraction(source: joinLines(lines),
                               blocks: blocks,
                               diagnostics: diagnostics)
    }

    // MARK: - Block parsing

    /// Consumes lines from `cursor` up to and including the closing fence,
    /// leaving `cursor` one past it. Recurses for nested blocks.
    private static func parseBlock(fence: VerseOpeningFence,
                                   depth: Int,
                                   lines: [SourceLine],
                                   cursor: inout Int,
                                   diagnostics: inout [String]) -> VerseBlock {
        var verseLines: [VerseLine] = []

        while cursor < lines.count {
            let content = Substring(lines[cursor].content)

            // The container ended before the fence closed. Treat that as an
            // implicit close rather than swallowing the rest of the document.
            guard let lineBody = body(of: content, depth: depth) else {
                diagnostics.append(
                    "Verse block is not closed before its containing block ends; "
                    + "closing it implicitly.")
                return VerseBlock(attributes: fence.attributes, lines: verseLines)
            }

            if VerseFence.isClosing(lineBody, forOpeningRun: fence.colonCount) {
                cursor += 1
                return VerseBlock(attributes: fence.attributes, lines: verseLines)
            }

            // A nested opener. Its own closer is found by the recursion,
            // and it renders as a nested container inside this block.
            var nestedDiagnostics: [String] = []
            if let nested = VerseFence.opening(lineBody, diagnostics: &nestedDiagnostics) {
                diagnostics.append(contentsOf: nestedDiagnostics)
                cursor += 1
                let child = parseBlock(fence: nested,
                                       depth: depth,
                                       lines: lines,
                                       cursor: &cursor,
                                       diagnostics: &diagnostics)
                verseLines.append(.nested(child))
                continue
            }

            verseLines.append(contentLine(lineBody))
            cursor += 1
        }

        // Ran off the end of the document. Legal — the block extends to
        // EOF — but worth a diagnostic for batch tools. A live preview relies on
        // this case constantly while the author is still typing.
        diagnostics.append("Verse block is not closed before the end of the document.")
        return VerseBlock(attributes: fence.attributes, lines: verseLines)
    }

    /// Classifies one content line, splitting a text line's whitespace affixes
    /// off from the core the inline parser will see.
    private static func contentLine(_ line: Substring) -> VerseLine {
        if line.isEmpty { return .blank }

        let leading = line.prefix { $0 == " " || $0 == "\t" }
        let afterLeading = line[leading.endIndex...]

        // A host-dialect directive line is a directive, not a verse line.
        if afterLeading.first == "@",
           let second = afterLeading.dropFirst().first, second.isLetter {
            return .directive(source: String(afterLeading))
        }

        var coreEnd = afterLeading.endIndex
        while coreEnd > afterLeading.startIndex {
            let previous = afterLeading.index(before: coreEnd)
            guard afterLeading[previous] == " " || afterLeading[previous] == "\t" else { break }
            coreEnd = previous
        }
        return .text(leading: String(leading),
                     core: String(afterLeading[..<coreEnd]),
                     trailing: String(afterLeading[coreEnd...]))
    }

    // MARK: - Sentinel substitution

    /// Overwrites `range` with the blank/sentinel/blank shape, keeping each
    /// line's original terminator so line-ending convention round-trips.
    /// Returns the number of lines the range now occupies.
    private static func replace(range: Range<Int>,
                                in lines: inout [SourceLine],
                                withSentinel sentinel: String,
                                depth: Int) -> Int {
        let prefix = String(repeating: "> ", count: depth)
        let blankPrefix = String(repeating: ">", count: depth)

        // The shape needs at least two lines. A one-line block (a bare,
        // unterminated `:::verse` at EOF) grows by one — at the very end of the
        // document, so no preceding source range shifts.
        if range.count < 2 {
            let terminator = lines[range.lowerBound].terminator.isEmpty
                ? "\n" : lines[range.lowerBound].terminator
            lines.replaceSubrange(range, with: [
                SourceLine(content: blankPrefix, terminator: terminator),
                SourceLine(content: prefix + sentinel, terminator: "")
            ])
            return 2
        }

        for offset in range {
            let position = offset - range.lowerBound
            lines[offset].content = position == 1 ? prefix + sentinel : blankPrefix
        }
        return range.count
    }

    // MARK: - Blockquote containers

    /// Number of blockquote markers the line opens with. The column-zero fence
    /// rule applies to the line *after* container-marker stripping, so this is
    /// what "column zero" is measured from.
    ///
    /// List-item content indentation is deliberately **not** handled: doing it
    /// correctly means reimplementing CommonMark's container-continuation
    /// rules, where the content alignment is genuinely ambiguous. A verse
    /// block inside a list item degrades to ordinary paragraph rendering.
    static func quoteDepth(_ line: Substring) -> Int {
        var remainder = line
        var depth = 0
        while let stepped = stepQuoteMarker(remainder) {
            depth += 1
            remainder = stepped
        }
        return depth
    }

    /// The line with exactly `depth` blockquote markers removed, or `nil` if it
    /// isn't that deep (the container ended).
    static func body(of line: Substring, depth: Int) -> Substring? {
        var remainder = line
        for _ in 0..<depth {
            guard let stepped = stepQuoteMarker(remainder) else { return nil }
            remainder = stepped
        }
        return remainder
    }

    /// Consumes one `>` marker: up to three spaces of indent, the `>`, and one
    /// optional following space (CommonMark's own rule — which is why
    /// `>     indented` correctly yields four spaces of verse indentation).
    private static func stepQuoteMarker(_ line: Substring) -> Substring? {
        var index = line.startIndex
        var spaces = 0
        while index < line.endIndex, line[index] == " ", spaces < 3 {
            spaces += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex, line[index] == ">" else { return nil }
        index = line.index(after: index)
        if index < line.endIndex, line[index] == " " {
            index = line.index(after: index)
        }
        return line[index...]
    }

    // MARK: - Line splitting

    /// A source line and the terminator that followed it (empty at EOF without
    /// a trailing newline). CRLF, LF, and CR are each one line ending,
    /// and the original terminator is preserved on round trip.
    struct SourceLine {
        var content: String
        var terminator: String
    }

    static func splitLines(_ source: String) -> [SourceLine] {
        var lines: [SourceLine] = []
        var current = ""
        var index = source.startIndex

        while index < source.endIndex {
            let character = source[index]
            // CRLF is a *single* Swift `Character` — one grapheme cluster — so
            // it must be matched as such. Scanning for a lone "\r" first would
            // never fire, and every CRLF document would come back as one line.
            if character == "\r\n" {
                lines.append(SourceLine(content: current, terminator: "\r\n"))
                index = source.index(after: index)
                current = ""
            } else if character == "\r" {
                lines.append(SourceLine(content: current, terminator: "\r"))
                index = source.index(after: index)
                current = ""
            } else if character == "\n" {
                lines.append(SourceLine(content: current, terminator: "\n"))
                index = source.index(after: index)
                current = ""
            } else {
                current.append(character)
                index = source.index(after: index)
            }
        }
        if !current.isEmpty {
            lines.append(SourceLine(content: current, terminator: ""))
        }
        return lines
    }

    static func joinLines(_ lines: [SourceLine]) -> String {
        lines.reduce(into: "") { $0 += $1.content + $1.terminator }
    }
}
