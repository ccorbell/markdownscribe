//
//  DefinitionListTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

/// The options definition lists are defined against. Pretty-printing stays off
/// so the expected strings read as the flat fragment the renderer emits.
private let options = HTMLRenderOptions(definitionLists: true)

private func render(_ source: String,
                    _ options: HTMLRenderOptions = options) -> String {
    HTMLRenderer(options: options).renderFragment(markdown: source)
}

@Suite struct DefinitionListRenderingTests {

    @Test func rendersATermAndItsDefinition() {
        #expect(render("Apple\n:   Pomaceous fruit.")
                == "<dl>\n<dt>Apple</dt>\n<dd>Pomaceous fruit.</dd>\n</dl>\n")
    }

    @Test func rendersMultipleTermsForOneDefinition() {
        #expect(render("Apple\nMalus\n:   A fruit.")
                == "<dl>\n<dt>Apple</dt>\n<dt>Malus</dt>\n<dd>A fruit.</dd>\n</dl>\n")
    }

    @Test func rendersMultipleDefinitionsForOneTerm() {
        #expect(render("Orange\n:   A fruit.\n:   A colour.")
                == "<dl>\n<dt>Orange</dt>\n<dd>A fruit.</dd>\n<dd>A colour.</dd>\n</dl>\n")
    }

    @Test func rendersConsecutiveGroupsAsOneList() {
        #expect(render("Apple\n:   A fruit.\nOrange\n:   Another.")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n"
                 + "<dt>Orange</dt>\n<dd>Another.</dd>\n</dl>\n")
    }

    @Test func adjacentGroupsMergeIntoOneList() {
        // A blank line separates items, it does not end the list — the
        // behaviour of both reference dialects.
        #expect(render("Apple\n:   A fruit.\n\nOrange\n:   Another.")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n"
                 + "<dt>Orange</dt>\n<dd>Another.</dd>\n</dl>\n")
    }

    @Test func anInterveningBlockEndsTheList() {
        let html = render("Apple\n:   A fruit.\n\n## Break\n\nOrange\n:   Another.")
        #expect(html == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n"
                      + "<h2>Break</h2>\n"
                      + "<dl>\n<dt>Orange</dt>\n<dd>Another.</dd>\n</dl>\n")
    }

    @Test func aBareColonIsAnEmptyDefinition() {
        #expect(render("Apple\n:") == "<dl>\n<dt>Apple</dt>\n<dd></dd>\n</dl>\n")
    }

    @Test func marginalWhitespaceAroundTheMarkerIsTheMarkers() {
        // Any run of spaces or tabs after the colon belongs to the marker, and
        // trailing whitespace never reaches the `dd`.
        #expect(render("Apple\n:\t\tA fruit.  ")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n")
    }

    @Test func prettyPrintIndentsTheListContents() {
        var pretty = options
        pretty.prettyPrint = true
        #expect(render("Apple\n:   A fruit.", pretty)
                == "<dl>\n  <dt>Apple</dt>\n  <dd>A fruit.</dd>\n</dl>\n")
    }
}

@Suite struct DefinitionListRecognitionTests {

    @Test func offByDefault() {
        #expect(HTMLRenderOptions().definitionLists == false)
        #expect(render("Apple\n:   A fruit.", HTMLRenderOptions())
                == "<p>Apple :   A fruit.</p>\n")
    }

    @Test func prosePassesThrough() {
        #expect(render("Just a line\nand another.")
                == "<p>Just a line and another.</p>\n")
    }

    @Test func aDefinitionWithNoTermIsNotAList() {
        // The first line must be a term; a paragraph opening with a marker is
        // prose that happens to start with a colon.
        #expect(render(":   Orphan.\n:   Another.")
                == "<p>:   Orphan. :   Another.</p>\n")
    }

    @Test func trailingTermsWithNoDefinitionStayProse() {
        // `(term+ definition+)+` — the list ends at the last definition, and
        // the dangling term after it is prose in its own right. The run ends
        // part-way through the paragraph, so a blank line is inserted to keep
        // the two apart.
        #expect(render("Apple\n:   A fruit.\nbut then prose.")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n"
                 + "<p>but then prose.</p>\n")
    }

    @Test func aTrailingTermIsCompletedByTheNextParagraph() {
        // The term dangles only until the blank line is crossed.
        #expect(render("Apple\n:   A fruit.\nOrange\n\n:   Citrus.")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n"
                 + "<dt>Orange</dt>\n<dd>Citrus.</dd>\n</dl>\n")
    }

    @Test func aLeadingOrphanDefinitionStaysProse() {
        #expect(render(":   orphan\nApple\n:   A fruit.")
                == "<p>:   orphan</p>\n"
                 + "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n")
    }

    @Test func aSingleLineIsNeverAList() {
        #expect(render(":   Lonely.") == "<p>:   Lonely.</p>\n")
    }

    @Test func twoColonsIsATermNotAMarker() {
        #expect(render("Apple\n::   not a marker\n:   real definition.")
                == "<dl>\n<dt>Apple</dt>\n<dt>::   not a marker</dt>\n"
                 + "<dd>real definition.</dd>\n</dl>\n")
    }

    @Test func aColonMustBeFollowedByWhitespace() {
        #expect(render("Apple\n:not a marker\n:   real definition.")
                == "<dl>\n<dt>Apple</dt>\n<dt>:not a marker</dt>\n"
                 + "<dd>real definition.</dd>\n</dl>\n")
    }

    @Test func codeBlocksAreNotScanned() {
        let html = render("```\nApple\n:   A fruit.\n```")
        #expect(html.contains("<pre><code>"))
        #expect(!html.contains("<dl>"))
    }

    @Test func setextHeadingsAreNotLists() {
        // The lines are a `Heading`, not a `Paragraph`, so they never reach
        // the recognizer.
        #expect(render("Apple\n:   A fruit.\n===").contains("<h1>"))
    }

    @Test func displayMathIsLeftAlone() {
        let html = render("$$\nx\n: y\n$$")
        #expect(!html.contains("<dl>"))
    }

    @Test func aBlockInterruptingTheParagraphEndsTheList() {
        #expect(render("Apple\n:   A fruit.\n- item")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n"
                 + "<ul>\n<li>item</li>\n</ul>\n")
    }
}

@Suite struct DefinitionListContainerTests {

    @Test func survivesInsideABlockquote() {
        #expect(render("> Apple\n> :   A fruit.")
                == "<blockquote>\n<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n</blockquote>\n")
    }

    @Test func survivesALazyBlockquoteContinuation() {
        #expect(render("> Apple\n:   A fruit.")
                == "<blockquote>\n<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n</blockquote>\n")
    }

}

@Suite struct DefinitionListInlineContentTests {

    @Test func termsAndDefinitionsTakeInlineMarkup() {
        #expect(render("*Apple*\n:   A **fruit** with [a link](x).")
                == "<dl>\n<dt><em>Apple</em></dt>\n"
                 + "<dd>A <strong>fruit</strong> with <a href=\"x\">a link</a>.</dd>\n</dl>\n")
    }

    @Test func blockSyntaxInsideADefinitionStaysLiteral() {
        // `:   - item` strips to a line that would otherwise parse as a list.
        #expect(render("Apple\n:   - not a list")
                == "<dl>\n<dt>Apple</dt>\n<dd>- not a list</dd>\n</dl>\n")
    }

    @Test func customizingHooksReachDefinitionContent() {
        struct Upcaser: HTMLRenderCustomizing {
            func transformInline(_ text: String) -> String? { text.uppercased() }
        }
        let renderer = HTMLRenderer(options: options, customizing: Upcaser())
        #expect(renderer.renderFragment(markdown: "Apple\n:   a fruit.")
                == "<dl>\n<dt>APPLE</dt>\n<dd>A FRUIT.</dd>\n</dl>\n")
    }

    @Test func variableSubstitutionReachesDefinitionContent() {
        let renderer = HTMLRenderer(options: options, variables: ["fruit": "Apple"])
        #expect(renderer.renderFragment(markdown: "${fruit}\n:   A fruit.")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n")
    }
}

@Suite struct DefinitionListPrePassInteractionTests {

    /// Verse runs first, so its content never reaches the definition scan and
    /// its sentinels must survive it intact.
    @Test func verseAndDefinitionListsCoexist() {
        var both = options
        both.verseBlocks = true
        let html = render(":::verse\nRoses are red\n:   still verse\n:::\n\nApple\n:   A fruit.",
                          both)
        #expect(html.contains("<span class=\"verse-line\">:   still verse</span>"))
        #expect(html.contains("<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>"))
        #expect(!html.contains("MSVERSE"))
        #expect(!html.contains("MSDEFS"))
    }

    @Test func aForgedSentinelCannotSurvive() {
        let forged = "\u{E000}MSDEFS:0\u{E000}\n\nApple\n:   A fruit."
        let html = render(forged)
        #expect(html.contains("<p>MSDEFS:0</p>"))
        #expect(html.contains("<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>"))
    }

    @Test func rawHTMLPolicyDoesNotReachTheList() {
        // The sentinel is text, not raw HTML, so `.strip` can't delete the
        // list — that is the whole reason for the indirection.
        var stripping = options
        stripping.rawHTMLPolicy = .strip
        #expect(render("Apple\n:   A fruit.", stripping)
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n")
    }

    @Test func renderingAParsedDocumentSeesNoDefinitionLists() {
        // Documented limitation, shared with verse: the construct is
        // source-level, and an AST has already lost the line structure.
        let renderer = HTMLRenderer(options: options)
        #expect(renderer.renderFragment(parse("Apple\n:   A fruit."))
                == "<p>Apple :   A fruit.</p>\n")
    }
}

@Suite struct DefinitionListSourceLineBreakTests {

    @Test func unwrapLeavesADefinitionListAlone() {
        let source = "Apple\n:   A fruit.\n:   A company."
        #expect(SourceLineBreaks.unwrap(source).text == source)
        #expect(SourceLineBreaks.unwrap(source).changeCount == 0)
    }

    @Test func unwrapLeavesAParagraphThatOnlyPartlyFormsAList() {
        // The list ends mid-paragraph; joining any of those lines would still
        // change what the paragraph renders to, so the whole paragraph is out.
        let source = "Apple\n:   A fruit.\nbut then prose."
        #expect(SourceLineBreaks.unwrap(source).text == source)
    }

    @Test func unwrapStillJoinsProseThatMerelyContainsAColon() {
        let source = "Apple has a colon: and this line follows\nacross two lines."
        let result = SourceLineBreaks.unwrap(source)
        #expect(result.text == "Apple has a colon: and this line follows across two lines.")
        #expect(SourceLineBreaks.rendersIdentically(source, result.text))
    }

    @Test func wrapNeverPushesABareColonToLineStart() {
        let source = "aaaa bbbb cccc dddd : eeee ffff"
        let result = SourceLineBreaks.wrap(source, maxWidth: 20)
        #expect(SourceLineBreaks.rendersIdentically(source, result.text))
        for line in result.text.split(separator: "\n") {
            #expect(line.drop(while: { $0 == " " }).first != ":")
        }
    }

    @Test func wrapLeavesADefinitionListAlone() {
        let source = "A very long term indeed that runs on\n"
            + ":   and a very long definition that also runs on and on"
        #expect(SourceLineBreaks.wrap(source, maxWidth: 20).text == source)
    }
}

/// The blank-line form. It is the canonical example in both reference
/// dialects, and it changes nothing about the output: a `dd` still holds
/// inline content, never a wrapped paragraph.
@Suite struct DefinitionListLooseFormTests {

    @Test func aBlankLineMaySeparateTermFromDefinition() {
        #expect(render("Apple\n\n:   Pomaceous fruit.")
                == "<dl>\n<dt>Apple</dt>\n<dd>Pomaceous fruit.</dd>\n</dl>\n")
    }

    @Test func aBlankLineMaySeparateDefinitions() {
        #expect(render("Orange\n\n:   A fruit.\n\n:   A colour.")
                == "<dl>\n<dt>Orange</dt>\n<dd>A fruit.</dd>\n<dd>A colour.</dd>\n</dl>\n")
    }

    @Test func multipleTermsMayPrecedeABlankLine() {
        #expect(render("Apple\nMalus\n\n:   A fruit.")
                == "<dl>\n<dt>Apple</dt>\n<dt>Malus</dt>\n<dd>A fruit.</dd>\n</dl>\n")
    }

    @Test func looseGroupsChainIntoOneList() {
        #expect(render("Apple\n\n:   A fruit.\n\nOrange\n\n:   Citrus.")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n"
                 + "<dt>Orange</dt>\n<dd>Citrus.</dd>\n</dl>\n")
    }

    @Test func tightAndLooseGroupsMixInOneList() {
        #expect(render("Apple\n:   A fruit.\n\nOrange\n\n:   Citrus.")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n"
                 + "<dt>Orange</dt>\n<dd>Citrus.</dd>\n</dl>\n")
    }

    /// The rule that makes the loose form safe: a group's terms all come from
    /// one paragraph, so ordinary prose above a list is not swallowed as an
    /// extra term.
    @Test func aPrecedingProseParagraphIsNotATerm() {
        #expect(render("Intro paragraph.\n\nApple\n\n:   A fruit.")
                == "<p>Intro paragraph.</p>\n"
                 + "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n")
    }

    @Test func trailingProseAfterAListIsNotATerm() {
        #expect(render("Apple\n\n:   A fruit.\n\nOrange\n\nBanana")
                == "<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n"
                 + "<p>Orange</p>\n<p>Banana</p>\n")
    }

    @Test func aLooseListSurvivesInsideABlockquote() {
        #expect(render("> Apple\n>\n> :   A fruit.")
                == "<blockquote>\n<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>\n</blockquote>\n")
    }

    @Test func unwrapLeavesALooseTermBlockAlone() {
        // Two term lines in one paragraph: joining them would make one term
        // out of two, which is a rendering change.
        let source = "Apple\nMalus\n\n:   A fruit."
        #expect(SourceLineBreaks.unwrap(source).text == source)
    }
}

@Suite struct DefinitionListListItemTests {

    /// A list item's marker shares the first line with the item's first
    /// paragraph, so collapsing that line would dissolve the list. The same
    /// corner `VerseExtractor` declines, for the same reason.
    @Test func aListItemsOwnFirstParagraphIsLeftAlone() {
        #expect(render("- Apple\n  :   A fruit.")
                == "<ul>\n<li>Apple :   A fruit.</li>\n</ul>\n")
    }

    @Test func aLaterParagraphInAListItemStillWorks() {
        let html = render("- item\n\n  Apple\n  :   A fruit.")
        #expect(html.contains("<li>"))
        #expect(html.contains("<dl>\n<dt>Apple</dt>\n<dd>A fruit.</dd>\n</dl>"))
        #expect(html.contains("</li>"))
    }
}
