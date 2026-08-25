//
//  DefinitionListExtractor.swift
//  MarkdownScribe
//
//  The source pre-pass: lifts definition lists out of the Markdown source and
//  leaves a sentinel paragraph in their place.
//

import Foundation
import Markdown

/// Recognizes PHP Markdown Extra-style definition lists — a term line followed
/// by one or more `:`-marked definition lines — and lifts them out of the
/// source ahead of parsing.
///
/// ```
/// Apple
/// Malus
/// :   Pomaceous fruit.
/// :   A computer company.
/// ```
///
/// A blank line may separate the terms from their definitions, and definitions
/// from each other. That form is the canonical example in both reference
/// dialects, so it is accepted; it changes nothing about the **output**, which
/// is always tight — a `dd` holds inline content, never a wrapped paragraph.
///
/// ```
/// Apple
///
/// :   Pomaceous fruit.
/// ```
///
/// **Why a source pre-pass rather than an AST node:** swift-markdown's `Markup`
/// types are structs over an opaque backing store with internal initializers,
/// so a new node kind cannot be introduced — the same constraint that shapes
/// `VerseExtractor`. cmark has no definition-list extension either, so the
/// construct has to be handled ahead of the parser.
///
/// **Why the parser still does the hard part:** a term line is
/// indistinguishable from a paragraph line until its successor is seen, so the
/// naive approach is a hand-rolled block scanner that re-derives which lines
/// are prose. Instead this parses once and walks `Paragraph` nodes: headings,
/// tables, code blocks, HTML blocks, and setext runs are then excluded *by
/// construction* rather than by a scanner that has to anticipate them.
///
/// The dialect is deliberately narrow (see `HTMLRenderOptions.definitionLists`):
/// colon markers only, single-line terms, and inline definition content.
enum DefinitionListExtractor {

    /// This pre-pass's sentinel tag. Verse runs first, so by the time this
    /// scan happens verse content has already left the source — a `:` line
    /// inside a verse block can never be read as a definition.
    static let tag = "MSDEFS"

    /// One definition list found in the source.
    struct Run {
        /// The 0-based source lines the list occupies, blank separator lines
        /// included. They all collapse to the single sentinel line.
        let lineRange: ClosedRange<Int>
        /// The container prefix of the run's first line, carried onto the
        /// sentinel so the list stays in the blockquote it was written in.
        let prefix: String
        /// The run starts or ends part-way through a paragraph, so the
        /// sentinel needs a blank line separating it from the lines of that
        /// paragraph it does not cover. Without one the sentinel would share a
        /// paragraph with prose, and the line-based splice would eat the prose.
        let needsLeadingBlank: Bool
        let needsTrailingBlank: Bool
        let list: DefinitionList
    }

    // MARK: - Entry points

    /// Lifts every definition list out of `source`.
    ///
    /// `parseOptions` must match what the caller will parse the rewritten
    /// source with, so both passes agree on what a paragraph is.
    ///
    /// `source` is expected to have been through `SourceSentinel.sanitized`
    /// already — `HTMLRenderer.renderBody` does that once for the whole
    /// pipeline. This pass deliberately does **not** sanitize: it runs after
    /// verse, and stripping delimiters here would destroy the sentinels verse
    /// has just written.
    static func extract(_ source: String,
                        parseOptions: ParseOptions = .init()) -> DefinitionListExtraction {
        let lines = SourceLineBreaks.splitLines(source)
        let found = runs(in: source, lines: lines, parseOptions: parseOptions)
        guard !found.isEmpty else {
            return DefinitionListExtraction(source: source, lists: [])
        }

        let edits = found.enumerated().map { index, run in
            // A blank continuation line keeps the container but ends the
            // paragraph: inside a blockquote that is the markers alone,
            // elsewhere it is genuinely empty.
            let blank = String(run.prefix.reversed()
                .drop { $0 == " " || $0 == "\t" }
                .reversed())
            var replacement = run.needsLeadingBlank ? blank + "\n" : ""
            replacement += run.prefix + SourceSentinel.make(tag: tag, index: index)
            if run.needsTrailingBlank { replacement += "\n" + blank }
            return (start: lines[run.lineRange.lowerBound].startOffset,
                    end: lines[run.lineRange.upperBound].startOffset
                       + lines[run.lineRange.upperBound].content.count,
                    replacement: replacement)
        }
        return DefinitionListExtraction(source: applying(edits, to: source),
                                        lists: found.map(\.list))
    }

    /// The source lines occupied by definition lists.
    ///
    /// `SourceLineBreaks` masks these: a definition list's line breaks *are*
    /// the construct, so joining them would render `<dl>` back to `<p>`. Going
    /// through the same run analysis the pre-pass uses is what stops the two
    /// from drifting apart.
    static func lineMask(in source: String,
                         lines: [SourceLineBreaks.Line],
                         parseOptions: ParseOptions) -> IndexSet {
        var mask = IndexSet()
        for run in runs(in: source, lines: lines, parseOptions: parseOptions) {
            mask.insert(integersIn: run.lineRange.lowerBound...run.lineRange.upperBound)
        }
        return mask
    }

    // MARK: - Run discovery

    static func runs(in source: String,
                     lines: [SourceLineBreaks.Line],
                     parseOptions: ParseOptions) -> [Run] {
        // Cheap bail before paying for a parse. Deliberately permissive about
        // container prefixes: a false positive costs one parse, a false
        // negative would lose a list.
        guard !lines.isEmpty, containsCandidateMarker(source) else { return [] }

        var found: [Run] = []
        collectRuns(in: parse(source, options: parseOptions), lines: lines, into: &found)
        return found
    }

    /// Walks the tree, gathering each container's **adjacent** paragraphs and
    /// handing them to the assembler. Adjacency is the whole point: a
    /// definition and its terms may sit in separate paragraphs, but only if
    /// nothing comes between them.
    private static func collectRuns(in markup: Markup,
                                    lines: [SourceLineBreaks.Line],
                                    into found: inout [Run]) {
        var adjacent: [ClassifiedParagraph] = []

        for child in markup.children {
            if child is Paragraph {
                // A paragraph that can't take part (display math, a list
                // item's marker line) breaks the run rather than being skipped
                // over — the paragraphs either side of it are not adjacent.
                if let classified = classify(child as! Paragraph, lines: lines) {
                    adjacent.append(classified)
                    continue
                }
                assemble(adjacent, into: &found)
                adjacent = []
                continue
            }
            assemble(adjacent, into: &found)
            adjacent = []
            collectRuns(in: child, lines: lines, into: &found)
        }
        assemble(adjacent, into: &found)
    }

    // MARK: - Assembly

    /// Builds runs from a sequence of adjacent paragraphs.
    ///
    /// The shape required is `(term+ definition+)+`, with one extra rule that
    /// only matters once blank lines are allowed: **a group's terms all come
    /// from a single paragraph.** Without it, an ordinary paragraph of prose
    /// sitting above a definition list would be swallowed as an extra term.
    /// When two term blocks meet, the earlier one is prose — whatever was
    /// already complete is emitted, and the run restarts at the later block.
    ///
    /// A run is tracked at *line* granularity, not paragraph granularity: it
    /// ends at the last definition line, which may sit part-way through a
    /// paragraph whose trailing lines are dangling terms. Those lines stay
    /// prose, separated from the sentinel by an inserted blank line.
    private static func assemble(_ paragraphs: [ClassifiedParagraph],
                                 into found: inout [Run]) {
        guard !paragraphs.isEmpty else { return }

        var groups: [DefinitionList.Group] = []
        var terms: [String] = []
        var definitions: [String] = []
        var start: (line: Int, prefix: String, paragraphStart: Int)?
        var termsFrom: Int?
        /// The last point at which the run was a complete `(term+ definition+)+`
        /// — always a definition line. Emitting rolls back to here, so trailing
        /// terms never end up inside the list.
        var complete: (groups: [DefinitionList.Group], line: Int, paragraphEnd: Int)?

        func reset() {
            groups = []
            terms = []
            definitions = []
            start = nil
            termsFrom = nil
            complete = nil
        }

        func emit() {
            if let start, let complete, !complete.groups.isEmpty {
                found.append(Run(lineRange: start.line...complete.line,
                                 prefix: start.prefix,
                                 needsLeadingBlank: start.line != start.paragraphStart,
                                 needsTrailingBlank: complete.line != complete.paragraphEnd,
                                 list: DefinitionList(groups: complete.groups)))
            }
            reset()
        }

        for paragraph in paragraphs {
            for entry in paragraph.entries {
                switch entry.item {
                case let .term(text):
                    if !definitions.isEmpty {
                        // Definitions were open: this term opens the next group.
                        groups.append(DefinitionList.Group(terms: terms,
                                                           definitions: definitions))
                        terms = []
                        definitions = []
                    } else if !terms.isEmpty, termsFrom != paragraph.startLine {
                        // Two term blocks in a row, from different paragraphs.
                        // The earlier one was prose.
                        emit()
                    }
                    if start == nil {
                        start = (entry.line, entry.prefix, paragraph.startLine)
                    }
                    termsFrom = paragraph.startLine
                    terms.append(text)

                case let .definition(text):
                    guard !terms.isEmpty else {
                        // A definition with nothing above it to define.
                        emit()
                        continue
                    }
                    definitions.append(text)
                    complete = (groups + [DefinitionList.Group(terms: terms,
                                                               definitions: definitions)],
                                entry.line,
                                paragraph.endLine)
                }
            }
        }
        emit()
    }

    // MARK: - Classification

    /// One paragraph's lines, classified — or `nil` when the paragraph can't
    /// take part in a definition list at all.
    private struct ClassifiedParagraph {
        let startLine: Int
        let endLine: Int
        let entries: [Entry]
    }

    /// One source line's classification, with what the sentinel would need to
    /// stand in its place.
    private struct Entry {
        let line: Int
        let prefix: String
        let item: Item
    }

    private enum Item {
        case term(String)
        case definition(String)
    }

    private static func classify(_ paragraph: Paragraph,
                                 lines: [SourceLineBreaks.Line]) -> ClassifiedParagraph? {
        guard let range = paragraph.range else { return nil }
        let start = range.lowerBound.line - 1
        let end = range.upperBound.line - 1
        guard start >= 0, end < lines.count, start <= end else { return nil }

        var quoteDepth = 0
        var ancestor = paragraph.parent
        while let node = ancestor {
            if node is BlockQuote { quoteDepth += 1 }
            // A directive's body is the customizer's to interpret, and its
            // source ranges are the block-directive parser's rather than
            // cmark's. Left alone, as `SourceLineBreaks` leaves it.
            if node is BlockDirective { return nil }
            ancestor = node.parent
        }

        // A list item's first paragraph shares its first line with the item
        // marker (`- Apple`), which is neither container prefix nor content:
        // collapsing that line would take the marker with it and dissolve the
        // list. Later paragraphs in the same item are indented normally and
        // are fine. This is the same corner `VerseExtractor` declines, for the
        // same reason — the fix is CommonMark's container-continuation rules.
        if paragraph.parent is ListItem, paragraph.indexInParent == 0 { return nil }

        let bodies = (start...end).map { body(of: lines[$0].content, quoteDepth: quoteDepth) }

        // `$$` display math parses as an ordinary paragraph and its interior
        // lines belong to whatever renders it. With `mathBlocks` on this is
        // already gone — `MathExtractor` runs first and has replaced the block
        // with a sentinel — but the guard stays for the case where it is off,
        // where an author's `$$` is still not a term. Asked of the pre-pass
        // that owns the construct, so the two cannot disagree about what a
        // fence looks like.
        guard !MathExtractor.isFence(Substring(bodies[0])) else { return nil }

        let entries = (start...end).map { line -> Entry in
            let content = lines[line].content
            let body = bodies[line - start]
            let prefix = String(content.prefix(content.count - body.count))
            if let definition = definitionContent(of: body) {
                return Entry(line: line, prefix: prefix, item: .definition(definition))
            }
            return Entry(line: line, prefix: prefix, item: .term(trimmed(body)))
        }
        return ClassifiedParagraph(startLine: start, endLine: end, entries: entries)
    }

    /// A definition line's content, or `nil` when the line is a term.
    ///
    /// The marker is a colon followed by whitespace, or a colon alone — so
    /// `::` and a `:::` verse fence are terms, not definitions. Every space
    /// and tab after the marker is part of the marker, and trailing whitespace
    /// is dropped so a line that ends in a hard-break run doesn't smuggle one
    /// into the `dd`.
    static func definitionContent(of body: Substring) -> String? {
        guard body.first == ":" else { return nil }
        let rest = body.dropFirst()
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return trimmed(rest.drop { $0 == " " || $0 == "\t" })
    }

    /// Whether any line could carry a definition marker. Container prefixes are
    /// stripped permissively — this only decides whether to parse.
    private static func containsCandidateMarker(_ source: String) -> Bool {
        for line in source.split(whereSeparator: \.isNewline) {
            var rest = line.drop { $0 == " " || $0 == "\t" }
            while rest.first == ">" {
                rest = rest.dropFirst()
                if rest.first == " " { rest = rest.dropFirst() }
                rest = rest.drop { $0 == " " || $0 == "\t" }
            }
            guard rest.first == ":" else { continue }
            let after = rest.dropFirst()
            if after.isEmpty || after.first == " " || after.first == "\t" { return true }
        }
        return false
    }

    // MARK: - Line bodies

    /// A paragraph line stripped of its container prefix: up to `quoteDepth`
    /// blockquote markers (tolerating fewer — a lazy continuation may omit
    /// them), then all leading whitespace.
    ///
    /// Leading whitespace can be dropped unconditionally because these lines
    /// are known to belong to a paragraph: indentation inside one is never a
    /// code block, and `>` at the start of a paragraph line is always a
    /// container marker (a real `>` would have started a blockquote).
    static func body(of content: Substring, quoteDepth: Int) -> Substring {
        var rest = content
        var stripped = 0
        while stripped < quoteDepth, let stepped = VerseExtractor.body(of: rest, depth: 1) {
            rest = stepped
            stripped += 1
        }
        return rest.drop { $0 == " " || $0 == "\t" }
    }

    private static func trimmed(_ body: Substring) -> String {
        var rest = body
        while let last = rest.last, last == " " || last == "\t" {
            rest = rest.dropLast()
        }
        return String(rest)
    }

    // MARK: - Rewriting

    /// Applies ascending, non-overlapping replacements stated in `Character`
    /// offsets. Runs are discovered in document order and never overlap, so
    /// the edits are already sorted.
    private static func applying(_ edits: [(start: Int, end: Int, replacement: String)],
                                 to source: String) -> String {
        var output = ""
        output.reserveCapacity(source.count)
        var cursor = source.startIndex
        var cursorOffset = 0

        for edit in edits {
            let start = source.index(cursor, offsetBy: edit.start - cursorOffset)
            let end = source.index(start, offsetBy: edit.end - edit.start)
            output += source[cursor..<start]
            output += edit.replacement
            cursor = end
            cursorOffset = edit.end
        }
        output += source[cursor...]
        return output
    }
}
