//
//  MathTests.swift
//  MarkdownScribe
//

import Testing
@testable import MarkdownScribe

private let mathOptions = HTMLRenderOptions(mathBlocks: true, inlineMath: true)

private func render(_ source: String,
                    options: HTMLRenderOptions = mathOptions) -> String {
    HTMLRenderer(options: options).renderFragment(markdown: source)
}

/// A fraction, as MathML source and as the canonical serialization of it.
private let fractionSource = "<mfrac><mi>a</mi><mi>b</mi></mfrac>"
private let fractionBlock =
    "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\">"
    + fractionSource + "</math>"
private let fractionInline =
    "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"inline\">"
    + fractionSource + "</math>"

// MARK: - Display math

@Suite("Display math blocks")
struct DisplayMathTests {

    @Test func fencedBlockBecomesABlockLevelElement() {
        let html = render("$$\n\(fractionSource)\n$$")
        #expect(html == "<div class=\"\(MathHTML.containerClass)\">\(fractionBlock)</div>\n")
    }

    /// The reason the construct exists at all. `<math>` is not on CommonMark's
    /// HTML-block tag list, so raw MathML on its own line parses as *inline*
    /// HTML and lands inside a paragraph — where it cannot be centred, take
    /// block margins, or carry `break-inside: avoid`.
    @Test func rawMathMLWouldOtherwiseBeTrappedInAParagraph() {
        let raw = render(fractionBlock, options: HTMLRenderOptions())
        #expect(raw.contains("<p><math"), "this is the behavior the construct replaces")

        let fenced = render("$$\n\(fractionSource)\n$$")
        #expect(!fenced.contains("<p>"))
    }

    @Test func offByDefault() {
        let html = render("$$\n\(fractionSource)\n$$", options: HTMLRenderOptions())
        #expect(!html.contains(MathHTML.containerClass))
        #expect(html.contains("$$"), "the delimiters stay as literal text")
    }

    /// The sentinel parses into whatever container the fence was written in, so
    /// math inside a blockquote stays inside it.
    @Test func blockInsideABlockquoteStaysThere() {
        let html = render("> before\n>\n> $$\n> \(fractionSource)\n> $$")
        #expect(html.contains("<blockquote>"))
        let container = try? #require(html.range(of: MathHTML.containerClass))
        let close = html.range(of: "</blockquote>")
        #expect(container != nil)
        if let container, let close {
            #expect(container.upperBound < close.lowerBound,
                    "the math must be inside the quote, not after it")
        }
    }

    @Test func multipleBlocksKeepTheirOrder() {
        let html = render("""
        $$
        <mn>1</mn>
        $$

        middle

        $$
        <mn>2</mn>
        $$
        """)
        let first = html.range(of: "<mn>1</mn>")
        let mid = html.range(of: "middle")
        let second = html.range(of: "<mn>2</mn>")
        #expect(first != nil && mid != nil && second != nil)
        if let first, let mid, let second {
            #expect(first.upperBound < mid.lowerBound)
            #expect(mid.upperBound < second.lowerBound)
        }
    }

    /// A `$$` inside a code fence is a code sample, not a construct.
    @Test func fenceInsideACodeBlockIsNotExtracted() {
        let html = render("```\n$$\n\(fractionSource)\n$$\n```")
        #expect(html.contains("<pre>"))
        #expect(!html.contains(MathHTML.containerClass))
    }

    /// What the editor command leaves behind before anything is typed. It must
    /// not flicker through an error state while the author is still working.
    @Test func emptyFencePairIsLeftAlone() {
        let html = render("$$\n\n$$")
        #expect(!html.contains(MathHTML.containerClass))
        #expect(!html.contains(MathHTML.errorClass))
    }

    @Test func unclosedFenceIsClosedImplicitlyWithADiagnostic() {
        let extraction = MathExtractor.extract("$$\n\(fractionSource)")
        #expect(extraction.blocks.count == 1)
        #expect(extraction.diagnostics.count == 1)
    }

    /// Content must never be lost to a parse failure — least of all in a live
    /// preview, where every expression is briefly malformed while being typed.
    @Test func unparseableExpressionStaysVisibleAndIsMarked() {
        let html = render("$$\n<menclose><mi>x</mi></menclose>\n$$")
        #expect(html.contains(MathHTML.errorClass))
        #expect(html.contains("&lt;menclose&gt;"), "the source survives, escaped")
    }

    @Test func interiorNewlinesSurviveExtraction() {
        let extraction = MathExtractor.extract("$$\n<mn>1</mn>\n<mn>2</mn>\n$$")
        #expect(extraction.blocks.first?.source == "<mn>1</mn>\n<mn>2</mn>")
    }
}

// MARK: - Inline math

/// A stand-in for a dialect whose source is plain text rather than markup —
/// LaTeX being the obvious real one. Inline math is only meaningful for such a
/// dialect; see `InlineMathMarkupLimitTests` for why.
private struct PlainTextDialect: MathDialect {
    func mathML(for source: String, display: MathDisplay) throws -> String {
        "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" "
        + "display=\"\(display.attributeValue)\"><mi>\(HTMLEscaping.text(source))</mi></math>"
    }
}

private var plainTextInlineOptions: HTMLRenderOptions {
    var options = HTMLRenderOptions(inlineMath: true)
    options.mathDialect = PlainTextDialect()
    return options
}

/// Inline math through a **consumer-supplied** dialect.
///
/// The span rules and the prose-safety cases live in `InlineMathExtractorTests`,
/// which tests the pre-pass directly; what is worth pinning here is that the seam
/// reaches inline spans at all, and that the surrounding text handling composes
/// with it rather than being shadowed by it.
@Suite("Inline math: the dialect seam")
struct InlineMathTests {

    private func inline(_ source: String) -> String {
        render(source, options: plainTextInlineOptions)
    }

    @Test func aCustomDialectRendersTheSpan() {
        let html = inline("before $x$ after")
        #expect(html.contains("display=\"inline\""))
        #expect(html.contains("<mi>x</mi>"), "the test dialect's own output")
    }

    @Test func theDialectSeesTheSourceBetweenTheDelimiters() {
        #expect(inline("a $y + z$ b").contains("<mi>y + z</mi>"))
    }

    /// Code spans are exempt, but no longer for free: the pre-pass runs before the
    /// parser, so it tracks backtick runs itself rather than inheriting a code span
    /// already made into its own node.
    @Test func codeSpansAreNeverTouched() {
        let html = inline("`$x$`")
        #expect(html.contains("<code>$x$</code>"))
        #expect(!html.contains("<math"))
    }

    /// The two text options compose: math wins inside a span, marks still apply
    /// to the prose around it.
    @Test func highlightMarksStillApplyOutsideMath() {
        var options = plainTextInlineOptions
        options.highlightMarks = true
        let html = render("==important== $x$ ==also==", options: options)
        #expect(html.contains("<mark>important</mark>"))
        #expect(html.contains("<mark>also</mark>"))
        #expect(html.contains("<math"))
    }
}

/// Inline math whose content is *markup*, which the emitter-level implementation
/// could never handle.
///
/// It recognized a span on a single `Text` run, so it only ever saw spans the parser
/// happened to leave intact. `$<mfrac>…</mfrac>$` is split into a `Text "$"`, a series
/// of `InlineHTML` nodes and another `Text "$"` — no run holds the whole span — so
/// with the MathML dialect, which is *all* markup, inline math never fired at all.
///
/// `InlineMathExtractor` runs before the parser, so the span is lifted out whole and
/// the shredding never happens. These pin that, and the fragmentation that made it
/// necessary.
@Suite("Inline math: markup content")
struct InlineMathMarkupTests {

    @Test func mathMLSpanIsRecognized() {
        let html = render("before $\(fractionSource)$ after", options: mathOptions)
        #expect(html.contains("display=\"inline\""))
        #expect(html.contains("<mfrac><mi>a</mi><mi>b</mi></mfrac>"))
        #expect(!html.contains("$"), "the delimiters are consumed, not left as text")
    }

    /// The fragmentation is still real — it is simply no longer reachable, because
    /// nothing math-related looks at the AST any more. This is the fact that made a
    /// pre-pass the only workable shape.
    @Test func theParserStillSplitsSuchASpan() {
        let document = parse("a $\(fractionSource)$ b")
        let texts = document.children.flatMap { $0.children }.compactMap { $0 as? Text }
        #expect(texts.count > 2,
                "the span is spread across several runs, none holding both delimiters")
    }

    /// Markdown's own inline syntax fragments LaTeX too, which is why a LaTeX dialect
    /// alone would not have fixed inline math.
    @Test func markdownEmphasisCharactersInsideASpanAreSafeNow() {
        var options = mathOptions
        options.mathDialect = LaTeXMathDialect()
        let html = render("$a*b*c$", options: options)
        #expect(html.contains("<math"))
        #expect(!html.contains("<em>"), "the emphasis is inside the expression, not prose")
    }

    @Test func intrawordUnderscoresSurvive() {
        var options = mathOptions
        options.mathDialect = LaTeXMathDialect()
        let html = render("$x_{i}$", options: options)
        #expect(html.contains("<msub>"))
    }

    /// Display math has never had the limit — it was already a pre-pass. The two now
    /// work the same way, which is what makes them dialect-agnostic together.
    @Test func displayMathHandlesMarkupContentFine() {
        let html = render("$$\n\(fractionSource)\n$$", options: mathOptions)
        #expect(html.contains("display=\"block\""))
    }
}

// MARK: - Dialects

@Suite("Math dialects")
struct MathDialectTests {

    @Test func mathMLDialectNormalizesAFragment() throws {
        let out = try MathMLDialect().mathML(for: fractionSource, display: .block)
        #expect(out == fractionBlock)
    }

    /// The parser unwraps a `<math>` root, so both authoring forms are accepted
    /// and both come out canonical.
    @Test func mathMLDialectAcceptsAWrappedElementToo() throws {
        let out = try MathMLDialect().mathML(for: fractionBlock, display: .block)
        #expect(out == fractionBlock)
    }

    /// The delimiter decides display style, not the source — otherwise an
    /// author could get block layout out of `$…$` by hand-writing the
    /// attribute, and the two forms would stop being interchangeable.
    @Test func delimiterDecidesDisplayStyleNotTheSource() throws {
        let out = try MathMLDialect().mathML(for: fractionBlock, display: .inline)
        #expect(out == fractionInline)
    }

    @Test func mathMLDialectRejectsUnsupportedElements() {
        #expect(throws: (any Error).self) {
            try MathMLDialect().mathML(for: "<menclose><mi>x</mi></menclose>", display: .block)
        }
    }

    /// The escape hatch for markup `MathScribe`'s parser does not cover yet.
    @Test func passthroughAcceptsWhatTheParserRejects() throws {
        let out = try PassthroughMathDialect().mathML(for: "<menclose><mi>x</mi></menclose>",
                                                      display: .block)
        #expect(out.contains("<menclose><mi>x</mi></menclose>"))
        #expect(out.hasPrefix("<math"))
    }

    @Test func passthroughLeavesAWrappedElementAlone() throws {
        let out = try PassthroughMathDialect().mathML(for: fractionBlock, display: .block)
        #expect(out == fractionBlock)
    }

    @Test func rendererUsesTheConfiguredDialect() {
        var options = mathOptions
        options.mathDialect = PassthroughMathDialect()
        let html = render("$$\n<mtext>hi</mtext>\n$$", options: options)
        #expect(html.contains("<mtext>hi</mtext>"))
        #expect(!html.contains(MathHTML.errorClass))
    }
}

// MARK: - Interaction with the other pre-passes

@Suite("Math and the other source constructs")
struct MathPrePassOrderingTests {

    private var allOn: HTMLRenderOptions {
        HTMLRenderOptions(verseBlocks: true, definitionLists: true,
                          mathBlocks: true, inlineMath: true)
    }

    /// Math extracts first, so a `:` line inside an expression can never be
    /// read as a definition.
    @Test func colonInsideAnExpressionIsNotADefinitionList() {
        let html = render("$$\n<mi>a</mi>\n: not a definition\n$$", options: allOn)
        #expect(!html.contains("<dl>"))
    }

    /// …and a `:::` run inside one cannot open a verse block.
    @Test func verseFenceInsideAnExpressionDoesNotOpenVerse() {
        let html = render("$$\n<mi>a</mi>\n:::verse\n$$\n\nafter", options: allOn)
        #expect(!html.contains("class=\"verse\""))
        #expect(html.contains("after"))
    }

    /// Math splices last, so an expression written inside another construct is
    /// still substituted once that construct's HTML exists in the fragment.
    @Test func mathInsideVerseIsStillRendered() {
        let html = render(":::verse\n$$\n\(fractionSource)\n$$\n:::", options: allOn)
        #expect(html.contains("class=\"verse\""))
        #expect(html.contains("<math"), "the math sentinel must not survive to the output")
        #expect(!html.contains("MSMATH"))
    }

    /// A definition list next to math still works — neither pass eats the
    /// other's source.
    @Test func definitionListsStillWorkAlongsideMath() {
        let html = render("""
        $$
        \(fractionSource)
        $$

        Term
        : A definition
        """, options: allOn)
        #expect(html.contains("<dl>"))
        #expect(html.contains(MathHTML.containerClass))
    }

    /// No sentinel may reach the output under any combination of options.
    @Test func noSentinelLeaksIntoTheOutput() {
        let html = render("""
        $$
        \(fractionSource)
        $$

        :::verse
        a line
        :::

        Term
        : A definition
        """, options: allOn)
        #expect(!html.contains("\u{E000}"))
        #expect(!html.contains("MSMATH"))
        #expect(!html.contains("MSVERSE"))
        #expect(!html.contains("MSDEFS"))
    }
}

// MARK: - Source formatting

@Suite("Math and source line breaks")
struct MathSourceLineBreaksTests {

    /// An expression's interior newlines belong to whatever renders it, so the
    /// rewrapper leaves the whole block alone — whether or not `mathBlocks` is
    /// enabled, since the source means the same thing either way.
    @Test func displayMathIsExcludedFromUnwrap() {
        let source = "$$\n<mi>a</mi>\n<mi>b</mi>\n$$\n"
        #expect(SourceLineBreaks.unwrap(source).text == source)
    }

    @Test func maskCoversTheWholeBlockNotJustTheFence() {
        let lines = ["$$", "<mi>a</mi>", "<mi>b</mi>", "$$", "prose"].map { Substring($0) }
        let mask = MathExtractor.lineMask(lines)
        #expect(mask.contains(0) && mask.contains(1) && mask.contains(2) && mask.contains(3))
        #expect(!mask.contains(4))
    }

    @Test func maskIgnoresFencesInsideCodeBlocks() {
        let lines = ["```", "$$", "x", "$$", "```"].map { Substring($0) }
        #expect(MathExtractor.lineMask(lines).isEmpty)
    }

    /// Deliberately broader than `isFence`: wrapping asks whether a word could
    /// *become* block syntax at line start, where extraction asks what a line
    /// already is.
    @Test func wrappingKeepsDollarLedWordsOffLineStarts() {
        #expect(SourceLineBreaks.isHazardousLineStart("$$"))
        #expect(SourceLineBreaks.isHazardousLineStart("$$x"))
        #expect(!MathExtractor.isFence("$$x"))
    }
}
