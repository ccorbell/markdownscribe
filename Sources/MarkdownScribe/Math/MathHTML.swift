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
            // The diagnostics-taking form: a dialect that normalizes may drop
            // detail it cannot carry, and that loss belongs in the same channel
            // as a failure rather than nowhere.
            let mathML = try dialect.mathML(for: block.source,
                                            display: .block,
                                            diagnostics: &diagnostics)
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

    /// One `$…$` span as its `<math display="inline">` element.
    ///
    /// No wrapper element, unlike the block case: `containerClass` exists because a
    /// display block needs centring, block margins and `break-inside: avoid`, none of
    /// which apply to a run of prose. The `<math>` element carries its own `display`
    /// attribute and that is the whole of what an inline span needs.
    ///
    /// **A dialect failure stays literal here rather than being marked.** The block
    /// form makes a bad expression visible and flags it, which is right for something
    /// that owns its own line. In running prose a flagged error mid-sentence is worse
    /// than the `$x^$` the author actually typed, and the span rules are liberal
    /// enough that an occasional false positive should read as the text it was.
    static func inlineHTML(for span: MathSpan,
                           dialect: any MathDialect,
                           diagnostics: inout [String]) -> String {
        do {
            return try dialect.mathML(for: span.source,
                                      display: .inline,
                                      diagnostics: &diagnostics)
        } catch {
            diagnostics.append(
                "Inline math on line \(span.line) could not be rendered: \(error)")
            return HTMLEscaping.text("$" + span.source + "$")
        }
    }

    static func splicingInline(_ fragment: String,
                               spans: [MathSpan],
                               dialect: any MathDialect,
                               diagnostics: inout [String]) -> String {
        var rendered: [String] = []
        rendered.reserveCapacity(spans.count)
        for span in spans {
            rendered.append(inlineHTML(for: span, dialect: dialect, diagnostics: &diagnostics))
        }
        return SourceSentinel.replacingInline(fragment,
                                              tag: InlineMathExtractor.tag,
                                              rendered: rendered)
    }
}
