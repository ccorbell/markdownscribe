//
//  OptionsTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

@Suite struct OptionsTests {

    private func render(_ markdown: String, _ options: HTMLRenderOptions) -> String {
        HTMLRenderer(options: options).renderFragment(markdown: markdown)
    }

    // MARK: Soft breaks

    @Test func softBreakSpace() {
        #expect(render("line one\nline two", .init(softBreak: .space))
                == "<p>line one line two</p>\n")
    }

    @Test func softBreakNewline() {
        #expect(render("line one\nline two", .init(softBreak: .newline))
                == "<p>line one\nline two</p>\n")
    }

    @Test func softBreakLineBreak() {
        #expect(render("line one\nline two", .init(softBreak: .lineBreak))
                == "<p>line one<br>\nline two</p>\n")
    }

    // MARK: Raw HTML policy

    @Test func rawHTMLEscape() {
        let html = render("before\n\n<div>x</div>\n\nInline <b>bold</b>.", .init(rawHTMLPolicy: .escape))
        #expect(html.contains("&lt;div&gt;x&lt;/div&gt;"))
        #expect(html.contains("Inline &lt;b&gt;bold&lt;/b&gt;."))
        #expect(!html.contains("<div>"))
    }

    @Test func rawHTMLStrip() {
        let html = render("before\n\n<div>x</div>\n\nInline <b>bold</b>.", .init(rawHTMLPolicy: .strip))
        #expect(html == "<p>before</p>\n<p>Inline bold.</p>\n")
    }

    // MARK: Heading anchors and slugs

    @Test func headingAnchorsOffByDefault() {
        #expect(render("# One", .init()) == "<h1>One</h1>\n")
    }

    @Test func headingAnchorsStandardSlugs() {
        let html = render("# Chapter One: The Sea!\n\n## Chapter One: The Sea!\n",
                          .init(headingAnchors: true))
        #expect(html.contains("<h1 id=\"chapter-one-the-sea\">"))
        #expect(html.contains("<h2 id=\"chapter-one-the-sea-1\">"))
    }

    @Test func headingAnchorsCustomSlug() {
        let options = HTMLRenderOptions(headingAnchors: true,
                                        slugStrategy: .custom { text in "x-\(text.count)" })
        #expect(render("# abc", options) == "<h1 id=\"x-3\">abc</h1>\n")
    }

    @Test func emptySlugFallsBack() {
        #expect(SlugGenerator.standardSlug(for: "!!!") == "section")
    }

    // MARK: Code language class

    @Test func codeLanguageClassPrefixCustom() {
        let html = render("```swift\nx\n```", .init(codeLanguageClassPrefix: "lang-"))
        #expect(html.contains("class=\"lang-swift\""))
    }

    @Test func codeLanguageClassPrefixNil() {
        let html = render("```swift\nx\n```", .init(codeLanguageClassPrefix: nil))
        #expect(html == "<pre><code>x\n</code></pre>\n")
    }

    // MARK: Task lists

    @Test func taskCheckboxesOffKeepsMarkerText() {
        let html = render("- [x] done\n- [ ] todo", .init(taskListCheckboxes: false))
        #expect(html.contains("<li>[x] done</li>"))
        #expect(html.contains("<li>[ ] todo</li>"))
        #expect(!html.contains("<input"))
    }

    // MARK: Pretty print

    @Test func prettyPrintIndentsNestedBlocks() {
        let html = render("> quoted", .init(prettyPrint: true))
        #expect(html == "<blockquote>\n  <p>quoted</p>\n</blockquote>\n")
    }
}
