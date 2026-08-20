//
//  VerseTests.swift
//  MarkdownScribeTests
//
//  Conformance suite for the verse block directive spec (v0.1). The cases in
//  `VerseSpecExampleTests` are the spec's §8 examples transcribed verbatim —
//  source and expected HTML — and are the contract. The other suites cover the
//  machinery underneath.
//

import Testing
@testable import MarkdownScribe

private func renderVerse(_ markdown: String) -> String {
    HTMLRenderer(options: HTMLRenderOptions(verseBlocks: true))
        .renderFragment(markdown: markdown)
}

@Suite struct VerseSpecExampleTests {

    @Test func example1_minimalBlock() {
        #expect(renderVerse("""
        :::verse
        The sea is calm tonight.
        The tide is full, the moon lies fair
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">The sea is calm tonight.</span>
        <span class="verse-line">The tide is full, the moon lies fair</span>
        </div>

        """)
    }

    @Test func example2_leadingWhitespacePreserved() {
        #expect(renderVerse("""
        :::verse
        No jesses to bate
            against the arctic
                air, light
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">No jesses to bate</span>
        <span class="verse-line">    against the arctic</span>
        <span class="verse-line">        air, light</span>
        </div>

        """)
    }

    @Test func example3_blankLinesAreContent() {
        #expect(renderVerse("""
        :::verse
        first


        second
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">first</span>
        <span class="verse-line"></span>
        <span class="verse-line"></span>
        <span class="verse-line">second</span>
        </div>

        """)
    }

    @Test func example4_trailingBlankLinesPreserved() {
        #expect(renderVerse("""
        :::verse
        alone


        :::
        """) == """
        <div class="verse">
        <span class="verse-line">alone</span>
        <span class="verse-line"></span>
        <span class="verse-line"></span>
        </div>

        """)
    }

    @Test func example5_inlineEmphasisInsideIndentedLine() {
        #expect(renderVerse("""
        :::verse
        I was ready, I was singing
                *all is calm,*
                    *all is bright*
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">I was ready, I was singing</span>
        <span class="verse-line">        <em>all is calm,</em></span>
        <span class="verse-line">            <em>all is bright</em></span>
        </div>

        """)
    }

    @Test func example6_interiorTabForSplitLineAlignment() {
        #expect(renderVerse("""
        :::verse
        It was a stately church\ta public memorial
                for the visible\tlosses
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">It was a stately church\ta public memorial</span>
        <span class="verse-line">        for the visible\tlosses</span>
        </div>

        """)
    }

    @Test func example7_tabstopsAttribute() {
        #expect(renderVerse("""
        :::verse {tabstops="0,28"}
        a teaspoon\ta stalk of celery
        limp spinning
        :::
        """) == """
        <div class="verse" data-tabstops="0,28">
        <span class="verse-line">a teaspoon\ta stalk of celery</span>
        <span class="verse-line">limp spinning</span>
        </div>

        """)
    }

    @Test func example8_blockSyntaxIsInactive() {
        #expect(renderVerse("""
        :::verse
        # not a heading
        - not a list item
        > not a blockquote
        :::
        """) == """
        <div class="verse">
        <span class="verse-line"># not a heading</span>
        <span class="verse-line">- not a list item</span>
        <span class="verse-line">&gt; not a blockquote</span>
        </div>

        """)
    }

    @Test func example9_hardBreakInactiveTrailingSpacesPreserved() {
        // The two trailing spaces are the whole point of this example, so they
        // are spelled out rather than left invisible in a multiline literal
        // (where an editor's trim-on-save would silently gut the test).
        let source = ":::verse\nline one\u{20}\u{20}\nline two\n:::"
        #expect(renderVerse(source) == """
        <div class="verse">
        <span class="verse-line">line one\u{20}\u{20}</span>
        <span class="verse-line">line two</span>
        </div>

        """)
    }

    @Test func example10_escapedClosingFence() {
        #expect(renderVerse("""
        :::verse
        \\::: is not a fence
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">::: is not a fence</span>
        </div>

        """)
    }

    @Test func example11_nestingWithLongerFence() {
        #expect(renderVerse("""
        ::::verse
        outer
        :::verse
        inner
        :::
        outer again
        ::::
        """) == """
        <div class="verse">
        <span class="verse-line">outer</span>
        <div class="verse">
        <span class="verse-line">inner</span>
        </div>
        <span class="verse-line">outer again</span>
        </div>

        """)
    }

    @Test func example12_emptyBlock() {
        #expect(renderVerse("""
        :::verse
        :::
        """) == """
        <div class="verse">
        </div>

        """)
    }

    @Test func example13_unterminatedBlockRunsToEndOfDocument() {
        #expect(renderVerse("""
        :::verse
        no closing fence
        """) == """
        <div class="verse">
        <span class="verse-line">no closing fence</span>
        </div>

        """)
    }

    @Test func example14_indentedFenceIsNotAFence() {
        // The spec's expected HTML keeps the source line breaks, which assumes
        // a newline-preserving soft break. MarkdownScribe defaults to
        // `softBreak: .space` (CommonMark's own behavior), so this one example
        // is rendered with `.newline` to compare against the spec as written.
        // The point under test — that an indented fence is inert — is the same
        // either way.
        let renderer = HTMLRenderer(options: HTMLRenderOptions(softBreak: .newline,
                                                               verseBlocks: true))
        #expect(renderer.renderFragment(markdown: """
         :::verse
        text
        :::
        """) == """
        <p>:::verse
        text
        :::</p>

        """)
    }

    @Test func example15_insideABlockquote() {
        #expect(renderVerse("""
        > :::verse
        > epigraph
        >     indented
        > :::
        """) == """
        <blockquote>
        <div class="verse">
        <span class="verse-line">epigraph</span>
        <span class="verse-line">    indented</span>
        </div>
        </blockquote>

        """)
    }

    @Test func example16_unrecognizedAttributeIgnoredNotAnError() {
        #expect(renderVerse("""
        :::verse {vendor-thing=7 wrap=hang}
        line
        :::
        """) == """
        <div class="verse" data-wrap="hang" data-vendor-thing="7">
        <span class="verse-line">line</span>
        </div>

        """)
    }

    @Test func example17_emphasisDoesNotSpanLines() {
        #expect(renderVerse("""
        :::verse
        *unclosed
        still unclosed*
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">*unclosed</span>
        <span class="verse-line">still unclosed*</span>
        </div>

        """)
    }

    @Test func example18_caseInsensitiveInfoWord() {
        #expect(renderVerse("""
        :::VERSE
        line
        :::
        """) == """
        <div class="verse">
        <span class="verse-line">line</span>
        </div>

        """)
    }
}

@Suite struct VerseOptionTests {

    @Test func verseIsOffByDefault() {
        let rendered = HTMLRenderer().renderFragment(markdown: """
        :::verse
        a line
        :::
        """)
        #expect(!rendered.contains("verse-line"),
                "Verse is a non-CommonMark extension and must be opted into")
    }

    @Test func renderingAParsedDocumentNeverProducesVerse() {
        // The AST-taking overload can't support verse — the whitespace is gone
        // by then. It must degrade, not half-render.
        let options = HTMLRenderOptions(verseBlocks: true)
        let document = parse(":::verse\n    indented\n:::")
        #expect(!HTMLRenderer(options: options).renderFragment(document).contains("verse-line"))
    }

    @Test func documentAroundVerseStillRenders() {
        #expect(renderVerse("""
        # Title

        Before.

        :::verse
        the poem
        :::

        After.
        """) == """
        <h1>Title</h1>
        <p>Before.</p>
        <div class="verse">
        <span class="verse-line">the poem</span>
        </div>
        <p>After.</p>

        """)
    }

    @Test func verseImmediatelyAfterAParagraphIsNotLazyContinuation() {
        // No blank line before the fence: CommonMark would make `:::verse` a
        // continuation line of the paragraph. The extractor's blank-line guard
        // is what breaks it out.
        #expect(renderVerse("""
        A paragraph.
        :::verse
        the poem
        :::
        """) == """
        <p>A paragraph.</p>
        <div class="verse">
        <span class="verse-line">the poem</span>
        </div>

        """)
    }

    @Test func fencesInsideCodeBlocksAreNotExtracted() {
        // The spec document itself shows `:::verse` inside code samples.
        #expect(renderVerse("""
        ```
        :::verse
        not really verse
        :::
        ```
        """) == """
        <pre><code>:::verse
        not really verse
        :::
        </code></pre>

        """)
    }

    @Test func contentCannotForgeASentinel() {
        let rendered = renderVerse("literal \u{E000}MSVERSE:0\u{E000} text")
        #expect(rendered == "<p>literal MSVERSE:0 text</p>\n")
    }

    @Test func nearMissesAreNotFences() {
        for line in ["::: verse", ":::verses", "::verse"] {
            let rendered = renderVerse("\(line)\ntext\n:::")
            #expect(!rendered.contains("verse-line"), "\(line) must not open a verse block")
        }
    }
}

@Suite struct VerseAttributeTests {

    private func parseAttributes(_ text: String) -> (VerseAttributes, [String]) {
        var diagnostics: [String] = []
        let attributes = VerseAttributes.parse(Substring(text), diagnostics: &diagnostics)
        return (attributes, diagnostics)
    }

    @Test func bareAndQuotedValues() {
        let (attributes, diagnostics) = parseAttributes(#"{wrap=flush tabstops="4, 24"}"#)
        #expect(attributes["wrap"] == "flush")
        #expect(attributes["tabstops"] == "4, 24")
        #expect(diagnostics.isEmpty)
    }

    @Test func keysAreCaseInsensitiveAndNormalized() {
        let (attributes, _) = parseAttributes("{WRAP=none}")
        #expect(attributes["wrap"] == "none")
        #expect(attributes.ordered.map(\.key) == ["wrap"])
    }

    @Test func escapesInsideQuotedValues() {
        let (attributes, _) = parseAttributes(#"{note="say \"hi\" and \\ too"}"#)
        #expect(attributes["note"] == #"say "hi" and \ too"#)
    }

    @Test func lastDuplicateWins() {
        let (attributes, _) = parseAttributes("{wrap=hang wrap=none}")
        #expect(attributes["wrap"] == "none")
        #expect(attributes.ordered.count == 1)
    }

    @Test func registeredKeysEmitFirst() {
        let (attributes, _) = parseAttributes("{zeta=1 wrap=hang alpha=2 tabstops=0}")
        #expect(attributes.ordered.map(\.key) == ["tabstops", "wrap", "zeta", "alpha"])
    }

    @Test func malformedListRecoversWithDiagnostic() {
        let (attributes, diagnostics) = parseAttributes("{garbage wrap=hang}")
        #expect(attributes["wrap"] == "hang", "A bad pair must not lose the good ones")
        #expect(!diagnostics.isEmpty)
    }

    @Test func malformedAttributesDoNotInvalidateTheFence() {
        #expect(renderVerse(":::verse {!!!}\nline\n:::").contains("verse-line"))
    }

    @Test func attributeValuesAreEscapedIntoTheAttribute() {
        #expect(renderVerse(#":::verse {note="a<b&c"}"# + "\nline\n:::")
                .contains(#"data-note="a&lt;b&amp;c""#))
    }
}

@Suite struct VerseLineRenderingTests {

    @Test func blockStartNeutralizerLeavesEmphasisAlone() {
        #expect(VerseHTML.neutralizingBlockStart("*all is calm,*") == "*all is calm,*")
        #expect(VerseHTML.neutralizingBlockStart("**bold**") == "**bold**")
    }

    @Test func blockStartNeutralizerEscapesRealOpeners() {
        #expect(VerseHTML.neutralizingBlockStart("- item") == "\\- item")
        #expect(VerseHTML.neutralizingBlockStart("# heading") == "\\# heading")
        #expect(VerseHTML.neutralizingBlockStart("> quote") == "\\> quote")
        #expect(VerseHTML.neutralizingBlockStart("1. one") == "\\1. one")
        #expect(VerseHTML.neutralizingBlockStart("---") == "\\---")
        #expect(VerseHTML.neutralizingBlockStart("```swift") == "\\```swift")
    }

    @Test func inlineConstructsRenderInsideVerse() {
        let rendered = renderVerse("""
        :::verse
        **bold** and `code` and [link](https://example.com)
        :::
        """)
        #expect(rendered.contains("<strong>bold</strong>"))
        #expect(rendered.contains("<code>code</code>"))
        #expect(rendered.contains(#"<a href="https://example.com">link</a>"#))
    }

    @Test func textIsEscaped() {
        #expect(renderVerse(":::verse\na < b & c\n:::")
                .contains("<span class=\"verse-line\">a &lt; b &amp; c</span>"))
    }

    @Test func whitespaceOnlyLineKeepsItsWhitespace() {
        #expect(renderVerse(":::verse\na\n   \nb\n:::")
                .contains("<span class=\"verse-line\">   </span>"))
    }
}

@Suite struct VerseDirectiveTests {

    private struct SceneBreaks: HTMLRenderCustomizing {
        func html(for directive: BlockDirective) -> String? {
            directive.name.lowercased() == "scenebreak"
                ? "<hr class=\"scene-break\">\n" : nil
        }
    }

    @Test func directiveLineInsideVerseIsADirectiveNotAVerseLine() {
        // §5.5: a verse block does not shadow host-dialect directives.
        let renderer = HTMLRenderer(options: HTMLRenderOptions(verseBlocks: true),
                                    customizing: SceneBreaks())
        let rendered = renderer.renderFragment(markdown: """
        :::verse
        before
        @scenebreak
        after
        :::
        """)
        #expect(rendered == """
        <div class="verse">
        <span class="verse-line">before</span>
        <hr class="scene-break">
        <span class="verse-line">after</span>
        </div>

        """)
    }
}

@Suite struct VerseExtractorTests {

    @Test func lineCountIsPreserved() {
        // Source ranges elsewhere in the document must stay valid.
        let source = """
        # Title

        :::verse
        one
        two
        :::

        After.
        """
        let extraction = VerseExtractor.extract(source)
        #expect(VerseExtractor.splitLines(extraction.source).count
                == VerseExtractor.splitLines(source).count)
        #expect(extraction.blocks.count == 1)
    }

    @Test func crlfLineEndingsRoundTrip() {
        let source = "before\r\n:::verse\r\nline\r\n:::\r\nafter\r\n"
        let extraction = VerseExtractor.extract(source)
        #expect(extraction.source.contains("\r\n"))
        #expect(!extraction.source.contains("\n\n"), "LF must not be substituted for CRLF")
        #expect(extraction.blocks.count == 1)
    }

    @Test func unterminatedBlockReportsADiagnostic() {
        let extraction = VerseExtractor.extract(":::verse\nline")
        #expect(extraction.diagnostics.contains { $0.contains("end of the document") })
    }

    @Test func terminatedBlockReportsNoDiagnostics() {
        #expect(VerseExtractor.extract(":::verse\nline\n:::").diagnostics.isEmpty)
    }
}
