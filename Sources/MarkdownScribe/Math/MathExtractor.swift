//
//  MathExtractor.swift
//  MarkdownScribe
//
//  The source pre-pass: lifts `$$` display-math blocks out of the Markdown
//  source and leaves a sentinel paragraph in their place.
//

import Foundation

/// The result of the display-math pre-pass.
struct MathExtraction {
    /// The source with each math block replaced by a sentinel paragraph.
    let source: String
    /// Extracted blocks, indexed by the number in their sentinel.
    let blocks: [MathBlock]
    /// Recoverable problems worth surfacing to a batch tool. A live preview
    /// should ignore these; nothing here is fatal.
    let diagnostics: [String]

    var isEmpty: Bool { blocks.isEmpty }
}

/// Lifts `$$`-fenced display math out of Markdown source.
///
/// **Why a source pre-pass**, on the same reasoning as verse and definition
/// lists: swift-markdown's `Markup` types are structs over an opaque backing
/// store with internal initializers, so the AST is closed and math cannot be a
/// node kind. And `$$` is nobody's block syntax — CommonMark reads it as
/// ordinary paragraph text — so nothing downstream of the parser could recover
/// the block structure.
///
/// **Why it matters more here than for verse.** `<math>` is not on CommonMark's
/// HTML-block tag list, so display math written as raw MathML on its own line
/// parses as *inline* HTML and lands inside a `<p>`. A math element in a
/// paragraph is not a block box: it cannot be centred, cannot take block
/// margins, and cannot carry `break-inside: avoid` for the paginator. Going
/// through this pre-pass is what makes display math an actual block.
///
/// **Why it runs first**, before verse and before definition lists: a `$$`
/// interior is opaque source that may contain anything, `:` lines and `:::`
/// runs included. Extracting math first means neither later pass can misread
/// the inside of an expression. Those two passes previously carried their own
/// `$$` carve-outs for exactly this hazard; this replaces them.
///
/// Each block's lines are replaced **in place, preserving the line count**, so
/// every source range in the rest of the document stays valid — the same
/// contract `VerseExtractor` keeps, and for the same reason.
enum MathExtractor {

    /// This pre-pass's sentinel tag. See `SourceSentinel` for the delimiter and
    /// for why a sentinel is used rather than raw HTML in the source.
    static let tag = "MSMATH"

    static func sentinel(_ index: Int) -> String {
        SourceSentinel.make(tag: tag, index: index)
    }

    /// Whether `line`, already stripped of blockquote markers, is a `$$` fence.
    ///
    /// Exactly the delimiter and nothing else on the line. Bel Writer's editor
    /// command inserts fences that way, and requiring it keeps a paragraph that
    /// merely *mentions* `$$…` from opening a block.
    static func isFence(_ line: Substring) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed == "$$"
    }

    // MARK: - Entry point

    /// `source` is expected to have been through `SourceSentinel.sanitized`
    /// already — `HTMLRenderer.renderBody` does that once for the whole
    /// pipeline. No pre-pass sanitizes for itself: this one happens to run
    /// first today, but a pass that strips delimiters is a pass that cannot
    /// safely be reordered.
    static func extract(_ source: String) -> MathExtraction {
        guard source.contains("$$") else {
            return MathExtraction(source: source, blocks: [], diagnostics: [])
        }

        var lines = VerseExtractor.splitLines(source)
        var blocks: [MathBlock] = []
        var diagnostics: [String] = []
        var codeFence: (character: Character, count: Int)?
        var index = 0

        while index < lines.count {
            let content = Substring(lines[index].content)
            let depth = VerseExtractor.quoteDepth(content)
            let lineBody = VerseExtractor.body(of: content, depth: depth) ?? content

            // Skip fenced code blocks, or a `$$` shown as a code sample would
            // be extracted as real math.
            if let open = codeFence {
                if VerseFence.closesCodeFence(lineBody, character: open.character, count: open.count) {
                    codeFence = nil
                }
                index += 1
                continue
            }
            if let open = VerseFence.codeFence(lineBody) {
                codeFence = open
                index += 1
                continue
            }

            guard isFence(lineBody) else {
                index += 1
                continue
            }

            // Collect to the closing fence, or to the end of the container.
            var cursor = index + 1
            var body: [String] = []
            var closed = false

            while cursor < lines.count {
                let line = Substring(lines[cursor].content)
                guard let inner = VerseExtractor.body(of: line, depth: depth) else {
                    // The container ended before the fence closed.
                    diagnostics.append(
                        "Display-math block opened on line \(index + 1) is not closed "
                        + "before its containing block ends; closing it implicitly.")
                    closed = true
                    break
                }
                if isFence(inner) {
                    cursor += 1
                    closed = true
                    break
                }
                body.append(String(inner))
                cursor += 1
            }

            if !closed {
                diagnostics.append(
                    "Display-math block opened on line \(index + 1) is not closed "
                    + "before the end of the document.")
            }

            let text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

            // An empty `$$ $$` is not math — it is what the editor's command
            // leaves behind before anything is typed into it. Leave it in the
            // source as the literal text it already was, so a document being
            // written does not flicker through an error state.
            guard !text.isEmpty else {
                index = min(cursor, lines.count)
                continue
            }

            blocks.append(MathBlock(source: text, line: index + 1))
            let end = min(cursor, lines.count)
            let replacementCount = replace(range: index..<end,
                                           in: &lines,
                                           withSentinel: sentinel(blocks.count - 1),
                                           depth: depth)
            index += replacementCount
        }

        return MathExtraction(source: VerseExtractor.joinLines(lines),
                              blocks: blocks,
                              diagnostics: diagnostics)
    }

    // MARK: - Sentinel substitution

    /// Overwrites `range` with the blank/sentinel/blank shape, keeping each
    /// line's original terminator so line-ending convention round-trips.
    /// Returns the number of lines the range now occupies.
    ///
    /// The same shape and the same reasoning as `VerseExtractor.replace`: the
    /// sentinel must sit alone in its own paragraph so it parses into whatever
    /// container the fence was in, and the surrounding lines must be blank so it
    /// cannot be absorbed into a neighbouring paragraph.
    private static func replace(range: Range<Int>,
                                in lines: inout [VerseExtractor.SourceLine],
                                withSentinel sentinel: String,
                                depth: Int) -> Int {
        let prefix = String(repeating: "> ", count: depth)
        let blankPrefix = String(repeating: ">", count: depth)

        // The shape needs at least two lines. A one-line block cannot occur —
        // a fence and its content are two lines at minimum — but an
        // unterminated fence at EOF can, and grows by one. That is at the very
        // end of the document, so no preceding source range shifts.
        if range.count < 2 {
            let terminator = lines[range.lowerBound].terminator.isEmpty
                ? "\n" : lines[range.lowerBound].terminator
            lines.replaceSubrange(range, with: [
                VerseExtractor.SourceLine(content: blankPrefix, terminator: terminator),
                VerseExtractor.SourceLine(content: prefix + sentinel, terminator: "")
            ])
            return 2
        }

        for offset in range {
            let position = offset - range.lowerBound
            lines[offset].content = position == 1 ? prefix + sentinel : blankPrefix
        }
        return range.count
    }

    // MARK: - Line mask

    /// Line indices occupied by display-math blocks, fences included.
    ///
    /// `SourceLineBreaks` needs to leave these alone whether or not
    /// `mathBlocks` is enabled: an expression's interior newlines are
    /// significant to whatever renders it, so rewrapping them is a rendering
    /// change either way. Sharing `isFence` with the extractor is what keeps
    /// the mask from drifting from what actually gets extracted — the contract
    /// `DefinitionListExtractor.lineMask` and `VerseFence` already keep.
    ///
    /// Takes line contents rather than a source string so the caller's line
    /// numbering is authoritative; a second split here could disagree at the
    /// margins and silently shift every index.
    static func lineMask(_ contents: [Substring]) -> IndexSet {
        guard contents.contains(where: { $0.contains("$$") }) else { return [] }

        var mask = IndexSet()
        var codeFence: (character: Character, count: Int)?
        var index = 0

        while index < contents.count {
            let content = contents[index]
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

            guard isFence(body) else {
                index += 1
                continue
            }

            mask.insert(index)
            var cursor = index + 1
            while cursor < contents.count {
                let line = contents[cursor]
                guard let inner = VerseExtractor.body(of: line, depth: depth) else { break }
                mask.insert(cursor)
                cursor += 1
                if isFence(inner) { break }
            }
            index = max(cursor, index + 1)
        }
        return mask
    }
}
