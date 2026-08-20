//
//  RoundTripTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

@Suite struct RoundTripTests {

    private let source = """
    # Title

    Prose with *em*, **strong**, ~~del~~, `code`, and a [link](https://example.com).

    - item one
    - item two
      - nested

    > quoted

    ```swift
    let a = 1
    ```

    | a | b |
    | - | - |
    | 1 | 2 |
    """

    /// parse → MarkupFormatter → re-parse yields an equivalent tree (checked
    /// through the HTML projection, which covers every node we emit).
    @Test func markdownRoundTripIsEquivalent() {
        let document = parse(source)
        let reformatted = document.format()
        let reparsed = parse(reformatted)

        let renderer = HTMLRenderer()
        #expect(renderer.renderFragment(document) == renderer.renderFragment(reparsed))
    }

    @Test func renderingIsDeterministic() {
        let options = HTMLRenderOptions(headingAnchors: true)
        let document = parse(source)

        let first = HTMLRenderer(options: options).renderFragment(document)
        let second = HTMLRenderer(options: options).renderFragment(document)
        #expect(first == second)

        // Same renderer instance re-used: per-pass state must not leak
        // (slug deduplication counters reset each render).
        let renderer = HTMLRenderer(options: options)
        #expect(renderer.renderFragment(document) == renderer.renderFragment(document))
    }

    @Test func minimalDocumentWrap() {
        var document = HTMLDocument()
        document.title = "T & T"
        let full = document.compose(body: "<p>x</p>\n")
        #expect(full.hasPrefix("<!DOCTYPE html>"))
        #expect(full.contains("<title>T &amp; T</title>"))
        #expect(full.contains("<p>x</p>"))
    }
}
