//
//  HTMLDocumentTests.swift
//  MarkdownScribeTests
//

import Testing
@testable import MarkdownScribe

@Suite struct HTMLDocumentTests {

    private let styledTemplate = """
    <!DOCTYPE html>
    <html>
    <head>
    <title>Kept Title</title>
    <meta name="author" content="${author}">
    </head>
    <body class="manuscript">
    <p>placeholder</p>
    </body>
    </html>
    """

    // MARK: Minimal wrapper

    @Test func minimalDocumentRendersStandalone() {
        let html = HTMLRenderer().render(markdown: "# Hello")
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("<meta charset=\"utf-8\">"))
        #expect(html.contains("<h1>Hello</h1>"))
        #expect(html.hasSuffix("</body>\n</html>"))
    }

    @Test func minimalTitleFromProperty() {
        var document = HTMLDocument()
        document.title = "A <B> & C"
        let html = document.compose(body: "x")
        #expect(html.contains("<title>A &lt;B&gt; &amp; C</title>"), "Title is escaped")
    }

    // MARK: Custom templates

    @Test func wholeBodyReplacementPreservesEverythingElse() throws {
        let document = try HTMLDocument(template: styledTemplate)
        let html = document.compose(body: "<h1>Real</h1>\n")
        #expect(html.contains("<h1>Real</h1>"))
        #expect(!html.contains("placeholder"))
        #expect(html.contains("<title>Kept Title</title>"))
        #expect(html.contains(#"<body class="manuscript">"#))
        #expect(html.hasSuffix("</body>\n</html>"))
    }

    @Test func bodyMarkerPreservesSurroundingBodyMarkup() throws {
        let template = "<html><body><main class=\"content\">\n${body}</main></body></html>"
        let document = try HTMLDocument(template: template)
        let html = document.compose(body: "<p>x</p>\n")
        #expect(html == "<html><body><main class=\"content\">\n<p>x</p>\n</main></body></html>")
    }

    @Test func caseInsensitiveTagsAndLastClosingBody() throws {
        let html = try HTMLDocument(template: "<HTML><BODY>old</BODY></HTML>").compose(body: "new")
        #expect(html.contains("new") && !html.contains("old"))

        let tricky = try HTMLDocument(template: "<body>first </body> mid</body><after/>")
        #expect(tricky.compose(body: "X") == "<body>\nX</body><after/>")
    }

    @Test func invalidTemplatesThrow() {
        #expect(throws: HTMLDocument.TemplateError.self) {
            try HTMLDocument(template: "<html><div>no body</div></html>")
        }
        #expect(throws: HTMLDocument.TemplateError.self) {
            try HTMLDocument(template: "</body>backwards<body>")
        }
    }

    // MARK: Titles and styles

    @Test func titleReplacesExistingAndInsertsWhenMissing() throws {
        var document = try HTMLDocument(template: styledTemplate)
        document.title = "New Title"
        #expect(document.compose(body: "x").contains("<title>New Title</title>"))

        var headOnly = try HTMLDocument(template: "<html><head></head><body></body></html>")
        headOnly.title = "Inserted"
        #expect(headOnly.compose(body: "x").contains("<title>Inserted</title>\n</head>"))

        var headless = try HTMLDocument(template: "<body></body>")
        headless.title = "Nowhere"
        #expect(!headless.compose(body: "x").contains("<title>"), "No head → no insertion")
    }

    @Test func stylesInjectBeforeHeadClose() throws {
        var document = try HTMLDocument(template: styledTemplate)
        document.styles = ["p { color: red; }", "em { color: blue; }"]
        let html = document.compose(body: "x")
        #expect(html.contains("<style>\np { color: red; }\n</style>\n<style>\nem { color: blue; }\n</style>\n</head>"))
    }

    @Test func stylesFallBackIntoBodyForHeadlessTemplate() throws {
        var document = try HTMLDocument(template: "<body>${body}</body>")
        document.styles = ["p { margin: 0; }"]
        let html = document.compose(body: "<p>x</p>")
        #expect(html == "<body>\n<style>\np { margin: 0; }\n</style>\n<p>x</p></body>")
    }

    // MARK: Head links

    @Test func headLinksGoBeforeStyles() throws {
        var document = HTMLDocument()
        document.headLinks = [#"<link rel="stylesheet" href="a.css">"#]
        document.styles = ["p { margin: 0; }"]
        let html = document.compose(body: "")
        let link = try #require(html.range(of: "<link"))
        let style = try #require(html.range(of: "<style>"))
        #expect(link.lowerBound < style.lowerBound,
                "An embedded <style> must beat a linked sheet")
    }

    /// Both groups fall back to the same insertion point here, so the fallback
    /// path is exactly where an order inversion would hide.
    @Test func headLinksKeepTheirOrderInAHeadlessTemplate() throws {
        var document = try HTMLDocument(template: "<body>${body}</body>")
        document.headLinks = [#"<link rel="stylesheet" href="a.css">"#]
        document.styles = ["p { margin: 0; }"]
        let html = document.compose(body: "<p>x</p>")
        let link = try #require(html.range(of: "<link"))
        let style = try #require(html.range(of: "<style>"))
        #expect(link.lowerBound < style.lowerBound)
    }

    @Test func headLinksAreWrittenThroughVerbatim() {
        var document = HTMLDocument()
        document.headLinks = [#"<link rel="preconnect" href="https://x/?a=1&b=2">"#]
        #expect(document.compose(body: "").contains(#"href="https://x/?a=1&b=2""#),
                "A link is markup; the caller owns its escaping")
    }

    @Test func noHeadLinksMeansNoChange() {
        #expect(!HTMLDocument().compose(body: "").contains("<link"))
    }

    // MARK: Variables in the wrapper

    @Test func variablesSubstituteInHeadNotInFragment() throws {
        let document = try HTMLDocument(template: styledTemplate)
        let html = document.compose(body: "<p>literal ${author}</p>",
                                    variables: ["author": "C. Corbell"])
        #expect(html.contains(#"<meta name="author" content="C. Corbell">"#))
        #expect(html.contains("literal ${author}"),
                "The fragment is inserted last and never variable-scanned")
    }

    @Test func bodyIsAReservedVariableName() throws {
        let document = try HTMLDocument(template: "<body>${body}</body>")
        #expect(document.compose(body: "real", variables: ["body": "hijack"])
                == "<body>real</body>")
    }

    // MARK: Full pipeline via render(markdown:in:)

    @Test func frontmatterFlowsIntoWrapperTitleAndVariables() throws {
        let source = """
        ---
        title: Field Notes
        author: C. Corbell
        ---
        Body text.
        """
        let html = HTMLRenderer().render(markdown: source,
                                         in: try HTMLDocument(template: styledTemplate))
        #expect(html.contains("<title>Kept Title</title>"),
                "An authored template title beats the frontmatter fallback")
        #expect(html.contains(#"<meta name="author" content="C. Corbell">"#))
        #expect(html.contains("<p>Body text.</p>"))

        let minimal = HTMLRenderer().render(markdown: source)
        #expect(minimal.contains("<title>Field Notes</title>"),
                "Frontmatter title fills the minimal wrapper's empty <title>")

        let substituted = try HTMLDocument(
            template: "<html><head><title>${title} — Preview</title></head><body></body></html>")
        #expect(HTMLRenderer().render(markdown: source, in: substituted)
                .contains("<title>Field Notes — Preview</title>"),
                "A ${title}-built template title is authored, not clobbered")
    }

    @Test func explicitDocumentTitleBeatsFrontmatter() throws {
        var document = HTMLDocument()
        document.title = "Explicit"
        let html = HTMLRenderer().render(markdown: "---\ntitle: From Doc\n---\nx", in: document)
        #expect(html.contains("<title>Explicit</title>"))
    }
}
