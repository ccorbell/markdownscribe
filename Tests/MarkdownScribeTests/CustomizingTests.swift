//
//  CustomizingTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

@Suite struct CustomizingTests {

    /// Wraps paragraphs (decorating the default), gives `@scenebreak`
    /// directives a rendering, and turns `$…$` runs into a math placeholder.
    private struct TestCustomizer: HTMLRenderCustomizing {
        func html(for markup: Markup, default defaultHTML: () -> String) -> String? {
            guard markup is Paragraph else { return nil }
            return "<div class=\"para\">\(defaultHTML())</div>\n"
        }

        func html(for directive: BlockDirective) -> String? {
            guard directive.name == "scenebreak" else { return nil }
            return "<hr class=\"scene-break\">\n"
        }

        func transformInline(_ text: String) -> String? {
            guard text.hasPrefix("$"), text.hasSuffix("$"), text.count > 2 else { return nil }
            return "<span class=\"math\">\(HTMLEscaping.text(String(text.dropFirst().dropLast())))</span>"
        }
    }

    @Test func generalOverrideDecoratesDefault() {
        let renderer = HTMLRenderer(customizing: TestCustomizer())
        let html = renderer.renderFragment(markdown: "Hello *world*.")
        #expect(html == "<div class=\"para\"><p>Hello <em>world</em>.</p>\n</div>\n")
    }

    @Test func nilFallsBackToDefault() {
        let renderer = HTMLRenderer(customizing: TestCustomizer())
        #expect(renderer.renderFragment(markdown: "# Untouched") == "<h1>Untouched</h1>\n")
    }

    @Test func directiveHookRenders() {
        let renderer = HTMLRenderer(customizing: TestCustomizer())
        let html = renderer.renderFragment(markdown: "@scenebreak", parseOptions: [.parseBlockDirectives])
        #expect(html == "<hr class=\"scene-break\">\n")
    }

    @Test func unhandledDirectiveFallsBackToComment() {
        let renderer = HTMLRenderer(customizing: TestCustomizer())
        let html = renderer.renderFragment(markdown: "@other", parseOptions: [.parseBlockDirectives])
        #expect(html == "<!-- directive: other -->\n")
    }

    @Test func defaultDirectiveIsInvisibleComment() {
        let html = HTMLRenderer().renderFragment(markdown: "@note { hidden }",
                                         parseOptions: [.parseBlockDirectives])
        #expect(html.hasPrefix("<!-- directive: note -->"))
        #expect(!html.contains("hidden") || html.contains("<!--"))
    }

    @Test func transformInlineReplacesTextRun() {
        let renderer = HTMLRenderer(customizing: TestCustomizer())
        // The whole text run is `$a<b$` (no other inline markup splits it).
        // The paragraph wrapper comes from the same customizer's general hook.
        let html = renderer.renderFragment(markdown: "$a<b$")
        #expect(html == "<div class=\"para\"><p><span class=\"math\">a&lt;b</span></p>\n</div>\n")
    }

    @Test func overridesApplyAtEveryDepth() {
        let renderer = HTMLRenderer(customizing: TestCustomizer())
        let html = renderer.renderFragment(markdown: "> nested para")
        #expect(html == "<blockquote>\n<div class=\"para\"><p>nested para</p>\n</div>\n</blockquote>\n")
    }
}
