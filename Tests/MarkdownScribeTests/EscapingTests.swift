//
//  EscapingTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

@Suite struct EscapingTests {

    @Test func textContextEscapes() {
        #expect(HTMLEscaping.text("a < b & c > d") == "a &lt; b &amp; c &gt; d")
        #expect(HTMLEscaping.text("\"quotes\" stay 'raw' in text") == "\"quotes\" stay 'raw' in text")
    }

    @Test func attributeContextEscapes() {
        #expect(HTMLEscaping.attribute("say \"hi\" & 'bye' <now>")
                == "say &quot;hi&quot; &amp; &#39;bye&#39; &lt;now&gt;")
    }

    @Test func renderedTextIsEscaped() {
        // Note `1 < 2`, not `<word>`: the latter parses as InlineHTML per
        // CommonMark and passes through under the default raw-HTML policy.
        let html = HTMLRenderer().renderFragment(markdown: "AT&T claims 1 < 2 literally.")
        #expect(html == "<p>AT&amp;T claims 1 &lt; 2 literally.</p>\n")
    }

    @Test func attributeValuesAreEscaped() {
        let html = HTMLRenderer().renderFragment(markdown: "[x](https://example.com?a=1&b=2 \"A \\\"quoted\\\" title\")")
        #expect(html.contains("href=\"https://example.com?a=1&amp;b=2\""))
        #expect(html.contains("title=\"A &quot;quoted&quot; title\""))
    }

    @Test func headingAnchorSlugIsAttributeEscaped() {
        let options = HTMLRenderOptions(headingAnchors: true,
                                        slugStrategy: .custom { _ in "a\"b" })
        let html = HTMLRenderer(options: options).renderFragment(markdown: "# Title")
        #expect(html == "<h1 id=\"a&quot;b\">Title</h1>\n")
    }

    @Test func rawHTMLPassIsNotDoubleEscaped() {
        let source = "<div data-x=\"1 &amp; 2\">\n<b>kept</b>\n</div>\n"
        let html = HTMLRenderer().renderFragment(markdown: source)
        #expect(html == source)
    }
}
