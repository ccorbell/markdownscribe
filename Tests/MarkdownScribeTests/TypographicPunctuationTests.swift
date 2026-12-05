//
//  TypographicPunctuationTests.swift
//  MarkdownScribeTests
//
//  What converts, what never does, and how quotes follow a language.
//

import Testing
@testable import MarkdownScribe

private func render(_ markdown: String,
                    _ punctuation: PunctuationStyle = .typographic(.english),
                    configure: (inout HTMLRenderOptions) -> Void = { _ in }) -> String {
    var options = HTMLRenderOptions(punctuation: punctuation)
    configure(&options)
    return HTMLRenderer(options: options).renderFragment(markdown: markdown)
}

private func render(_ markdown: String, language: String?) -> String {
    render(markdown, .typographic(.forLanguage(language)))
}

@Suite struct TypographicPunctuationConversionTests {

    @Test func defaultIsEnglishTypographic() {
        #expect(HTMLRenderOptions().punctuation == .typographic(.english))
    }

    @Test func baselineSample() {
        let source = #"I'm wondering if 'single quotes' or "double quotes" are pretty."#
        #expect(render(source)
                == "<p>I\u{2019}m wondering if \u{2018}single quotes\u{2019} or "
                + "\u{201C}double quotes\u{201D} are pretty.</p>\n")
        #expect(render(source, .asTyped) == "<p>\(source)</p>\n")
    }

    @Test func dashesAndEllipsis() {
        #expect(render("a -- b --- c ... d") == "<p>a \u{2013} b \u{2014} c \u{2026} d</p>\n")
        #expect(render("a -- b --- c ... d", .asTyped) == "<p>a -- b --- c ... d</p>\n")
    }

    @Test func spacingAroundDashesIsLeftAsTyped() {
        #expect(render("one--two -- three---four") == "<p>one\u{2013}two \u{2013} three\u{2014}four</p>\n")
    }

    @Test func apostrophes() {
        #expect(render("I'm rock 'n' roll in the '90s; the dogs' bones, don't.")
                == "<p>I\u{2019}m rock \u{2019}n\u{2019} roll in the \u{2019}90s; "
                + "the dogs\u{2019} bones, don\u{2019}t.</p>\n")
    }

    @Test func knownLimitsAreStable() {
        // Prime marks are set as quotes; a leading elision opens a quote.
        #expect(render(#"He is 5'10" tall."#) == "<p>He is 5\u{2019}10\u{201D} tall.</p>\n")
        #expect(render("'Tis so.") == "<p>\u{2018}Tis so.</p>\n")
    }

    @Test func quotesPairAcrossInlineMarkup() {
        #expect(render(#""*Emphasis*," she said, '[linked](u)'."#)
                == "<p>\u{201C}<em>Emphasis</em>,\u{201D} she said, "
                + "\u{2018}<a href=\"u\">linked</a>\u{2019}.</p>\n")
    }

    @Test func nestedQuotes() {
        #expect(render(#""She said 'no' to me.""#)
                == "<p>\u{201C}She said \u{2018}no\u{2019} to me.\u{201D}</p>\n")
    }

    @Test func everyProseBlockConverts() {
        let source = """
        # "Title" -- one

        > 'Quoted' ...

        - "item"
        - [ ] 'task'

        1. "first"

        | "head" |
        |---|
        | 'cell' |
        """
        let html = render(source)
        #expect(html.contains("<h1>\u{201C}Title\u{201D} \u{2013} one</h1>"))
        #expect(html.contains("<p>\u{2018}Quoted\u{2019} \u{2026}</p>"))
        #expect(html.contains("<li>\u{201C}item\u{201D}</li>"))
        #expect(html.contains("\u{2018}task\u{2019}</li>"))
        #expect(html.contains("<li>\u{201C}first\u{201D}</li>"))
        #expect(html.contains("<th>\u{201C}head\u{201D}</th>"))
        #expect(html.contains("<td>\u{2018}cell\u{2019}</td>"))
    }

    @Test func definitionLists() {
        let html = render("Term \"x\"\n: Def 'y' -- z", configure: { $0.definitionLists = true })
        #expect(html.contains("<dt>Term \u{201C}x\u{201D}</dt>"))
        #expect(html.contains("<dd>Def \u{2018}y\u{2019} \u{2013} z</dd>"))
    }

    @Test func imageAltTextConvertsButItsPathDoesNot() {
        #expect(render(#"!["Alt" -- x](p--q's.png)"#)
                == "<p><img src=\"p--q&#39;s.png\" alt=\"\u{201C}Alt\u{201D} \u{2013} x\"></p>\n")
    }

    @Test func authorTypedTypographicCharactersAreUntouched() {
        #expect(render("\u{201E}Hallo\u{201C} \u{2018}x\u{2019}", language: "de")
                == "<p>\u{201E}Hallo\u{201C} \u{2018}x\u{2019}</p>\n")
        #expect(render("Already \u{2013} set \u{2026}", .asTyped)
                == "<p>Already \u{2013} set \u{2026}</p>\n")
    }
}

@Suite struct TypographicPunctuationExclusionTests {

    @Test func codeSpanBesideProse() {
        #expect(render(#"Say "hi" with `"x" -- 'y' ...` now."#)
                == "<p>Say \u{201C}hi\u{201D} with <code>\"x\" -- 'y' ...</code> now.</p>\n")
    }

    @Test func codeBlocks() {
        let fenced = "```\n\"x\" -- 'y' ...\n```"
        #expect(render(fenced) == "<pre><code>\"x\" -- 'y' ...\n</code></pre>\n")
        let indented = "    \"x\" -- 'y'"
        #expect(render(indented) == "<pre><code>\"x\" -- 'y'\n</code></pre>\n")
    }

    @Test func linkDestinationAndTitle() {
        #expect(render(#"["Go" -- now](http://example.com/a--b'c "ti--tle 'q'")"#)
                == "<p><a href=\"http://example.com/a--b&#39;c\" title=\"ti--tle &#39;q&#39;\">"
                + "\u{201C}Go\u{201D} \u{2013} now</a></p>\n")
    }

    @Test func autolinks() {
        #expect(render("See <http://example.com/a--b'c...> -- \"there\".")
                == "<p>See <a href=\"http://example.com/a--b&#39;c...\">"
                + "http://example.com/a--b'c...</a> \u{2013} \u{201C}there\u{201D}.</p>\n")
    }

    @Test func inlineAndDisplayMath() {
        let inline = render(#"Take $x' = 2$ and "y"."#, configure: { $0.inlineMath = true })
        #expect(inline.contains("<mo>'</mo>"))
        #expect(inline.contains("\u{201C}y\u{201D}"))

        let display = render("$$\n<mi>a--b</mi>\n$$\n\n\"z\"",
                             configure: {
                                 $0.mathBlocks = true
                                 $0.mathDialect = PassthroughMathDialect()
                             })
        #expect(display.contains("<mi>a--b</mi>"))
        #expect(display.contains("\u{201C}z\u{201D}"))
    }

    @Test func rawHTML() {
        #expect(render(#"<span title="a--b 'x'">"in" -- out</span>"#)
                == "<p><span title=\"a--b 'x'\">\u{201C}in\u{201D} \u{2013} out</span></p>\n")
        let block = "<div title=\"a--b\">\n\"x\" -- 'y'\n</div>"
        #expect(render(block) == block + "\n")
    }

    @Test func verseAttributes() {
        let html = render(":::verse {note=\"a--b 'q'\"}\n\"x\"\n:::", configure: { $0.verseBlocks = true })
        #expect(html.contains("data-note=\"a--b &#39;q&#39;\""))
        #expect(html.contains("\u{201C}x\u{201D}"))
    }

    @Test func backslashEscapesStayStraight() {
        #expect(render(#"\"x\" and \'y\' and \-\- and \.\.\."#)
                == "<p>\"x\" and 'y' and -- and ...</p>\n")
    }
}

@Suite struct TypographicPunctuationVerseTests {

    @Test func quotesConvertAndWhitespaceIsUntouched() {
        let html = render(":::verse\n  \"Come,\"  she said,\t'and see  \n\t the sea.'\n:::",
                          configure: { $0.verseBlocks = true })
        #expect(html.contains("<span class=\"verse-line\">  \u{201C}Come,\u{201D}  she said,"
                              + "\t\u{2018}and see  </span>"))
        #expect(html.contains("<span class=\"verse-line\">\t the sea.\u{2019}</span>"))
    }

    @Test func aQuotationPairsAcrossVerseLines() {
        // German closes a single quote with ‘, not the apostrophe, so the
        // closer on the second line shows the two lines shared one scope.
        let html = render(":::verse\n'Komm\nund sieh.'\n:::",
                          .typographic(.german),
                          configure: { $0.verseBlocks = true })
        #expect(html.contains("\u{201A}Komm"))
        #expect(html.contains("sieh.\u{2018}"))
    }

    @Test func separateVerseBlocksDoNotShareAScope() {
        let html = render(":::verse\n'Komm\n:::\n\n:::verse\nsieh.'\n:::",
                          .typographic(.german),
                          configure: { $0.verseBlocks = true })
        #expect(html.contains("sieh.\u{2019}"))
    }
}

@Suite struct TypographicPunctuationLanguageTests {

    private let sample = #""Hello," 'world' don't"#

    @Test func english() {
        #expect(render(sample, language: "en")
                == "<p>\u{201C}Hello,\u{201D} \u{2018}world\u{2019} don\u{2019}t</p>\n")
    }

    @Test func greek() {
        #expect(render(sample, language: "el")
                == "<p>\u{00AB}Hello,\u{00BB} \u{201C}world\u{201D} don\u{2019}t</p>\n")
    }

    @Test func frenchSetsNarrowNoBreakSpaceInsideGuillemetsOnly() {
        let expected = "<p>\u{00AB}\u{202F}Hello,\u{202F}\u{00BB} \u{201C}world\u{201D} don\u{2019}t</p>\n"
        #expect(render(sample, language: "fr") == expected)
        #expect(render(sample, language: "fr-CA") == expected)
    }

    @Test func frenchLeavesAuthorSpacingAlone() {
        #expect(render(#"" Bonjour ""#, language: "fr") == "<p>\u{00AB} Bonjour \u{00BB}</p>\n")
        #expect(render("\"\u{00A0}Bonjour\u{00A0}\"", language: "fr")
                == "<p>\u{00AB}\u{00A0}Bonjour\u{00A0}\u{00BB}</p>\n")
    }

    @Test func german() {
        #expect(render(sample, language: "de")
                == "<p>\u{201E}Hello,\u{201C} \u{201A}world\u{2018} don\u{2019}t</p>\n")
    }

    @Test func swissGerman() {
        #expect(render(sample, language: "de-CH")
                == "<p>\u{00AB}Hello,\u{00BB} \u{2039}world\u{203A} don\u{2019}t</p>\n")
    }

    @Test func tableOfLanguages() {
        #expect(QuoteStyle.forLanguage("es") == .guillemetsWithDoubleSecondary)
        #expect(QuoteStyle.forLanguage("it") == .guillemetsWithDoubleSecondary)
        #expect(QuoteStyle.forLanguage("pt-BR") == .guillemetsWithDoubleSecondary)
        #expect(QuoteStyle.forLanguage("ru") == .russian)
        #expect(QuoteStyle.forLanguage("pl") == .polish)
        #expect(QuoteStyle.forLanguage("cs") == .german)
        #expect(QuoteStyle.forLanguage("nl") == .english)
        #expect(QuoteStyle.forLanguage("de-AT") == .german)
        #expect(QuoteStyle.forLanguage("DE_ch") == .swissGerman)
        #expect(QuoteStyle.forLanguage("de-Latn-CH") == .swissGerman)
    }

    @Test func undeclaredOrUnlistedIsEnglish() {
        #expect(QuoteStyle.forLanguage(nil) == .english)
        #expect(QuoteStyle.forLanguage("") == .english)
        #expect(QuoteStyle.forLanguage("ja") == .english)
        #expect(QuoteStyle.forLanguage("zz-ZZ") == .english)
    }
}

@Suite struct TypographicPunctuationDeterminismTests {

    @Test func unmatchedQuotesKeepEveryCharacter() {
        let source = #"An "unmatched quote and 'one more; then x" and y' end"#
        let first = render(source)
        #expect(first == "<p>An \u{201C}unmatched quote and \u{2018}one more; "
                + "then x\u{201D} and y\u{2019} end</p>\n")
        #expect(render(source) == first)
        #expect(render(source, language: "de") == render(source, language: "de"))
    }

    @Test func unmatchedCloserWithNothingOpen() {
        #expect(render(#"word" and word'"#) == "<p>word\u{201D} and word\u{2019}</p>\n")
    }

    @Test func eachParagraphPairsOnItsOwn() {
        #expect(render("\"Open\n\nclose.\"")
                == "<p>\u{201C}Open</p>\n<p>close.\u{201D}</p>\n")
    }
}

@Suite struct TypographicPunctuationPlainTextTests {

    @Test func convertsEverythingInAPlainString() {
        #expect(TypographicPunctuation.converting(#""My Novel" -- a tale... of 'it'"#)
                == "\u{201C}My Novel\u{201D} \u{2013} a tale\u{2026} of \u{2018}it\u{2019}")
        #expect(TypographicPunctuation.converting(#""Titel""#, quotes: .german)
                == "\u{201E}Titel\u{201C}")
    }

    @Test func hyphenRunsFollowTheParser() {
        // The same rule cmark applies in the body, so metadata and page agree.
        #expect(TypographicPunctuation.converting("a-b--c---d----e-----f")
                == "a-b\u{2013}c\u{2014}d\u{2013}\u{2013}e\u{2014}\u{2013}f")
        #expect(TypographicPunctuation.converting(".....") == "\u{2026}..")
        #expect(render("a----e-----f") == "<p>a\u{2013}\u{2013}e\u{2014}\u{2013}f</p>\n")
    }

    @Test func documentInfoFollowsTheSetting() {
        let info = PDFDocumentInfo(title: #""Quoted" Title"#, author: "O'Brien",
                                   subject: nil, keywords: "one -- two")
        let set = info.applying(.typographic(.english))
        #expect(set.title == "\u{201C}Quoted\u{201D} Title")
        #expect(set.author == "O\u{2019}Brien")
        #expect(set.subject == nil)
        #expect(set.keywords == "one \u{2013} two")
        #expect(info.applying(.asTyped) == info)
    }
}
