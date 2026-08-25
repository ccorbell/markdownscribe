//
//  SourceLineBreaks.swift
//  MarkdownScribe
//
//  Source-formatting transforms over Markdown line breaks: removing soft
//  line breaks so paragraphs become single source lines, and inserting
//  fixed-width line breaks — both under the contract that rendered output
//  is unchanged.
//

import Foundation
import Markdown

/// Reformats Markdown **source** line breaks without changing what the source
/// renders to: `unwrap` joins each paragraph's soft-broken lines into one
/// source line, and `wrap` inserts soft line breaks so source lines stay
/// within a fixed maximum width. Soft breaks render as a single space
/// (`HTMLRenderOptions.SoftBreak.space`), so replacing a newline with a space
/// — or a single space with a newline — is rendering-neutral; everything for
/// which a newline *is* significant is left untouched.
///
/// Only `Paragraph` content is ever edited. Structure comes from the parsed
/// AST (`parse(_:options:)` with block directives on), so code blocks,
/// headings, tables, HTML blocks, thematic breaks, and `@directive` blocks are
/// excluded by construction. Four regions parse as innocent paragraphs but
/// carry significant line breaks, and are excluded by a source-level line
/// mask instead: leading frontmatter (`Frontmatter` semantics), `:::verse`
/// blocks (recognized with the same `VerseFence` scan the verse pre-pass
/// uses), `$$` display-math blocks (from `MathExtractor.lineMask(_:)`), and
/// definition lists (from
/// `DefinitionListExtractor.lineMask(in:lines:parseOptions:)`). Each mask is
/// built by the pre-pass that owns the construct, so none of them can drift
/// from what actually gets extracted — a definition list's line breaks *are*
/// the construct, and joining them would render `<dl>` back to `<p>`; an
/// expression's interior newlines belong to whatever renders it, whether or
/// not `mathBlocks` is enabled. Paragraphs inside a block directive's body are
/// also skipped.
///
/// Hard line breaks — a line ending in two or more spaces, or in a backslash
/// (an *odd*-length trailing backslash run; `\\` is an escaped backslash and
/// the newline after it stays soft) — are preserved by both operations.
public enum SourceLineBreaks {

    /// The outcome of one transform: the new source, how many line breaks were
    /// removed (`unwrap`) or inserted (`wrap`), and an offset mapping so a
    /// caller can carry a caret or selection across the edit.
    public struct Result: Sendable {
        /// The transformed source. Identical to the input when
        /// `changeCount == 0`.
        public let text: String
        /// Number of line breaks removed (`unwrap`) or inserted (`wrap`).
        public let changeCount: Int

        let edits: [Edit]

        /// Maps a character offset in the *original* source to the
        /// corresponding offset in `text`. Offsets inside a replaced region
        /// clamp to that region's replacement, so a caret lands at the join
        /// or break point rather than drifting.
        public func mapOffset(_ offset: Int) -> Int {
            var shift = 0
            for edit in edits {
                if offset < edit.start { break }
                if offset >= edit.start + edit.oldLength {
                    shift += edit.newLength - edit.oldLength
                } else {
                    return edit.start + shift + min(offset - edit.start, edit.newLength)
                }
            }
            return offset + shift
        }
    }

    /// One ranged replacement, in `Character` offsets into the original
    /// source. Ascending and non-overlapping within a `Result`.
    struct Edit: Sendable {
        let start: Int
        let oldLength: Int
        let replacement: String
        var newLength: Int { replacement.count }
    }

    // MARK: - Unwrap

    /// Removes each soft line break in paragraph content — the newlines that
    /// render as a space — joining the lines with a single space. The
    /// following line's container prefix (blockquote markers up to the
    /// paragraph's quote depth, then leading indentation) is consumed by the
    /// join, so plain paragraphs, list-item paragraphs (lazy or indented
    /// continuation), and blockquote paragraphs all collapse correctly. Hard
    /// line breaks are kept.
    public static func unwrap(_ source: String) -> Result {
        let lines = splitLines(source)
        var edits: [Edit] = []

        for paragraph in targetParagraphs(in: source, lines: lines) {
            guard paragraph.lineRange.count > 1 else { continue }
            for index in paragraph.lineRange.dropLast() {
                let line = lines[index]
                guard !line.terminator.isEmpty,
                      !endsWithHardBreak(line.content) else { continue }

                let keptLength = line.content.count - trailingWhitespaceCount(line.content)
                let nextPrefixLength = continuationPrefixLength(
                    of: lines[index + 1].content,
                    quoteDepth: paragraph.quoteDepth)
                edits.append(Edit(
                    start: line.startOffset + keptLength,
                    oldLength: (line.content.count - keptLength)
                        + line.terminator.count
                        + nextPrefixLength,
                    replacement: " "))
            }
        }
        return result(applying: edits, to: source)
    }

    // MARK: - Wrap

    /// Inserts soft line breaks so paragraph source lines stay within
    /// `maxWidth` characters. Lines only ever *split* — joining is `unwrap`'s
    /// job, so a caller wanting a clean reflow runs `unwrap` first. Breaks
    /// happen only at a single interior space (a multi-space run or a tab is
    /// rendered verbatim, so replacing it would change output), never
    /// hyphenate, and never before a word that could reparse as block
    /// structure at the start of a line (a list marker, blockquote marker,
    /// ATX/setext run, code fence, `:::` fence, `$$`, thematic break, block
    /// directive, or raw-HTML opener) — such a line simply runs long, as does
    /// a single word longer than `maxWidth`.
    ///
    /// Continuation lines repeat the split line's own leading container
    /// prefix; a paragraph's first line in a list item contributes its prefix
    /// with the list marker blanked to spaces, aligning continuations under
    /// the item's content.
    public static func wrap(_ source: String, maxWidth: Int) -> Result {
        let width = max(1, maxWidth)
        let lines = splitLines(source)
        var edits: [Edit] = []

        for paragraph in targetParagraphs(in: source, lines: lines) {
            for (position, index) in paragraph.lineRange.enumerated() {
                let line = lines[index]
                guard line.content.count > width else { continue }

                let prefix = continuationPrefix(
                    forLine: line.content,
                    isFirstLine: position == 0,
                    inListItem: paragraph.inListItem)
                let (words, gaps) = tokens(in: line.content,
                                           from: prefix.contentStart,
                                           startOffset: prefix.length)
                guard words.count > 1 else { continue }

                let terminator = line.terminator.isEmpty ? "\n" : String(line.terminator)
                let replacement = terminator + prefix.text
                var currentLength = words[0].offset + words[0].length

                for wordIndex in 1..<words.count {
                    let gap = gaps[wordIndex - 1]
                    let word = words[wordIndex]
                    let candidate = currentLength + gap.length + word.length
                    if candidate > width, gap.isSingleSpace,
                       !isHazardousLineStart(word.text) {
                        edits.append(Edit(start: line.startOffset + gap.offset,
                                          oldLength: 1,
                                          replacement: replacement))
                        currentLength = prefix.text.count + word.length
                    } else {
                        currentLength = candidate
                    }
                }
            }
        }
        return result(applying: edits, to: source)
    }

    // MARK: - Rendering invariant

    /// Whether two sources render to byte-identical HTML fragments under the
    /// options these transforms are defined against: soft breaks as spaces,
    /// verse blocks, definition lists and block directives recognized,
    /// frontmatter stripped.
    /// Both `unwrap` and `wrap` guarantee this holds between their input and
    /// output; callers can use it as a belt-and-braces guard before applying
    /// a transform to a live document.
    public static func rendersIdentically(_ original: String, _ transformed: String) -> Bool {
        guard original != transformed else { return true }
        let renderer = HTMLRenderer(options: HTMLRenderOptions(softBreak: .space,
                                                               verseBlocks: true,
                                                               definitionLists: true))
        return renderer.renderFragment(markdown: original, parseOptions: [.parseBlockDirectives])
            == renderer.renderFragment(markdown: transformed, parseOptions: [.parseBlockDirectives])
    }

    // MARK: - Target selection

    /// A paragraph both operations may edit: its 0-based source-line range and
    /// the container facts the line math needs.
    private struct TargetParagraph {
        let lineRange: ClosedRange<Int>
        let quoteDepth: Int
        let inListItem: Bool
    }

    /// Parses `source` and collects the paragraphs whose newlines are fair
    /// game, excluding paragraphs that overlap the frontmatter/verse line
    /// mask, sit inside a block directive, or are `$$` display math.
    private static func targetParagraphs(in source: String, lines: [Line]) -> [TargetParagraph] {
        guard !lines.isEmpty else { return [] }
        let document = parse(source, options: [.parseBlockDirectives])

        var masked = frontMatterLines(lines)
        masked.formUnion(verseLines(lines))
        masked.formUnion(MathExtractor.lineMask(lines.map(\.content)))
        masked.formUnion(DefinitionListExtractor.lineMask(in: source,
                                                          lines: lines,
                                                          parseOptions: [.parseBlockDirectives]))

        var collector = ParagraphCollector()
        collector.visit(document)

        var targets: [TargetParagraph] = []
        for paragraph in collector.paragraphs {
            guard let range = paragraph.range else { continue }
            let start = range.lowerBound.line - 1
            let end = range.upperBound.line - 1
            guard start >= 0, end < lines.count, start <= end else { continue }
            guard !masked.intersects(integersIn: start...end) else { continue }

            var quoteDepth = 0
            var inListItem = false
            var inDirective = false
            var ancestor = paragraph.parent
            while let node = ancestor {
                if node is BlockQuote { quoteDepth += 1 }
                if node is ListItem { inListItem = true }
                if node is BlockDirective { inDirective = true }
                ancestor = node.parent
            }
            guard !inDirective else { continue }

            targets.append(TargetParagraph(lineRange: start...end,
                                           quoteDepth: quoteDepth,
                                           inListItem: inListItem))
        }
        return targets
    }

    private struct ParagraphCollector: MarkupWalker {
        var paragraphs: [Paragraph] = []
        mutating func visitParagraph(_ paragraph: Paragraph) {
            // No descent: paragraphs contain only inline content.
            paragraphs.append(paragraph)
        }
    }

    // MARK: - Line mask

    /// Lines occupied by a leading frontmatter block, per `Frontmatter.split`
    /// semantics: first line exactly `---`, a closing `---`, and every
    /// non-blank line between carrying a `key:` with a non-empty key.
    private static func frontMatterLines(_ lines: [Line]) -> IndexSet {
        guard let first = lines.first, isFrontMatterDelimiter(first.content) else { return [] }
        for index in 1..<lines.count {
            let content = lines[index].content
            if isFrontMatterDelimiter(content) { return IndexSet(integersIn: 0...index) }
            if content.allSatisfy(\.isWhitespace) { continue }
            guard let colon = content.firstIndex(of: ":"),
                  !content[..<colon].trimmingCharacters(in: .whitespaces).isEmpty else {
                return []
            }
        }
        return []
    }

    private static func isFrontMatterDelimiter(_ content: Substring) -> Bool {
        var trimmed = content
        while let last = trimmed.last, last == " " || last == "\t" {
            trimmed = trimmed.dropLast()
        }
        return trimmed == "---"
    }

    /// Lines occupied by `:::verse` blocks (fence lines included), recognized
    /// with the same scan the verse pre-pass uses — including skipping fenced
    /// code so a `:::verse` shown as a code sample isn't masked, and closing
    /// implicitly when the containing blockquote ends or the document does.
    private static func verseLines(_ lines: [Line]) -> IndexSet {
        guard lines.contains(where: { $0.content.contains(":::") }) else { return [] }
        var mask = IndexSet()
        var diagnostics: [String] = []
        var codeFence: (character: Character, count: Int)?
        var index = 0

        while index < lines.count {
            let content = lines[index].content
            let depth = VerseExtractor.quoteDepth(content)
            let body = VerseExtractor.body(of: content, depth: depth) ?? content

            if let open = codeFence {
                if VerseFence.closesCodeFence(body, character: open.character, count: open.count) {
                    codeFence = nil
                }
                index += 1
                continue
            }
            if let open = VerseFence.codeFence(body) {
                codeFence = open
                index += 1
                continue
            }
            guard let fence = VerseFence.opening(body, diagnostics: &diagnostics) else {
                index += 1
                continue
            }

            // Consume through the closing fence, honoring nested openers the
            // way `VerseExtractor.parseBlock` does; the container ending (a
            // line no longer at the fence's quote depth) closes implicitly.
            var openFences = [fence.colonCount]
            var cursor = index + 1
            while cursor < lines.count, !openFences.isEmpty {
                guard let lineBody = VerseExtractor.body(of: lines[cursor].content, depth: depth) else {
                    break
                }
                if VerseFence.isClosing(lineBody, forOpeningRun: openFences.last!) {
                    openFences.removeLast()
                } else if let nested = VerseFence.opening(lineBody, diagnostics: &diagnostics) {
                    openFences.append(nested.colonCount)
                }
                cursor += 1
            }
            mask.insert(integersIn: index..<cursor)
            index = cursor
        }
        return mask
    }

    // MARK: - Line math

    /// A source line: content (no terminator), the terminator that followed it
    /// (`"\n"`, `"\r\n"`, `"\r"` — each one `Character` — or empty at EOF),
    /// and the character offset of the content's first character.
    struct Line {
        let content: Substring
        let terminator: Substring
        let startOffset: Int
    }

    /// Splits into lines by `Character`, so a CRLF — a *single* grapheme —
    /// counts as one terminator character and offsets stay consistent with
    /// `String`/`AttributedString.characters` indexing.
    static func splitLines(_ source: String) -> [Line] {
        var lines: [Line] = []
        var lineStart = source.startIndex
        var lineStartOffset = 0
        var index = source.startIndex
        var offset = 0

        while index < source.endIndex {
            let character = source[index]
            let next = source.index(after: index)
            if character == "\n" || character == "\r" || character == "\r\n" {
                lines.append(Line(content: source[lineStart..<index],
                                  terminator: source[index..<next],
                                  startOffset: lineStartOffset))
                lineStart = next
                lineStartOffset = offset + 1
            }
            offset += 1
            index = next
        }
        lines.append(Line(content: source[lineStart...],
                          terminator: source[source.endIndex...],
                          startOffset: lineStartOffset))
        return lines
    }

    /// Whether a paragraph line ends in a Markdown hard line break: two or
    /// more trailing spaces, or an odd-length trailing backslash run (even
    /// runs are escaped backslashes; the newline after them is soft).
    static func endsWithHardBreak(_ content: Substring) -> Bool {
        if content.hasSuffix("  ") { return true }
        var backslashes = 0
        for character in content.reversed() {
            guard character == "\\" else { break }
            backslashes += 1
        }
        return backslashes % 2 == 1
    }

    private static func trailingWhitespaceCount(_ content: Substring) -> Int {
        var count = 0
        for character in content.reversed() {
            guard character == " " || character == "\t" else { break }
            count += 1
        }
        return count
    }

    /// Length in characters of a continuation line's container prefix: up to
    /// `quoteDepth` blockquote markers (tolerating fewer — lazy continuation
    /// may omit them), then all leading whitespace. This is what a join
    /// consumes; the paragraph strips the same characters when parsing, so
    /// consuming them is rendering-neutral.
    private static func continuationPrefixLength(of content: Substring, quoteDepth: Int) -> Int {
        var rest = content
        var stripped = 0
        while stripped < quoteDepth, let stepped = VerseExtractor.body(of: rest, depth: 1) {
            rest = stepped
            stripped += 1
        }
        rest = rest.drop { $0 == " " || $0 == "\t" }
        return content.count - rest.count
    }

    // MARK: - Wrap helpers

    private struct ContinuationPrefix {
        let text: String
        let contentStart: Substring.Index
        let length: Int
    }

    /// The prefix a split line's continuations repeat, and where the line's
    /// own content begins. A continuation line's prefix is its literal leading
    /// run of spaces, tabs, and `>` markers. A first line additionally blanks
    /// a list marker (`-`/`+`/`*`, or 1–9 digits plus `.`/`)`) and its
    /// following whitespace into spaces, so continuations align under the
    /// item's content without repeating the marker.
    private static func continuationPrefix(forLine content: Substring,
                                           isFirstLine: Bool,
                                           inListItem: Bool) -> ContinuationPrefix {
        var text = ""
        var index = content.startIndex
        var length = 0
        while index < content.endIndex {
            let character = content[index]
            guard character == " " || character == "\t" || character == ">" else { break }
            text.append(character)
            length += 1
            index = content.index(after: index)
        }

        if isFirstLine, inListItem, index < content.endIndex {
            var markerLength = 0
            var probe = index
            let first = content[index]
            if first == "-" || first == "+" || first == "*" {
                markerLength = 1
                probe = content.index(after: index)
            } else if first.isASCII, first.isNumber {
                var digits = 0
                while probe < content.endIndex, content[probe].isASCII, content[probe].isNumber {
                    digits += 1
                    probe = content.index(after: probe)
                }
                if (1...9).contains(digits), probe < content.endIndex,
                   content[probe] == "." || content[probe] == ")" {
                    markerLength = digits + 1
                    probe = content.index(after: probe)
                } else {
                    markerLength = 0
                }
            }
            if markerLength > 0, probe < content.endIndex,
               content[probe] == " " || content[probe] == "\t" {
                var whitespace = ""
                while probe < content.endIndex,
                      content[probe] == " " || content[probe] == "\t" {
                    whitespace.append(content[probe])
                    probe = content.index(after: probe)
                }
                text += String(repeating: " ", count: markerLength) + whitespace
                length += markerLength + whitespace.count
                index = probe
            }
        }
        return ContinuationPrefix(text: text, contentStart: index, length: length)
    }

    private struct Word {
        let text: Substring
        let offset: Int
        let length: Int
    }

    private struct Gap {
        let offset: Int
        let length: Int
        let isSingleSpace: Bool
    }

    /// Splits a line's content (from `start`, which is never whitespace) into
    /// alternating words and whitespace gaps; `gaps[k - 1]` precedes
    /// `words[k]`, and a trailing gap (e.g. a hard break's two spaces) has no
    /// following word and is never a break candidate.
    private static func tokens(in content: Substring,
                               from start: Substring.Index,
                               startOffset: Int) -> (words: [Word], gaps: [Gap]) {
        var words: [Word] = []
        var gaps: [Gap] = []
        var index = start
        var offset = startOffset

        while index < content.endIndex {
            let runStart = index
            let runStartOffset = offset
            let isWhitespace = content[index] == " " || content[index] == "\t"
            while index < content.endIndex,
                  (content[index] == " " || content[index] == "\t") == isWhitespace {
                offset += 1
                index = content.index(after: index)
            }
            let length = offset - runStartOffset
            if isWhitespace {
                gaps.append(Gap(offset: runStartOffset,
                                length: length,
                                isSingleSpace: length == 1 && content[runStart] == " "))
            } else {
                words.append(Word(text: content[runStart..<index],
                                  offset: runStartOffset,
                                  length: length))
            }
        }
        return (words, gaps)
    }

    /// Whether `word`, placed at the start of a paragraph continuation line,
    /// could reparse as block structure and so must not begin a wrapped line.
    /// Deliberately conservative: a false positive just leaves a line long.
    static func isHazardousLineStart(_ word: Substring) -> Bool {
        guard let first = word.first else { return true }
        switch first {
        case ">":
            return true
        case "-":
            // Bare marker, setext level-2 underline, thematic break.
            return word.allSatisfy { $0 == "-" }
        case "+":
            return word.count == 1
        case "*":
            // Bare marker or thematic break ("**" alone is inert emphasis text).
            return word.count == 1 || (word.count >= 3 && word.allSatisfy { $0 == "*" })
        case "_":
            return word.count >= 3 && word.allSatisfy { $0 == "_" }
        case "=":
            // Setext level-1 underline.
            return word.allSatisfy { $0 == "=" }
        case "#":
            // A bare run of 1–6 hashes is an ATX heading opener; "#tag" is not.
            return word.count <= 6 && word.allSatisfy { $0 == "#" }
        case "`", "~":
            return word.prefix(while: { $0 == first }).count >= 3
        case ":":
            // A lone colon at line start is a definition-list marker; `:::` a
            // verse fence.
            return word == ":" || word.hasPrefix(":::")
        case "$":
            // Deliberately broader than `MathExtractor.isFence`, which requires
            // the fence to be alone on its line. This asks a different
            // question: could this word, moved to the start of a line, *become*
            // block syntax? A wrap has to be conservative where extraction is
            // exact, so any `$$`-leading word stays where it is.
            return word.hasPrefix("$$")
        case "@":
            // A block directive opener (`@name`) can begin a block.
            return word.dropFirst().first?.isLetter == true
        case "<":
            // Raw-HTML block openers (types 1–6) can interrupt a paragraph.
            return true
        case "0"..."9":
            // An ordered-list marker is digits plus a lone "." or ")".
            let digits = word.prefix { $0.isASCII && $0.isNumber }
            return (1...9).contains(digits.count) && ["." , ")"].contains(word[digits.endIndex...])
        default:
            return false
        }
    }

    // MARK: - Edit application

    private static func result(applying edits: [Edit], to source: String) -> Result {
        guard !edits.isEmpty else {
            return Result(text: source, changeCount: 0, edits: [])
        }
        var text = ""
        text.reserveCapacity(source.count)
        var cursor = source.startIndex
        var cursorOffset = 0
        for edit in edits {
            let start = source.index(cursor, offsetBy: edit.start - cursorOffset)
            text += source[cursor..<start]
            text += edit.replacement
            cursor = source.index(start, offsetBy: edit.oldLength)
            cursorOffset = edit.start + edit.oldLength
        }
        text += source[cursor...]
        return Result(text: text, changeCount: edits.count, edits: edits)
    }
}
