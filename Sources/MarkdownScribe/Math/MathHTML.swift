//
//  MathHTML.swift
//  MarkdownScribe
//
//  Math block → HTML, and the splice that puts it back into the fragment.
//

import MathScribe

/// Renders extracted display-math blocks and substitutes them for their
/// sentinels.
enum MathHTML {

    /// Class on the block container. A container rather than a bare `<math>`
    /// because the element itself carries the notation's own `display`
    /// attribute; the page-level concerns — centring, block margins, and the
    /// `break-inside: avoid` the paginator reads — belong to a box around it.
    static let containerClass = "math-display"

    /// Added alongside `containerClass` when the dialect rejected the source,
    /// so a stylesheet can mark it and the author can see which expression is
    /// wrong.
    static let errorClass = "math-error"

    // MARK: - Emission

    /// One block as its container element.
    ///
    /// A dialect failure is **not** fatal and does not drop the content: the
    /// source is emitted as escaped literal text inside the container, carrying
    /// `errorClass`. Losing an expression because it did not parse would be a
    /// worse outcome than showing it unset — particularly in a live preview,
    /// where every expression is briefly malformed while it is being typed.
    static func html(for block: MathBlock,
                     dialect: any MathDialect,
                     diagnostics: inout [String]) -> String {
        do {
            let mathML = try dialect.mathML(for: block.source, display: .block)
            return "<div class=\"\(containerClass)\">\(mathML)</div>\n"
        } catch {
            diagnostics.append(
                "Display-math block on line \(block.line) could not be rendered: \(error)")
            return "<div class=\"\(containerClass) \(errorClass)\">"
                 + HTMLEscaping.text(block.source)
                 + "</div>\n"
        }
    }

    // MARK: - Splice

    static func splicing(_ fragment: String,
                         blocks: [MathBlock],
                         dialect: any MathDialect,
                         diagnostics: inout [String]) -> String {
        var rendered: [String] = []
        rendered.reserveCapacity(blocks.count)
        for block in blocks {
            rendered.append(html(for: block, dialect: dialect, diagnostics: &diagnostics))
        }
        return SourceSentinel.splicing(fragment, tag: MathExtractor.tag, rendered: rendered)
    }

    // MARK: - Inline

    /// `$…$` → a `<math display="inline">` element, within one text run.
    ///
    /// Modeled on `Emitter.highlightedHTML` and sharing its liberal-but-quiet
    /// posture: a span is valid when its content is non-empty and starts and
    /// ends with non-whitespace, and an opener that never validly closes stays
    /// literal. That last rule is what keeps prose safe — `$5 and $10` has no
    /// valid span, because `5 and ` ends in a space, so both dollar signs
    /// survive as themselves.
    ///
    /// A dialect failure is likewise literal rather than fatal, so a
    /// half-written expression reads as the text it currently is.
    ///
    /// - Parameter escaped: how to render the non-math runs between spans.
    ///   Passed in rather than assumed so the caller can keep whatever text
    ///   handling it already applies (`==marks==`) outside the math.
    static func inlineHTML(for string: String,
                           dialect: any MathDialect,
                           escaped: (String) -> String) -> String {
        var output = ""
        var index = string.startIndex

        while let open = string.range(of: "$", range: index..<string.endIndex) {
            guard let close = string.range(of: "$", range: open.upperBound..<string.endIndex) else {
                break
            }
            let content = string[open.upperBound..<close.lowerBound]
            guard let first = content.first, let last = content.last,
                  !first.isWhitespace, !last.isWhitespace,
                  let mathML = try? dialect.mathML(for: String(content), display: .inline) else {
                // Not a valid span (or the dialect refused it): the opener is
                // literal, and scanning resumes just after it — the `$` just
                // found may itself open a later valid span.
                output += escaped(String(string[index..<open.upperBound]))
                index = open.upperBound
                continue
            }
            output += escaped(String(string[index..<open.lowerBound]))
            output += mathML
            index = close.upperBound
        }

        output += escaped(String(string[index...]))
        return output
    }
}
