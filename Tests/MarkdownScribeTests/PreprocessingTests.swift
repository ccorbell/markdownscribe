//
//  PreprocessingTests.swift
//  MarkdownScribeTests
//
//  Highlight marks, frontmatter, and ${name} variable substitution.
//

import Testing
@testable import MarkdownScribe

@Suite struct HighlightMarkTests {

    private func render(_ markdown: String, _ options: HTMLRenderOptions = .init()) -> String {
        HTMLRenderer(options: options).renderFragment(markdown: markdown)
    }

    @Test func basicHighlight() {
        #expect(render("This is ==important== text.")
                == "<p>This is <mark>important</mark> text.</p>\n")
    }

    @Test func multiWordAndMultipleSpans() {
        #expect(render("==two words== and ==more==")
                == "<p><mark>two words</mark> and <mark>more</mark></p>\n")
    }

    @Test func contentIsEscaped() {
        #expect(render("==a < b==") == "<p><mark>a &lt; b</mark></p>\n")
    }

    @Test func invalidSpansStayLiteral() {
        #expect(render("a == b == c") == "<p>a == b == c</p>\n",
                "Whitespace-adjacent content does not highlight")
        #expect(render("unclosed ==forever") == "<p>unclosed ==forever</p>\n")
        #expect(render("====") == "<p>====</p>\n", "Empty span stays literal")
    }

    @Test func invalidOpenerDoesNotConsumeLaterValidSpan() {
        #expect(render("a == b ==c== d") == "<p>a == b <mark>c</mark> d</p>\n")
    }

    @Test func codeIsExempt() {
        #expect(render("`==not marked==`") == "<p><code>==not marked==</code></p>\n")
        let block = render("```\n==not marked==\n```")
        #expect(block.contains("==not marked=="))
        #expect(!block.contains("<mark>"))
    }

    @Test func offKeepsMarkersLiteral() {
        #expect(render("==kept==", .init(highlightMarks: false)) == "<p>==kept==</p>\n")
    }

    @Test func worksInsideOtherInlineMarkup() {
        #expect(render("**bold ==mark== end**")
                == "<p><strong>bold <mark>mark</mark> end</strong></p>\n")
    }

    @Test func spanCrossingInlineMarkupStaysLiteral() {
        // Documented limitation: the == pair must live in one text run.
        let html = render("==some **bold** text==")
        #expect(!html.contains("<mark>"))
        #expect(html.contains("<strong>bold</strong>"))
    }
}

@Suite struct FrontmatterTests {

    @Test func splitsFieldsAndBody() throws {
        let source = """
        ---
        title: My Doc
        author: C. Corbell
        date: today
        tags: foo, bar
        ---
        # Heading
        """
        let (frontmatter, body) = try #require(Frontmatter.split(source))
        #expect(frontmatter.fields == ["title": "My Doc",
                                       "author": "C. Corbell",
                                       "date": "today",
                                       "tags": "foo, bar"])
        #expect(body == "# Heading")
    }

    @Test func valueMayContainColons() throws {
        let (frontmatter, _) = try #require(Frontmatter.split("---\nhomepage_url: https://example.com\n---\n"))
        #expect(frontmatter.fields == ["homepage_url": "https://example.com"])
    }

    @Test func notFrontmatterCases() {
        #expect(Frontmatter.split("# Doc\n---\nkey: value\n---\n") == nil,
                "Block must start on the first line")
        #expect(Frontmatter.split("---\nkey: value\n") == nil, "No closing delimiter")
        #expect(Frontmatter.split("---\njust prose, no colon\n---\n") == nil,
                "A non-key-value line disqualifies the block")
        #expect(Frontmatter.split("---\n---\nbody") != nil, "Empty block is valid")
    }

    @Test func rendererStripsFrontmatterAndBindsVariables() {
        let source = """
        ---
        title: My Doc
        author: C. Corbell
        ---
        # ${title}

        By ${author}.
        """
        let html = HTMLRenderer().renderFragment(markdown: source)
        #expect(html == "<h1>My Doc</h1>\n<p>By C. Corbell.</p>\n")
        #expect(!html.contains("<hr>"))
    }

    @Test func optionOffLeavesFrontmatterAsMarkdown() {
        let html = HTMLRenderer(options: .init(parsesFrontmatter: false))
            .renderFragment(markdown: "---\ntitle: My Doc\n---\nbody")
        #expect(html.contains("My Doc"))
        #expect(html.contains("<hr>") || html.contains("<h2>"),
                "Without the option the delimiters render as ordinary Markdown")
    }

    @Test func explicitVariablesWinOverFrontmatter() {
        var renderer = HTMLRenderer()
        renderer.variables = ["title": "Override"]
        let html = renderer.renderFragment(markdown: "---\ntitle: From Doc\n---\n${title}")
        #expect(html == "<p>Override</p>\n")
    }
}

@Suite struct VariableSubstitutionTests {

    @Test func substitutesKnownNames() {
        let result = VariableSubstitution.apply(["name": "World"], to: "Hello ${name}!")
        #expect(result == "Hello World!")
    }

    @Test func unknownAndMalformedStayLiteral() {
        #expect(VariableSubstitution.apply(["a": "x"], to: "${b} and ${unclosed") == "${b} and ${unclosed")
        #expect(VariableSubstitution.apply([:], to: "${a}") == "${a}")
    }

    @Test func valuesAreNotRescanned() {
        let result = VariableSubstitution.apply(["a": "${b}", "b": "boom"], to: "${a}")
        #expect(result == "${b}", "One pass: substituted values stay as-is")
    }

    @Test func rendererSubstitutesThroughoutIncludingCode() {
        var renderer = HTMLRenderer()
        renderer.variables = ["v": "1.2"]
        let html = renderer.renderFragment(markdown: "Version `${v}` of ${v}")
        #expect(html == "<p>Version <code>1.2</code> of 1.2</p>\n")
    }

    @Test func htmlValuedVariableFollowsRawHTMLPolicy() {
        var renderer = HTMLRenderer()
        renderer.variables = ["badge": "<span class=\"badge\">NEW</span>"]
        #expect(renderer.renderFragment(markdown: "Item ${badge}")
                == "<p>Item <span class=\"badge\">NEW</span></p>\n")

        renderer.options.rawHTMLPolicy = .escape
        #expect(renderer.renderFragment(markdown: "Item ${badge}")
                == "<p>Item &lt;span class=\"badge\"&gt;NEW&lt;/span&gt;</p>\n",
                "Text-context escaping: &<> only, quotes stay literal")
    }

    @Test func documentRenderPathDoesNotSubstitute() {
        var renderer = HTMLRenderer()
        renderer.variables = ["a": "x"]
        let document = parse("${a}")
        #expect(renderer.renderFragment(document) == "<p>${a}</p>\n",
                "Preprocessing applies only to the markdown-source path")
    }
}
