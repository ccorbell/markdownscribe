//
//  InlineMathExtractor.swift
//  MarkdownScribe
//
//  The source pre-pass for `$…$` inline math: lifts each span out of the
//  Markdown source and leaves an inline sentinel in its place.
//

import Foundation

/// The result of the inline-math pre-pass.
struct InlineMathExtraction {
    /// The source with each span replaced by a sentinel.
    let source: String
    /// Extracted spans, indexed by the number in their sentinel.
    let spans: [MathSpan]

    var isEmpty: Bool { spans.isEmpty }
}

/// Lifts `$…$` spans out of Markdown source.
///
/// **Why a source pre-pass, when this used to live in the emitter.** The old version
/// recognized a span on a single `Text` run, exactly as `highlightMarks` does. That
/// works only while the span's content survives parsing as one run, and it very often
/// does not: the parser shreds `$<mfrac>…</mfrac>$` into a `Text`, several
/// `InlineHTML` nodes and another `Text`, and it splits `$a*b*c$` on the emphasis.
/// No run ever holds the whole span, so the delimiters came through as literal text.
/// Running before the parser is the only way to see the span whole, and it fixes
/// every dialect at once rather than one notation at a time.
///
/// **What it costs.** Two things the emitter version got for free:
///
/// - *Code spans must be tracked by hand.* The parser had already made a code span
///   its own node, so `` `$x$` `` was naturally exempt. Here, backtick runs are
///   matched explicitly (see `scan`).
/// - *It is source-level*, so it does not apply to `renderFragment(_ document:)`,
///   which takes an already-parsed AST. The same limitation the other pre-pass
///   constructs have.
///
/// **Where it runs.** After `MathExtractor`, so a `$$` fence is never seen as two
/// inline delimiters and a display block's interior is already gone; before verse and
/// definition lists, whose content may legitimately contain a span. Its sentinel is
/// *inline* — inside a line rather than alone on one — so it splices with
/// `SourceSentinel.replacingInline` rather than the line-based splice the block
/// constructs use.
enum InlineMathExtractor {

    /// This pre-pass's sentinel tag. See `SourceSentinel`.
    static let tag = "MSIMATH"

    static func sentinel(_ index: Int) -> String {
        SourceSentinel.make(tag: tag, index: index)
    }

    // MARK: - Entry point

    /// `source` is expected to have been through `SourceSentinel.sanitized` already —
    /// `HTMLRenderer.renderBody` does that once for the whole pipeline.
    static func extract(_ source: String) -> InlineMathExtraction {
        guard source.contains("$") else {
            return InlineMathExtraction(source: source, spans: [])
        }

        var lines = VerseExtractor.splitLines(source)
        var spans: [MathSpan] = []
        var codeFence: (character: Character, count: Int)?

        for index in lines.indices {
            let content = Substring(lines[index].content)
            let depth = VerseExtractor.quoteDepth(content)
            let body = VerseExtractor.body(of: content, depth: depth) ?? content

            // Skip fenced code blocks, or a `$x$` shown as a code sample would be
            // extracted as real math.
            if let open = codeFence {
                if VerseFence.closesCodeFence(body, character: open.character, count: open.count) {
                    codeFence = nil
                }
                continue
            }
            if let open = VerseFence.codeFence(body) {
                codeFence = open
                continue
            }
            guard lines[index].content.contains("$") else { continue }

            lines[index].content = scan(lines[index].content, line: index + 1, into: &spans)
        }

        return InlineMathExtraction(source: VerseExtractor.joinLines(lines), spans: spans)
    }

    // MARK: - Span recognition

    /// Rewrites one line, replacing each valid span with its sentinel.
    ///
    /// A span is valid when its content is non-empty, starts and ends with
    /// non-whitespace, and the closing `$` is not followed by a digit. That is
    /// Pandoc's rule, and every clause of it earns its place against prose: the
    /// whitespace clauses leave `$5 and $10` alone, because `5 and ` ends in a space;
    /// the trailing-digit clause leaves `$5-$8` alone, where the whitespace clauses
    /// alone would have read `5-` as an expression. An opener that never validly
    /// closes stays literal, and scanning resumes just after it — the `$` just
    /// examined may itself open a later valid span.
    private static func scan(_ line: String, line number: Int, into spans: inout [MathSpan]) -> String {
        var output = ""
        var index = line.startIndex

        while index < line.endIndex {
            let character = line[index]

            switch character {
            case "\\":
                // A Markdown (or LaTeX) escape: the next character is literal, so a
                // `\$` can never open or close a span.
                output.append(character)
                index = line.index(after: index)
                if index < line.endIndex {
                    output.append(line[index])
                    index = line.index(after: index)
                }

            case "`":
                // Code spans are exempt, and this is the bookkeeping the emitter
                // version got for free from the parser.
                let run = runLength(of: "`", in: line, from: index)
                let afterOpen = line.index(index, offsetBy: run)
                if let close = closingBacktickRun(of: run, in: line, from: afterOpen) {
                    let end = line.index(close, offsetBy: run)
                    output += line[index..<end]
                    index = end
                } else {
                    // Unmatched backticks are literal, as CommonMark has them.
                    output += line[index..<afterOpen]
                    index = afterOpen
                }

            case "$":
                let next = line.index(after: index)
                // A stray `$$` is not two inline delimiters. Display blocks are
                // already gone by now, so what remains is either an empty fence pair
                // the extractor deliberately left literal, or prose.
                if next < line.endIndex, line[next] == "$" {
                    output += line[index...next]
                    index = line.index(after: next)
                    continue
                }
                if let close = validClose(in: line, openedAt: index) {
                    spans.append(MathSpan(source: String(line[next..<close]), line: number))
                    output += sentinel(spans.count - 1)
                    index = line.index(after: close)
                } else {
                    output.append(character)
                    index = next
                }

            default:
                output.append(character)
                index = line.index(after: index)
            }
        }
        return output
    }

    /// The index of the `$` that validly closes a span opened at `open`, if any.
    ///
    /// A candidate span may not *cross* a code span. Without that rule the opener in
    /// ``a price of $10, plus `$x$` in code`` reaches forward into the code span for
    /// its closer and swallows the prose between — the outer scan's backtick skipping
    /// only protects a code span that is reached first.
    private static func validClose(in line: String, openedAt open: String.Index) -> String.Index? {
        var index = line.index(after: open)

        while index < line.endIndex {
            let character = line[index]
            if character == "\\" {
                index = line.index(index, offsetBy: 2, limitedBy: line.endIndex) ?? line.endIndex
                continue
            }
            if character == "`" {
                let run = runLength(of: "`", in: line, from: index)
                let afterOpen = line.index(index, offsetBy: run)
                if closingBacktickRun(of: run, in: line, from: afterOpen) != nil {
                    return nil
                }
                // Unmatched backticks are literal, so they do not bound anything.
                index = afterOpen
                continue
            }
            guard character == "$" else {
                index = line.index(after: index)
                continue
            }

            let content = line[line.index(after: open)..<index]
            guard let first = content.first, let last = content.last,
                  !first.isWhitespace, !last.isWhitespace else {
                return nil
            }
            let after = line.index(after: index)
            if after < line.endIndex, line[after].isASCII, line[after].isNumber {
                return nil
            }
            return index
        }
        return nil
    }

    // MARK: - Backtick runs

    private static func runLength(of character: Character,
                                  in line: String,
                                  from start: String.Index) -> Int {
        var count = 0
        var index = start
        while index < line.endIndex, line[index] == character {
            count += 1
            index = line.index(after: index)
        }
        return count
    }

    /// The start of the next run of exactly `length` backticks, which is what closes
    /// a code span of that length.
    private static func closingBacktickRun(of length: Int,
                                           in line: String,
                                           from start: String.Index) -> String.Index? {
        var index = start
        while index < line.endIndex {
            guard line[index] == "`" else {
                index = line.index(after: index)
                continue
            }
            let run = runLength(of: "`", in: line, from: index)
            if run == length { return index }
            index = line.index(index, offsetBy: run)
        }
        return nil
    }
}
