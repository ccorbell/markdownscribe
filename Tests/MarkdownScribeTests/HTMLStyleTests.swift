//
//  HTMLStyleTests.swift
//  MarkdownScribe
//

import Foundation
import Testing
@testable import MarkdownScribe

@Suite("HTML default stylesheet")
struct HTMLDefaultStyleTests {

    /// Guards the packaging: `Bundle.module` resolving but finding no resource
    /// would otherwise show up only as a mysteriously unstyled page.
    @Test func defaultStylesheetResourceIsBundled() {
        #expect(HTMLStyle.defaultStylesheetIsAvailable,
                "HTMLDefaultStyle.css did not make it into the resource bundle")
    }

    /// The rules the Markdown extensions depend on. Losing any of these makes
    /// a scene break render as nothing and verse render as a run-on paragraph
    /// — visible to a reader, invisible to every other test here.
    @Test func defaultStylesheetCarriesTheExtensionRules() {
        let css = HTMLStyle.defaultStylesheet
        #expect(css.contains("hr.scene-break"))
        #expect(css.contains(#"content: "\2042""#), "The asterism")
        #expect(css.contains(".verse-line"))
        #expect(css.contains("pre.plain-text-document"))
    }

    /// The page's ink and ground are the caller's choice, so the sheet must not
    /// bake in the system's. `CanvasText` here would give a dark page pale
    /// rules it never asked for.
    @Test func defaultStylesheetUsesNoSystemColorKeywords() {
        let css = Self.strippingComments(HTMLStyle.defaultStylesheet)
        #expect(!css.contains("CanvasText"))
        #expect(!css.contains("Canvas"))
        #expect(!css.contains("color-scheme"))
    }

    /// The declarations only — the file's own prose explains *why* it avoids
    /// these keywords, and naming them there must not read as using them.
    private static func strippingComments(_ css: String) -> String {
        var result = ""
        var rest = Substring(css)
        while let open = rest.range(of: "/*") {
            result += rest[..<open.lowerBound]
            guard let close = rest.range(of: "*/", range: open.upperBound..<rest.endIndex) else {
                return result
            }
            rest = rest[close.upperBound...]
        }
        return result + rest
    }
}

@Suite("HTML style emission")
struct HTMLStyleEmissionTests {

    /// Bare defaults still contribute the base sheet — and nothing else, so a
    /// caller who sets no options gets readable output with no opinions layered
    /// on top of it.
    @Test func defaultStyleEmitsOnlyTheLayeredBaseSheet() {
        let blocks = HTMLStyle().styleBlocks()
        #expect(blocks.count == 1)
        #expect(blocks[0].hasPrefix("@layer \(HTMLStyle.layerName) {"))
        #expect(HTMLStyle().headLinks().isEmpty)
    }

    @Test func defaultSheetCanBeTurnedOff() {
        let style = HTMLStyle(usesDefaultStylesheet: false)
        #expect(style.styleBlocks().isEmpty)
    }

    /// The whole point of the layer: a caller's rules are unlayered and so beat
    /// ours regardless of which came first in the head.
    @Test func generatedAndCustomCSSAreUnlayeredAndOrderedAfterTheBase() {
        let style = HTMLStyle(bodyFont: .family("Georgia, serif"),
                              customCSS: "p { text-indent: 1em; }")
        let blocks = style.styleBlocks()
        #expect(blocks.count == 3)
        #expect(blocks[0].contains("@layer"))
        #expect(!blocks[1].contains("@layer"))
        #expect(blocks[2] == "p { text-indent: 1em; }")
    }

    @Test func blankCustomCSSContributesNoBlock() {
        #expect(HTMLStyle(customCSS: "   \n  ").styleBlocks().count == 1)
    }

    @Test func bodyChoicesLandInOneRule() {
        let style = HTMLStyle(bodyFont: .family("Georgia, serif"),
                              bodyPixelSize: 18,
                              bodyMargin: "0.5in auto",
                              backgroundColor: "#ffffff",
                              textColor: "#000000",
                              usesDefaultStylesheet: false)
        let css = style.styleBlocks().joined()
        #expect(css.contains("font-family: Georgia, serif;"))
        #expect(css.contains("font-size: 18px;"))
        #expect(css.contains("margin: 0.5in auto;"))
        #expect(css.contains("background: #ffffff;"))
        #expect(css.contains("color: #000000;"))
        #expect(css.contains("h1, h2, h3, h4, h5, h6 {"), "Headings follow the body face")
    }

    @Test func monospaceChoiceGovernsTheCodeElements() {
        let style = HTMLStyle(monospaceFont: .family(#""Courier New", monospace"#),
                              monospacePixelSize: 14,
                              usesDefaultStylesheet: false)
        let css = style.styleBlocks().joined()
        #expect(css.contains(HTMLStyle.monospaceSelector))
        #expect(css.contains("font-size: 14px;"))
        #expect(css.contains("pre code { font-size: 1em; }"),
                "The size lands once on the pre rather than compounding")
        #expect(!css.contains("body {"), "The body face is independent and was not set")
    }

    @Test func halfSizesKeepTheirDecimal() {
        let style = HTMLStyle(bodyPixelSize: 17.5, usesDefaultStylesheet: false)
        #expect(style.styleBlocks().joined().contains("font-size: 17.5px;"))
    }

    // MARK: Font sources

    @Test func linkedFontEmitsALinkAndQuotesTheFamily() {
        let style = HTMLStyle(bodyFont: .link(url: "https://fonts.example/css?family=Roboto",
                                              family: "Roboto"),
                              usesDefaultStylesheet: false)
        #expect(style.headLinks() == [
            #"<link rel="stylesheet" href="https://fonts.example/css?family=Roboto">"#
        ])
        #expect(style.styleBlocks().joined().contains(#"font-family: "Roboto","#))
    }

    @Test func oneServiceSupplyingBothRolesIsLinkedOnce() {
        let url = "https://fonts.example/css?family=Roboto"
        let style = HTMLStyle(bodyFont: .link(url: url, family: "Roboto"),
                              monospaceFont: .link(url: url, family: "Roboto Mono"))
        #expect(style.headLinks().count == 1)
    }

    @Test func linkURLIsAttributeEscaped() {
        let style = HTMLStyle(bodyFont: .link(url: #"https://x/?a=1&b="2""#, family: "F"))
        let link = style.headLinks()[0]
        #expect(link.contains("&amp;"))
        #expect(link.contains("&quot;"))
    }

    @Test func embeddedFacesBecomeFontFaceBlocks() {
        let style = HTMLStyle(bodyFont: .embedded(family: "Newsreader", faces: [
            HTMLStyle.EmbeddedFace(weight: 400, dataURI: "data:font/ttf;base64,AAAA"),
            HTMLStyle.EmbeddedFace(weight: 700, isItalic: true,
                                   dataURI: "data:font/ttf;base64,BBBB")
        ]), usesDefaultStylesheet: false)
        let css = style.styleBlocks().joined()
        #expect(css.contains(#"@font-face { font-family: "Newsreader";"#))
        #expect(css.contains("font-weight: 400;"))
        #expect(css.contains("font-style: italic;"))
        #expect(css.contains(#"format("truetype")"#))
        #expect(style.headLinks().isEmpty, "Embedded faces need no network")
    }

    /// Nothing stops one family serving both roles; re-encoding the same bytes
    /// into the document twice would be pure weight.
    @Test func oneFamilyInBothRolesIsEmbeddedOnce() {
        let faces = [HTMLStyle.EmbeddedFace(dataURI: "data:font/ttf;base64,AAAA")]
        let style = HTMLStyle(bodyFont: .embedded(family: "Courier Prime", faces: faces),
                              monospaceFont: .embedded(family: "Courier Prime", faces: faces),
                              usesDefaultStylesheet: false)
        let css = style.styleBlocks().joined()
        #expect(css.components(separatedBy: "@font-face").count - 1 == 1)
    }

    @Test func unsetFontsSayNothing() {
        let style = HTMLStyle(bodyPixelSize: nil, usesDefaultStylesheet: false)
        #expect(style.styleBlocks().isEmpty)
    }

    @Test func aVerbatimFamilyListIsNotRequoted() {
        let style = HTMLStyle(bodyFont: .family(#""Courier New", monospace"#),
                              usesDefaultStylesheet: false)
        #expect(style.styleBlocks().joined().contains(#"font-family: "Courier New", monospace;"#))
    }

    /// Nothing after a CSS generic family is ever reached, so appending our
    /// fallback to a stack that already ends in one would only produce
    /// `Georgia, serif, ui-serif, Georgia, serif`.
    @Test func aStackEndingInAGenericGetsNoFallbackTail() {
        let style = HTMLStyle(bodyFont: .family("Georgia, serif"),
                              usesDefaultStylesheet: false)
        #expect(style.styleBlocks().joined().contains("font-family: Georgia, serif;"))
    }

    /// …but a bare family name still gets one, or an unresolved face would drop
    /// to the UA's default rather than to the look the stylesheet intends.
    @Test func aBareFamilyKeepsItsFallbackTail() {
        let style = HTMLStyle(bodyFont: .family("Iowan Old Style"),
                              usesDefaultStylesheet: false)
        #expect(style.styleBlocks().joined()
            .contains("font-family: Iowan Old Style, ui-serif, Georgia, serif;"))
    }

    // MARK: External stylesheet

    /// "Use an external stylesheet" means the writer owns the appearance
    /// completely; half a generated sheet fighting theirs is the worst of both.
    @Test func externalStylesheetSuppressesEverythingElse() {
        let style = HTMLStyle(bodyFont: .family("Georgia"),
                              backgroundColor: "#fff",
                              customCSS: "p { color: red; }",
                              externalStylesheet: "style.css")
        #expect(style.styleBlocks().isEmpty)
        #expect(style.headLinks() == [#"<link rel="stylesheet" href="style.css">"#])
    }
}

@Suite("HTML style applied to a document")
struct HTMLStyleDocumentTests {

    @Test func applyingPutsLinksBeforeStylesInTheHead() {
        let style = HTMLStyle(bodyFont: .link(url: "https://fonts.example/f", family: "F"))
        let html = HTMLDocument().applying(style).compose(body: "<p>x</p>\n")
        let link = try! #require(html.range(of: "<link"))
        let styleTag = try! #require(html.range(of: "<style>"))
        #expect(link.lowerBound < styleTag.lowerBound,
                "An embedded <style> must win over a linked sheet")
        #expect(html.range(of: "</head>")!.lowerBound > styleTag.lowerBound)
    }

    @Test func applyingKeepsWhatTheDocumentAlreadyCarried() {
        var document = HTMLDocument()
        document.styles = ["/* template */"]
        let composed = document.applying(HTMLStyle()).compose(body: "")
        #expect(composed.contains("/* template */"))
        #expect(composed.contains("@layer \(HTMLStyle.layerName)"))
        #expect(composed.range(of: "/* template */")!.lowerBound
                < composed.range(of: "@layer")!.lowerBound,
                "The style is appended, so it wins over what was already there")
    }
}

// MARK: - Math

@Suite("HTML style: math font")
struct HTMLStyleMathFontTests {

    private func css(_ style: HTMLStyle) -> String {
        style.styleBlocks().joined(separator: "\n")
    }

    /// `unset` is not "the default face" — it is *say nothing*, leaving
    /// WebKit's MathML fallback in place, which is correct everywhere this
    /// package runs. Emitting a text stack here would produce mathematics set
    /// in a font that cannot draw a radical.
    @Test func unsetEmitsNoMathRule() {
        #expect(!css(HTMLStyle()).contains("math {"))
    }

    @Test func familyEmitsAMathRule() {
        let style = HTMLStyle(mathFont: .family("\"STIX Two Math\", math"))
        #expect(css(style).contains("math { font-family: \"STIX Two Math\", math; }"))
    }

    /// The only form that survives a `loadHTMLString` web view — which is every
    /// PDF export — because such a view is granted no file or network access.
    @Test func embeddedMathFaceEmitsAFontFace() {
        let face = HTMLStyle.EmbeddedFace(weight: 400, isItalic: false,
                                          dataURI: "data:font/woff2;base64,AAA",
                                          format: "woff2")
        let style = HTMLStyle(mathFont: .embedded(family: "STIX Two Math", faces: [face]))
        let out = css(style)
        #expect(out.contains("@font-face"))
        #expect(out.contains("STIX Two Math"))
        #expect(out.contains("math { font-family:"))
    }

    @Test func linkedMathFaceContributesAHeadLink() {
        let style = HTMLStyle(mathFont: .link(url: "https://example.test/math.css",
                                              family: "Example Math"))
        #expect(style.headLinks().contains { $0.contains("https://example.test/math.css") })
    }

    /// The three roles are independent: choosing a math face must not disturb
    /// the body or code faces, which is the whole point of separate roles.
    @Test func mathFaceDoesNotDisturbTheOtherRoles() {
        let style = HTMLStyle(mathFont: .family("Example Math"))
        let out = css(style)
        #expect(!out.contains("body { font-family"))
        #expect(!out.contains(HTMLStyle.monospaceSelector + " {"))
    }
}
