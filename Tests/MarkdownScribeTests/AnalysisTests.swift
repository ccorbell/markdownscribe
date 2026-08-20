//
//  AnalysisTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

@Suite struct AnalysisTests {

    private let source = """
    # Book Title

    Some opening prose with **style** and a [link](https://example.com).

    ## Chapter One

    First chapter text.

    ### Scene

    Deeper.

    ## Chapter Two

    More text here.

    # Appendix

    ## Chapter One

    Same-name heading for slug dedup.
    """

    @Test func outlineNestsByLevel() {
        let outline = DocumentOutline(from: parse(source))
        #expect(outline.entries.count == 2)

        let book = outline.entries[0]
        #expect(book.level == 1)
        #expect(book.text == "Book Title")
        #expect(book.children.map(\.text) == ["Chapter One", "Chapter Two"])
        #expect(book.children[0].children.map(\.text) == ["Scene"])

        let appendix = outline.entries[1]
        #expect(appendix.text == "Appendix")
        #expect(appendix.children.map(\.text) == ["Chapter One"])
    }

    @Test func outlineSlugsMatchRenderedAnchors() {
        let document = parse(source)
        let outline = DocumentOutline(from: document)
        let html = HTMLRenderer(options: .init(headingAnchors: true)).renderFragment(document)

        var slugs: [String] = []
        func collect(_ entries: [DocumentOutline.Entry]) {
            for entry in entries {
                slugs.append(entry.slug)
                collect(entry.children)
            }
        }
        collect(outline.entries)

        #expect(slugs.contains("chapter-one"))
        #expect(slugs.contains("chapter-one-1"))
        for slug in slugs {
            #expect(html.contains(" id=\"\(slug)\""), "Rendered HTML missing anchor \(slug)")
        }
    }

    @Test func plainTextStripsMarkup() {
        let text = PlainText.extract(from: parse("Some **bold** and a [link](https://example.com).\n\n<div>skipped</div>"))
        #expect(text == "Some bold and a link.")
    }

    @Test func wordCount() {
        #expect(PlainText.wordCount(of: parse("One *two* three\n\nfour.")) == 4)
        #expect(PlainText.wordCount(of: parse("")) == 0)
    }

    @Test func readingTime() {
        let words = Array(repeating: "word", count: 500).joined(separator: " ")
        let time = PlainText.readingTime(of: parse(words), wordsPerMinute: 250)
        #expect(time == 120)
    }
}
