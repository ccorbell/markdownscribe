//
//  PDFLinkRenderingTests.swift
//  MarkdownScribe
//
//  PDF links against real WebKit layout: what the link script reports, and
//  what reaches the finished file.
//

#if canImport(WebKit)

import CoreGraphics
import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF link measurement", .serialized, .enabled(if: WebKitTestSupport.isAvailable))
struct PDFLinkMeasurementTests {

    private func measure(_ body: String, width: Double = 468) throws -> PDFLinks.Measured {
        try MeasurementHarness.measureLinks(html: MeasurementHarness.page(body), width: width)
    }

    /// Absolutely positioned so the expected coordinates are exact.
    private let positionedTarget = """
    <h2 id="target" style="position: absolute; left: 30px; top: 700px; margin: 0">Target</h2>
    """

    @Test func fragmentLinkReportsItsLineBoxAndItsTarget() throws {
        let result = try measure("<p><a href=\"#target\">go there</a></p>\(positionedTarget)")

        let link = try #require(result.links.first)
        #expect(result.links.count == 1)
        #expect(link.target == .anchor("target"))
        #expect(link.rects.count == 1)
        #expect(try #require(link.rects.first).width > 10)
        #expect(result.anchors == ["target": CGPoint(x: 30, y: 700)])
    }

    @Test func wrappedLinkReportsOneRectPerLine() throws {
        let words = Array(repeating: "wrapping", count: 12).joined(separator: " ")
        let result = try measure("<p><a href=\"https://example.com/\">\(words)</a></p>", width: 150)

        let link = try #require(result.links.first)
        #expect(link.target == .url(URL(string: "https://example.com/")!))
        #expect(link.rects.count > 2, "each line should be its own rect; got \(link.rects)")
        let tops = link.rects.map(\.minY)
        #expect(Set(tops).count == tops.count, "one rect per line, not per fragment")
    }

    /// Heading slugs may be non-ASCII, and a browser percent-decodes the
    /// fragment before looking it up.
    @Test func percentEncodedFragmentFindsItsTarget() throws {
        let result = try measure("""
        <p><a href="#caf%C3%A9">go</a></p><h2 id="café">Café</h2>
        """)
        #expect(result.links.map(\.target) == [.anchor("café")])
        #expect(result.anchors["café"] != nil)
    }

    @Test func namedAnchorIsATarget() throws {
        let result = try measure("""
        <p><a href="#fn1">1</a></p><p><a name="fn1"></a>The note.</p>
        """)
        #expect(result.links.map(\.target) == [.anchor("fn1")])
    }

    @Test func linksWithNothingToGoToAreDropped() throws {
        let result = try measure("""
        <p><a href="#nowhere">missing</a></p>
        <p><a href="#hidden">hidden target</a></p><h2 id="hidden" style="display: none">x</h2>
        <p><a href="#">bare hash</a></p>
        <p><a href="chapter-2.md">relative</a></p>
        <p><a href="javascript:void(0)">script</a></p>
        <p style="visibility: hidden"><a href="https://example.com/hidden">invisible</a></p>
        <p><a href="https://example.com/kept">kept</a></p>
        """)
        #expect(result.links.map(\.target) == [.url(URL(string: "https://example.com/kept")!)])
        #expect(result.anchors.isEmpty)
    }

    @Test func manyLinksToOneTargetShareOneAnchor() throws {
        let result = try measure("""
        <p><a href="#target">one</a> and <a href="#target">two</a></p>\(positionedTarget)
        """)
        #expect(result.links.count == 2)
        #expect(result.anchors.count == 1)
    }
}

@Suite("PDF link rendering", .serialized, .enabled(if: WebKitTestSupport.isAvailable))
struct PDFLinkRenderingTests {

    private let setup = PDFPageSetup(margins: .uniform(pt: 72))

    private func render(_ markdown: String) throws -> Data {
        let html = HTMLRenderer(options: HTMLRenderOptions(headingAnchors: true))
            .render(markdown: markdown, in: HTMLDocument())
        return try WebKitPDFRenderer().renderPDF(html: html, pageSetup: setup, furniture: .none)
    }

    private func filler(_ count: Int) -> String {
        (1...count).map { index in
            "Filler paragraph \(index), long enough to wrap onto a second line of "
                + "running text so that the document spans several pages.\n\n"
        }.joined()
    }

    /// The defect as reported: a table of contents of links to heading slugs,
    /// which a browser follows and the PDF left as plain text.
    @Test func tableOfContentsLinksLandOnTheirHeadings() throws {
        let markdown = """
        # Document

        - [Zanzibar Section](#zanzibar-section)
        - [Quixotic Section](#quixotic-section)

        \(filler(40))
        ## Zanzibar Section

        \(filler(40))
        ## Quixotic Section

        The end.
        """
        let data = try render(markdown)

        let pages = PDFLinkExtraction.annotations(of: data)
        let toc = try #require(pages.first)
        try #require(toc.count == 2)
        for page in pages.dropFirst() { #expect(page.isEmpty) }

        // Annotations are written in link order. The heading's page is checked
        // by its text, but only as "this page has it": the extractor also reads
        // glyphs a slice clips away, so a heading near a page boundary can
        // appear in the text of the neighboring page too.
        let texts = PDFTextExtraction.pageTexts(of: data)
        let zanzibarPage = try #require(toc[0].destinationPage)
        let quixoticPage = try #require(toc[1].destinationPage)
        #expect(zanzibarPage > 1 && quixoticPage > zanzibarPage,
                "the fixture puts each heading on a later page")
        #expect(texts[zanzibarPage - 1].contains("Zanzibar"))
        #expect(texts[quixoticPage - 1].contains("Quixotic"))

        for annotation in toc {
            // The link sits over its own text…
            #expect(PDFPageRaster.hasMarks(in: annotation.rect, onPage: 1, of: data))

            // …and the destination is the top of the heading: its glyphs just
            // below the point, the heading's top margin (or the page margin)
            // just above it.
            let page = try #require(annotation.destinationPage)
            let point = try #require(annotation.destinationPoint)
            #expect(Double(point.x) == 72)
            let below = CGRect(x: 72, y: point.y - 14, width: setup.contentWidthPt, height: 12)
            let above = CGRect(x: 72, y: point.y + 2, width: setup.contentWidthPt, height: 8)
            #expect(PDFPageRaster.hasMarks(in: below, onPage: page, of: data),
                    "no heading ink just below the destination on page \(page)")
            #expect(!PDFPageRaster.hasMarks(in: above, onPage: page, of: data),
                    "ink just above the destination on page \(page) — it is not the heading's top")
        }
    }

    @Test func externalLinksBecomeURIAnnotationsAndRelativeOnesDoNot() throws {
        let data = try render("""
        See [the site](https://example.com/page) and [the next chapter](chapter-2.md).

        \(filler(60))
        Also [write in](mailto:someone@example.com).
        """)

        let pages = PDFLinkExtraction.annotations(of: data)
        try #require(pages.count > 1)
        #expect(pages.first?.map(\.uri) == ["https://example.com/page"])
        #expect(pages.last?.map(\.uri) == ["mailto:someone@example.com"])
        for (index, page) in pages.enumerated() {
            for annotation in page {
                #expect(annotation.destinationPage == nil)
                #expect(PDFPageRaster.hasMarks(in: annotation.rect, onPage: index + 1, of: data))
            }
        }
    }

    @Test func aDocumentWithoutLinksHasNoAnnotations() throws {
        let data = try render("# Plain\n\n\(filler(5))")
        let counts = PDFLinkExtraction.annotations(of: data).map(\.count)
        #expect(!counts.isEmpty && counts.allSatisfy { $0 == 0 })
    }
}

#endif
