import Testing
@testable import MarkdownScribe

private let laTeXInline = HTMLRenderOptions(mathBlocks: true,
                                            inlineMath: true,
                                            mathDialect: LaTeXMathDialect())

private func render(_ source: String, options: HTMLRenderOptions = laTeXInline) -> String {
    HTMLRenderer(options: options).renderFragment(markdown: source)
}

private func spans(_ source: String) -> [String] {
    InlineMathExtractor.extract(source).spans.map(\.source)
}

/// The span-recognition rules, tested on the extractor directly so a failure names
/// the rule rather than a rendering difference.
@Suite("Inline math extraction")
struct InlineMathExtractionTests {

    @Test func aPlainSpanIsLifted() {
        #expect(spans("before $x$ after") == ["x"])
    }

    @Test func severalSpansOnOneLineAreNumberedInOrder() {
        #expect(spans("$a$ and $b$") == ["a", "b"])
    }

    @Test func spansAreFoundOnEveryLine() {
        let extraction = InlineMathExtractor.extract("$a$\n\n$b$")
        #expect(extraction.spans.map(\.line) == [1, 3])
    }

    // MARK: The prose-safety rules

    @Test func contentMayNotBeginOrEndWithWhitespace() {
        #expect(spans("$ x$").isEmpty)
        #expect(spans("$x $").isEmpty)
    }

    @Test func emptySpanIsNotMath() {
        #expect(spans("a $$ b").isEmpty)
    }

    /// The case that decides whether inline math is safe to enable at all.
    @Test func currencyInProseSurvives() {
        #expect(spans("It costs $5 and $10 today.").isEmpty)
        #expect(spans("Between $5 and $10.").isEmpty)
    }

    /// The clause the whitespace rules alone would miss: `5-` ends in a non-space,
    /// so only "the closer may not be followed by a digit" saves this.
    @Test func aPriceRangeIsNotAnExpression() {
        #expect(spans("costs $5-$8 depending").isEmpty)
    }

    @Test func unmatchedDelimiterStaysLiteral() {
        #expect(spans("a $b c").isEmpty)
    }

    @Test func aFailedOpenerDoesNotConsumeALaterValidSpan() {
        // The first `$` cannot close validly; scanning has to resume just after it.
        #expect(spans("$ no and $yes$") == ["yes"])
    }

    @Test func escapedDollarsNeverDelimit() {
        #expect(spans("\\$5 and \\$10").isEmpty)
        #expect(spans("cost \\$5 but $x$ here") == ["x"])
    }

    // MARK: Code

    @Test func codeSpansAreExempt() {
        #expect(spans("`$x$`").isEmpty)
    }

    @Test func multiBacktickCodeSpansAreExemptToo() {
        #expect(spans("``a `$x$` b``").isEmpty)
    }

    /// A span may not reach *through* a code span for its closer. Without this the
    /// opener before a code span swallows the prose between it and the code.
    @Test func aSpanMayNotCrossACodeSpan() {
        #expect(spans("a price of $10, plus `$x$` in code").isEmpty)
    }

    @Test func unmatchedBackticksDoNotBoundAnything() {
        #expect(spans("a ` b $x$ c") == ["x"])
    }

    @Test func fencedCodeBlocksAreExempt() {
        #expect(spans("```\n$x$\n```").isEmpty)
    }

    // MARK: Interaction with display math

    @Test func displayFencesAreNotTwoInlineDelimiters() {
        // `$$` never reaches this pass in a real render — `MathExtractor` runs first —
        // but a lone pair left literal (the editor's empty block) must stay literal.
        #expect(spans("$$\nx\n$$").isEmpty)
    }

    @Test func extractionPreservesTheLineCount() {
        let source = "a $x$ b\nc\n$y$"
        let extracted = InlineMathExtractor.extract(source)
        #expect(extracted.source.components(separatedBy: "\n").count
                    == source.components(separatedBy: "\n").count)
    }
}

/// End-to-end, through the renderer, with the things the emitter-level version
/// could not do.
@Suite("Inline math rendering")
struct InlineMathRenderingTests {

    @Test func spanBecomesAnInlineMathElement() {
        let html = render("before $x$ after")
        #expect(html.contains("display=\"inline\""))
        #expect(html.contains("<mi>x</mi>"))
    }

    @Test func offByDefault() {
        var options = laTeXInline
        options.inlineMath = false
        #expect(!render("a $x$ b", options: options).contains("<math"))
    }

    @Test func codeSpansStillRenderAsCode() {
        let html = render("`$x$`")
        #expect(html.contains("<code>$x$</code>"))
        #expect(!html.contains("<math"))
    }

    @Test func emphasisAroundMathStillRenders() {
        let html = render("*see $x$*")
        #expect(html.contains("<em>"))
        #expect(html.contains("<math"))
    }

    @Test func highlightMarksStillApplyOutsideMath() {
        var options = laTeXInline
        options.highlightMarks = true
        let html = render("==important== $x$ ==also==", options: options)
        #expect(html.contains("<mark>important</mark>"))
        #expect(html.contains("<mark>also</mark>"))
        #expect(html.contains("<math"))
    }

    /// A span the dialect rejects comes back as the text the author typed, rather
    /// than being marked the way a failed *display block* is: an error box mid
    /// sentence reads worse than the source.
    @Test func anUnparseableSpanIsRestoredLiterally() {
        let html = render("try $\\frac{a}$ here")
        #expect(!html.contains("<math"))
        #expect(html.contains("$\\frac{a}$"))
        #expect(!html.contains(MathHTML.errorClass))
    }

    @Test func noSentinelLeaksIntoTheOutput() {
        let html = render("a $x$ b `$y$` c $ d")
        #expect(!html.contains(String(SourceSentinel.delimiter)))
        #expect(!html.contains("MSIMATH"))
    }

    // MARK: Alongside the other source constructs

    @Test func spansInsideVerseAreRendered() {
        var options = laTeXInline
        options.verseBlocks = true
        let html = render(":::verse\nthe value $x^2$ rises\n:::", options: options)
        #expect(html.contains("<msup>"))
        #expect(html.contains("verse"))
    }

    @Test func spansInsideDefinitionsAreRendered() {
        var options = laTeXInline
        options.definitionLists = true
        let html = render("Term\n: defined as $x^2$\n", options: options)
        #expect(html.contains("<dd>"))
        #expect(html.contains("<msup>"))
    }

    @Test func inlineAndDisplayMathCoexist() {
        let html = render("text $a$ text\n\n$$\n\\frac{a}{b}\n$$\n\nmore $b$ text")
        #expect(html.contains("display=\"block\""))
        #expect(html.components(separatedBy: "display=\"inline\"").count == 3)
    }

    @Test func inlineSpanInsideABlockquoteStaysThere() {
        let html = render("> value $x$ here")
        #expect(html.contains("<blockquote>"))
        #expect(html.contains("<math"))
    }

    /// Display style is the delimiter's decision, not the source's: the same
    /// expression takes stacked limits in a block and side-set limits inline.
    @Test func theDelimiterDecidesLimitPlacement() {
        let block = render("$$\n\\sum_{i=1}^{n}\n$$")
        let inline = render("a $\\sum_{i=1}^{n}$ b")
        #expect(block.contains("<munderover>"))
        #expect(inline.contains("<msubsup>"))
    }
}

/// `SourceLineBreaks` is rendering-neutral by contract, and inline math is the one
/// construct it can still break: a span lives *inside* a line, so the line mask that
/// protects `$$` blocks does not reach it.
///
/// These record the actual behaviour rather than asserting a fix. Wrapping a
/// paragraph can move a `$…$` span across a line boundary, and the extractor scans
/// line by line, so the span stops being recognized. That is a source-formatting
/// concern, not a rendering one, and it is the same shape of limit the emitter-level
/// version had (a span could not cross a soft break either).
@Suite("Inline math and source line breaks")
struct InlineMathLineBreakTests {

    private let prose = "The identity $e^{i\\pi} + 1 = 0$ is often called the most "
        + "beautiful equation in all of mathematics."

    @Test func wrappingIsStillReversible() {
        let wrapped = SourceLineBreaks.wrap(prose, maxWidth: 40).text
        #expect(SourceLineBreaks.unwrap(wrapped).text == prose)
    }

    /// A span that survives on one line still renders after a wrap/unwrap round trip,
    /// which is the case that matters for an editor that reflows on save.
    @Test func aRoundTripLeavesTheSpanIntact() {
        let restored = SourceLineBreaks.unwrap(SourceLineBreaks.wrap(prose, maxWidth: 40).text).text
        #expect(spans(restored) == ["e^{i\\pi} + 1 = 0"])
    }

    /// The limit, stated: a span broken across two source lines is not recognized.
    @Test func aSpanSplitAcrossLinesIsNotRecognized() {
        #expect(spans("value $x +\ny$ here").isEmpty)
    }
}
