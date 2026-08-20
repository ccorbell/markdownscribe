//
//  SourceLineBreaksTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

@Suite struct SourceLineBreaksTests {

    /// Every transform in these tests must satisfy the library's contract:
    /// rendered output is unchanged. These helpers assert it on every call, so
    /// each behavioral test doubles as an invariant test.
    private func unwrapped(_ source: String) -> SourceLineBreaks.Result {
        let result = SourceLineBreaks.unwrap(source)
        #expect(SourceLineBreaks.rendersIdentically(source, result.text))
        return result
    }

    private func wrapped(_ source: String, width: Int) -> SourceLineBreaks.Result {
        let result = SourceLineBreaks.wrap(source, maxWidth: width)
        #expect(SourceLineBreaks.rendersIdentically(source, result.text))
        return result
    }

    // MARK: - Unwrap: joining

    @Test func plainParagraphsJoin() {
        let result = unwrapped("One line\nand two\nand three.\n\nSecond para\nhere.")
        #expect(result.text == "One line and two and three.\n\nSecond para here.")
        #expect(result.changeCount == 3)
    }

    @Test func hardBreaksAreKept() {
        let result = unwrapped("alpha  \nbeta\ngamma\\\ndelta")
        #expect(result.text == "alpha  \nbeta gamma\\\ndelta")
        #expect(result.changeCount == 1)
    }

    @Test func escapedBackslashIsNotAHardBreak() {
        // `\\` is a literal backslash; the newline after it is soft.
        let result = unwrapped("alpha\\\\\nbeta")
        #expect(result.text == "alpha\\\\ beta")
        #expect(result.changeCount == 1)
    }

    @Test func trailingSingleSpaceCollapsesIntoTheJoin() {
        let result = unwrapped("alpha \nbeta")
        #expect(result.text == "alpha beta")
    }

    @Test func listItemsJoinWithContinuationIndentConsumed() {
        let result = unwrapped("- item one\n  continues\n- item two\ncontinues lazily")
        #expect(result.text == "- item one continues\n- item two continues lazily")
        #expect(result.changeCount == 2)
    }

    @Test func orderedAndTaskItemsJoin() {
        let result = unwrapped("1. first\n   more\n2. [ ] task\n   rest")
        #expect(result.text == "1. first more\n2. [ ] task rest")
        #expect(result.changeCount == 2)
    }

    @Test func blockquoteParagraphsJoinConsumingMarkers() {
        let result = unwrapped("> quoted text\n> continues here")
        #expect(result.text == "> quoted text continues here")
        #expect(result.changeCount == 1)
    }

    @Test func lazyBlockquoteContinuationJoins() {
        let result = unwrapped("> quoted\ncontinues")
        #expect(result.text == "> quoted continues")
    }

    @Test func quoteInsideListJoins() {
        let result = unwrapped("- > quote inside\n  > more")
        #expect(result.text == "- > quote inside more")
    }

    @Test func singleLineAndEmptyAreNoOps() {
        #expect(unwrapped("Just one line.").changeCount == 0)
        #expect(unwrapped("").changeCount == 0)
        #expect(unwrapped("Just one line.").text == "Just one line.")
    }

    @Test func crlfDocumentJoins() {
        let result = unwrapped("alpha\r\nbeta")
        #expect(result.text == "alpha beta")
        #expect(result.changeCount == 1)
    }

    // MARK: - Unwrap: exclusions

    @Test func fencedCodeIsUntouched() {
        let source = "```\nline one\nline two\n```"
        let result = unwrapped(source)
        #expect(result.text == source)
        #expect(result.changeCount == 0)
    }

    @Test func indentedCodeIsUntouched() {
        let source = "para\n\n    code line\n    second code line"
        #expect(unwrapped(source).changeCount == 0)
    }

    @Test func htmlBlockIsUntouched() {
        let source = "<div>\nraw\n</div>"
        let result = unwrapped(source)
        #expect(result.text == source)
    }

    @Test func tableIsUntouched() {
        let source = "| a | b |\n| - | - |\n| c | d |"
        let result = unwrapped(source)
        #expect(result.text == source)
        #expect(result.changeCount == 0)
    }

    @Test func frontMatterIsUntouchedWhileBodyJoins() {
        let result = unwrapped("---\ntitle: Doc\nauthor: C. C.\n---\n\npara\njoins")
        #expect(result.text == "---\ntitle: Doc\nauthor: C. C.\n---\n\npara joins")
        #expect(result.changeCount == 1)
    }

    @Test func verseBlockIsUntouched() {
        let source = ":::verse\nroses are red\nviolets are blue\n:::"
        let result = unwrapped(source)
        #expect(result.text == source)
        #expect(result.changeCount == 0)
    }

    @Test func verseShownInCodeFenceIsStillCode() {
        // The fence scan must not treat a code-sample `:::verse` as real verse;
        // either way these lines are code and stay untouched.
        let source = "```\n:::verse\nsample\n:::\n```\n\npara\njoins"
        let result = unwrapped(source)
        #expect(result.text == "```\n:::verse\nsample\n:::\n```\n\npara joins")
    }

    @Test func unclosedVerseRunsToEndOfDocument() {
        let source = "para\njoins\n\n:::verse\nline one\nline two"
        let result = unwrapped(source)
        #expect(result.text == "para joins\n\n:::verse\nline one\nline two")
        #expect(result.changeCount == 1)
    }

    @Test func mathBlockIsUntouched() {
        let source = "$$\nx = y\n$$"
        let result = unwrapped(source)
        #expect(result.text == source)
        #expect(result.changeCount == 0)
    }

    @Test func directiveContentIsUntouched() {
        let source = "@comment {\nhidden line one\nhidden line two\n}"
        let result = unwrapped(source)
        #expect(result.text == source)
    }

    @Test func setextHeadingIsUntouched() {
        let result = unwrapped("Title\n=====\n\nBody text\njoins")
        #expect(result.text == "Title\n=====\n\nBody text joins")
        #expect(result.changeCount == 1)
    }

    @Test func renderingCheckerDetectsRealDamage() {
        // Negative control: hand-joining verse lines *does* change rendering,
        // and the checker must say so.
        #expect(!SourceLineBreaks.rendersIdentically(":::verse\na\nb\n:::",
                                                     ":::verse\na b\n:::"))
    }

    // MARK: - Wrap

    @Test func basicReflowRespectsWidth() {
        let source = "The quick brown fox jumps over the lazy dog and keeps on running."
        let result = wrapped(source, width: 20)
        #expect(result.changeCount > 0)
        for line in result.text.split(separator: "\n") {
            #expect(line.count <= 20)
        }
        // Round trip: unwrapping the wrapped text restores the original.
        #expect(SourceLineBreaks.unwrap(result.text).text == source)
    }

    @Test func longWordOccupiesItsOwnOverlongLine() {
        let url = "https://example.com/a/very/long/path/that/keeps/going"
        let result = wrapped("short \(url) more", width: 20)
        #expect(result.text == "short\n\(url)\nmore")
    }

    @Test func multiSpaceGapsAreNeverBreakPoints() {
        // The double space renders verbatim, so the break lands at the next
        // single space and the first line runs long.
        let result = wrapped("aaaa  bbbb cccc", width: 8)
        #expect(result.text == "aaaa  bbbb\ncccc")
    }

    @Test func listContinuationAlignsUnderContent() {
        let result = wrapped("- alpha beta gamma delta", width: 12)
        #expect(result.text == "- alpha beta\n  gamma\n  delta")
    }

    @Test func orderedListContinuationBlanksTheMarker() {
        let result = wrapped("12. alpha beta gamma delta", width: 14)
        #expect(result.text == "12. alpha beta\n    gamma\n    delta")
    }

    @Test func blockquoteContinuationRepeatsTheMarker() {
        let result = wrapped("> alpha beta gamma delta", width: 12)
        #expect(result.text == "> alpha beta\n> gamma\n> delta")
    }

    @Test func hardBreakSurvivesASplit() {
        let result = wrapped("aaaa bbbb  \ncccc", width: 6)
        #expect(result.text == "aaaa\nbbbb  \ncccc")
    }

    @Test func excludedBlocksAreNeverWrapped() {
        let code = "```\na very long code line that would certainly wrap if it were prose\n```"
        #expect(wrapped(code, width: 20).changeCount == 0)

        let verse = ":::verse\na very long verse line that would certainly wrap if it were prose\n:::"
        #expect(wrapped(verse, width: 20).changeCount == 0)

        let table = "| a very long header cell | another very long header cell |\n| - | - |"
        #expect(wrapped(table, width: 20).changeCount == 0)
    }

    @Test func crlfTerminatorIsPreservedOnInsertedBreaks() {
        let result = wrapped("aaaa bbbb cccc\r\n", width: 9)
        #expect(result.text == "aaaa bbbb\r\ncccc\r\n")
    }

    @Test func unwrapThenWrapComposes() {
        let source = "One two three four\nfive six seven eight\nnine ten."
        let unwrapResult = SourceLineBreaks.unwrap(source)
        let result = wrapped(unwrapResult.text, width: 14)
        for line in result.text.split(separator: "\n") {
            #expect(line.count <= 14)
        }
        #expect(SourceLineBreaks.unwrap(result.text).text == unwrapResult.text)
    }

    // MARK: - Hazardous line starts

    @Test func hazardousTokensAreDetected() {
        let hazardous = [">", ">quoted", "-", "--", "---", "+", "*", "***",
                         "___", "=", "===", "#", "######", "```", "```swift",
                         "~~~", ":::", ":::verse", "$$", "$$x", "@scenebreak",
                         "<div>", "</p>", "1.", "23)", "9."]
        for token in hazardous {
            #expect(SourceLineBreaks.isHazardousLineStart(Substring(token)),
                    "expected \"\(token)\" to be hazardous")
        }
    }

    @Test func safeTokensAreNotDetected() {
        let safe = ["word", "-foo", "+1", "**", "#tag", "#######", "1.5",
                    "1998", "10)x", "`code`", "~one~", "::", "$5", "@",
                    "e.g.", "(paren", "\"quote"]
        for token in safe {
            #expect(!SourceLineBreaks.isHazardousLineStart(Substring(token)),
                    "expected \"\(token)\" to be safe")
        }
    }

    @Test func wrapNeverStartsALineWithAHazardousToken() {
        // "-" would become a list marker at line start; the break shifts past
        // it and the carrying line runs long instead.
        let result = wrapped("word word - word", width: 9)
        #expect(result.text == "word word -\nword")

        let ordered = wrapped("pick number 7. then continue onward", width: 12)
        for line in ordered.text.split(separator: "\n") {
            #expect(!line.hasPrefix("7. "))
        }
    }

    // MARK: - Offset mapping

    @Test func mapOffsetShiftsAcrossJoins() {
        let result = unwrapped("> alpha\n> beta")
        #expect(result.text == "> alpha beta")
        // 'b' of "beta" was at offset 10; the join removed "\n> " (3 chars)
        // for " " (1), so it lands at 8.
        #expect(result.mapOffset(10) == 8)
        // An offset inside the replaced region clamps to the join point.
        #expect(result.mapOffset(8) == 8)
        // Offsets before the edit are unchanged.
        #expect(result.mapOffset(3) == 3)
    }

    @Test func mapOffsetShiftsAcrossInsertedBreaks() {
        let result = wrapped("alpha beta gamma", width: 10)
        #expect(result.text == "alpha beta\ngamma")
        // 'g' of "gamma" was at 11; the single space at 10 became "\n" (same
        // length), so it stays at 11.
        #expect(result.mapOffset(11) == 11)

        let quoted = wrapped("> alpha beta gamma", width: 12)
        #expect(quoted.text == "> alpha beta\n> gamma")
        // 'g' was at 13; " " became "\n> " (+2).
        #expect(quoted.mapOffset(13) == 15)
    }

    // MARK: - Kitchen sink

    @Test func mixedDocumentOnlyTouchesProse() {
        let source = """
        ---
        title: Sample
        ---

        # Heading

        A paragraph
        split over
        three lines.

        ```swift
        let code = "stays"
        let more = "stays"
        ```

        - a list item
          that continues

        > a quote
        > that continues

        :::verse
        verse line one
        verse line two
        :::

        $$
        e = mc^2
        $$

        | h1 | h2 |
        | -- | -- |

        @scenebreak

        Final para
        joins too.
        """
        let result = unwrapped(source)
        // 2 joins in the opening paragraph, 1 in the list item, 1 in the
        // quote, 1 in the final paragraph.
        #expect(result.changeCount == 5)
        #expect(result.text.contains("A paragraph split over three lines."))
        #expect(result.text.contains("- a list item that continues"))
        #expect(result.text.contains("> a quote that continues"))
        #expect(result.text.contains("Final para joins too."))
        #expect(result.text.contains("verse line one\nverse line two"))
        #expect(result.text.contains("let code = \"stays\"\nlet more = \"stays\""))
        #expect(result.text.contains("e = mc^2"))
        #expect(result.text.contains("title: Sample"))
    }
}
