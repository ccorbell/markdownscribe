//
//  WebKitPDFRendererTests.swift
//  MarkdownScribe
//

#if canImport(WebKit)

import CoreGraphics
import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF head injection")
struct PDFHeadInjectionTests {

    private let setup = PDFPageSetup()

    private func prepare(_ html: String,
                         documentInfo: PDFDocumentInfo = PDFDocumentInfo(),
                         style: PDFStyle = PDFStyle()) -> String {
        WebKitPDFRenderer.preparingHead(of: html, pageSetup: setup,
                                        documentInfo: documentInfo, style: style)
    }

    /// A template with one ordinary rule, which must beat our defaults.
    private let templated = """
    <html><head><title>T</title><style>body { color: red }</style></head>\
    <body>x</body></html>
    """

    @Test func pageCSSGoesLastInTheHead() throws {
        let result = prepare(templated)
        let templateStyle = try #require(result.range(of: "color: red"))
        let pageRule = try #require(result.range(of: "@page"))
        let headClose = try #require(result.range(of: "</head>"))
        #expect(templateStyle.upperBound < pageRule.lowerBound,
                "Our geometry must win on source order")
        #expect(pageRule.upperBound < headClose.lowerBound, "…while staying inside the head")
    }

    /// The whole point of §1: our typography goes in a cascade layer *before*
    /// the template's CSS, so the template wins without knowing we exist.
    @Test func defaultStylesheetGoesFirstAndIsLayered() throws {
        let result = prepare(templated)
        let layer = try #require(result.range(of: "@layer \(PDFStyle.layerName)"))
        let headOpen = try #require(result.range(of: "<head>"))
        let templateStyle = try #require(result.range(of: "color: red"))

        #expect(headOpen.upperBound <= layer.lowerBound, "Inside the head…")
        #expect(layer.upperBound < templateStyle.lowerBound,
                "…and ahead of the template, so the template's unlayered CSS wins")
    }

    @Test func geometryIsNotLayered() throws {
        // If the reset or @page were swept into the layer, a template's stray
        // `body { margin: 2em }` would silently break the slicing arithmetic.
        let result = prepare(templated)
        let layerBlockEnd = try #require(result.range(of: "</style>"))
        let reset = try #require(result.range(of: "html, body { margin: 0; }"))
        #expect(layerBlockEnd.upperBound < reset.lowerBound,
                "The reset must live outside the cascade layer's <style> block")
    }

    @Test func defaultStylesheetCarriesTheBodySize() {
        let result = prepare(templated, style: PDFStyle(bodyPointSize: 12.5))
        #expect(result.contains("--ms-body-size: 12.5pt"))
    }

    @Test func defaultsCanBeTurnedOffEntirely() {
        let result = prepare(templated, style: PDFStyle(usesDefaultStylesheet: false))
        #expect(!result.contains("@layer"))
        #expect(result.contains("@page"), "Geometry is not optional, though")
    }

    @Test func metasAccompanyThePageCSS() {
        let info = PDFDocumentInfo(author: "C. Corbell", keywords: "a, b")
        let result = prepare("<html><head></head><body></body></html>", documentInfo: info)
        #expect(result.contains(#"<meta name="author" content="C. Corbell">"#))
        #expect(result.contains(#"<meta name="keywords" content="a, b">"#))
        #expect(result.contains("@page"))
    }

    @Test func headlessTemplateFallsBackToTheBody() throws {
        let result = prepare("<html><body>x</body></html>")
        #expect(result.contains("@page"))
        let bodyOpen = try #require(result.range(of: "<body>"))
        let pageRule = try #require(result.range(of: "@page"))
        #expect(bodyOpen.upperBound <= pageRule.lowerBound)
    }

    @Test func fragmentWithNoStructureStillGetsBothBlocks() throws {
        let result = prepare("<p>bare</p>")
        #expect(result.contains("<p>bare</p>"))
        let layer = try #require(result.range(of: "@layer"))
        let pageRule = try #require(result.range(of: "@page"))
        #expect(layer.upperBound < pageRule.lowerBound,
                "Even with nowhere to anchor, defaults precede geometry")
    }
}

@Suite("PDF default stylesheet")
struct PDFStyleTests {

    /// Guards the packaging: `Bundle.module` resolving but finding no resource
    /// would otherwise show up only as a mysteriously unstyled PDF.
    @Test func defaultStylesheetResourceIsBundled() {
        #expect(PDFStyle.defaultStylesheetIsAvailable,
                "PDFDefaultStyle.css did not make it into the resource bundle")
        #expect(PDFStyle.defaultStylesheet.contains("--ms-body-size"))
    }

    @Test func defaultBodySizeIsPrintAppropriate() {
        let size = PDFStyle().bodyPointSize
        #expect(size >= 10 && size <= 12, "Print convention, not WebKit's 16px screen default")
    }

    @Test(arguments: [("11pt", 11.0), ("12", 12.0), ("10.5pt", 10.5)])
    func parsesFontSize(_ raw: String, _ expected: Double) {
        #expect(PDFStyle.parseBodySize(raw) == expected)
    }

    /// A 0pt or 500pt body is a mistake, not a preference, and honoring it
    /// silently wastes the author's time.
    @Test(arguments: ["0", "0pt", "500pt", "-3", "large", ""])
    func rejectsNonsenseFontSize(_ raw: String) {
        #expect(PDFStyle.parseBodySize(raw) == nil)
    }
}

/// WebKit needs a windowing session; the smoke test skips rather than flakes
/// where it hasn't got one.
enum WebKitTestSupport {
    static var isAvailable: Bool {
        #if os(macOS)
        ProcessInfo.processInfo.environment["MARKDOWNSCRIBE_SKIP_WEBKIT_TESTS"] == nil
        #else
        false
        #endif
    }
}

@Suite("WebKit PDF rendering smoke test", .enabled(if: WebKitTestSupport.isAvailable))
struct WebKitPDFSmokeTest {

    @Test func rendersMarkdownToPDFBytes() throws {
        let html = HTMLRenderer().render(markdown: "# Title\n\nA paragraph.", in: HTMLDocument())
        let data = try WebKitPDFRenderer().renderPDF(html: html, pageSetup: PDFPageSetup())

        #expect(!data.isEmpty)
        #expect(data.starts(with: Array("%PDF-".utf8)), "Should carry the PDF magic bytes")
    }

    @Test func emitsPageSizedPages() throws {
        let markdown = (1...200).map { "Paragraph number \($0)." }.joined(separator: "\n\n")
        let html = HTMLRenderer().render(markdown: markdown, in: HTMLDocument())
        let data = try WebKitPDFRenderer().renderPDF(html: html, pageSetup: PDFPageSetup())

        let document = try #require(openPDF(data))
        #expect(document.numberOfPages > 1, "Long documents must actually paginate")
        for index in 1...document.numberOfPages {
            let box = try #require(document.page(at: index)).getBoxRect(.mediaBox)
            #expect(box.width == 612)
            #expect(box.height == 792, "Every page is full US Letter, including the last")
        }
    }

    @Test func pageSizeFollowsTheSetup() throws {
        let html = HTMLRenderer().render(markdown: "Short.", in: HTMLDocument())
        let data = try WebKitPDFRenderer().renderPDF(html: html,
                                                     pageSetup: PDFPageSetup(pageSize: .a4))
        let document = try #require(openPDF(data))
        let box = try #require(document.page(at: 1)).getBoxRect(.mediaBox)
        #expect(box.width == 595)
        #expect(box.height == 842)
    }

    /// The acceptance criterion for §1, checked against WebKit rather than
    /// against our own string order: a template's ordinary CSS must beat our
    /// layered defaults. Page count is the observable — if the template's much
    /// larger type applies, the same text needs materially more pages.
    @Test func templateCSSOverridesTheLayeredDefaults() throws {
        let markdown = (1...120).map { "Paragraph number \($0)." }.joined(separator: "\n\n")

        let plain = HTMLRenderer().render(markdown: markdown, in: HTMLDocument())
        let defaultPages = try pageCount(of:
            WebKitPDFRenderer().renderPDF(html: plain, pageSetup: PDFPageSetup()))

        // An unlayered rule in the template's own <style>.
        var loud = HTMLDocument()
        loud.styles = ["body { font-size: 28pt; }"]
        let loudHTML = HTMLRenderer().render(markdown: markdown, in: loud)
        let loudPages = try pageCount(of:
            WebKitPDFRenderer().renderPDF(html: loudHTML, pageSetup: PDFPageSetup()))

        #expect(loudPages > defaultPages,
                "The template's 28pt must win over the layered default \(loudPages) vs \(defaultPages)")
    }

    /// The other half: with no template opinion, our default must actually be
    /// applied — not silently absent — so the page count tracks `bodyPointSize`.
    @Test func bodyPointSizeChangesThePageCount() throws {
        let markdown = (1...120).map { "Paragraph number \($0)." }.joined(separator: "\n\n")
        let html = HTMLRenderer().render(markdown: markdown, in: HTMLDocument())

        let small = try pageCount(of: WebKitPDFRenderer().renderPDF(
            html: html, pageSetup: PDFPageSetup(), style: PDFStyle(bodyPointSize: 9)))
        let large = try pageCount(of: WebKitPDFRenderer().renderPDF(
            html: html, pageSetup: PDFPageSetup(), style: PDFStyle(bodyPointSize: 18)))

        #expect(large > small, "\(large) pages at 18pt vs \(small) at 9pt")
    }

    /// The extractor emits operator-derived spacing, so trailing whitespace
    /// is an artifact of extraction rather than of the page.
    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pageCount(of data: Data) throws -> Int {
        try #require(openPDF(data)).numberOfPages
    }

    @Test func populatesTheDocumentInfoDictionary() throws {
        let html = HTMLRenderer().render(markdown: "Body.", in: HTMLDocument())
        let info = PDFDocumentInfo(title: "A Title", author: "An Author",
                                   subject: "A Subject", keywords: "one, two")
        let data = try WebKitPDFRenderer().renderPDF(html: html,
                                                     pageSetup: PDFPageSetup(),
                                                     documentInfo: info)
        let document = try #require(openPDF(data))
        #expect(entry("Title", in: document) == "A Title")
        #expect(entry("Author", in: document) == "An Author")
        #expect(entry("Subject", in: document) == "A Subject")
        #expect(entry("Keywords", in: document) == "one, two")
    }

    @Test func omitsAbsentInfoFieldsRatherThanWritingThemBlank() throws {
        let html = HTMLRenderer().render(markdown: "Body.", in: HTMLDocument())
        let data = try WebKitPDFRenderer().renderPDF(html: html, pageSetup: PDFPageSetup(),
                                                     documentInfo: PDFDocumentInfo(title: "Only"))
        let document = try #require(openPDF(data))
        #expect(entry("Title", in: document) == "Only")
        #expect(entry("Author", in: document) == nil)
    }

    // MARK: - Async entry point

    /// The contract that matters when adding a second entry point: it must not
    /// be a second *implementation*. Same input, same bytes.
    @Test func asyncAndSyncProduceIdenticalOutput() async throws {
        let markdown = (1...80).map { "Paragraph number \($0)." }.joined(separator: "\n\n")
        let html = HTMLRenderer().render(markdown: markdown, in: HTMLDocument())
        let info = PDFDocumentInfo(title: "Same", author: "Both")

        // The synchronous call goes through a non-async helper deliberately:
        // in an async context the compiler prefers the async overload, so
        // there is no way to reach the sync one from here directly. That
        // preference is the point of the overload — async-context callers get
        // the non-blocking form for free — but it does mean this comparison
        // needs a non-async vantage point.
        let synchronous = try Self.renderSynchronously(html: html, documentInfo: info)
        let asynchronous = try await WebKitPDFRenderer()
            .renderPDF(html: html, pageSetup: PDFPageSetup(), documentInfo: info)

        // The PDF's own CreationDate differs run to run, so compare what the
        // renderer is actually responsible for rather than the raw bytes.
        #expect(try pageCount(of: asynchronous) == pageCount(of: synchronous))
        #expect(PDFTextExtraction.text(of: asynchronous)
                == PDFTextExtraction.text(of: synchronous))
    }

    @MainActor
    @Test func asyncRendersFromTheMainActor() async throws {
        // The synchronous form would spin the run loop here; the async form has
        // no thread to block, so this must simply work.
        let html = HTMLRenderer().render(markdown: "# Title\n\nBody.", in: HTMLDocument())
        let data = try await WebKitPDFRenderer().renderPDF(html: html,
                                                           pageSetup: PDFPageSetup())
        #expect(data.starts(with: Array("%PDF-".utf8)))
    }

    /// Non-async vantage point for reaching the synchronous overload.
    private nonisolated static func renderSynchronously(
        html: String, documentInfo: PDFDocumentInfo
    ) throws -> Data {
        try WebKitPDFRenderer().renderPDF(html: html, pageSetup: PDFPageSetup(),
                                          documentInfo: documentInfo)
    }

    @Test func cancellationStopsTheRender() async throws {
        // Long enough that cancellation lands mid-render rather than after it.
        let markdown = (1...4000).map { "Paragraph number \($0)." }.joined(separator: "\n\n")
        let html = HTMLRenderer().render(markdown: markdown, in: HTMLDocument())

        let task = Task {
            try await WebKitPDFRenderer().renderPDF(html: html, pageSetup: PDFPageSetup())
        }
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func alreadyCancelledTaskNeverStartsARender() async throws {
        let html = HTMLRenderer().render(markdown: "Body.", in: HTMLDocument())
        let task = Task {
            // Give the cancel below time to land before the render begins.
            try? await Task.sleep(for: .milliseconds(50))
            return try await WebKitPDFRenderer().renderPDF(html: html,
                                                           pageSetup: PDFPageSetup())
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// A cancelled render must not resume its continuation twice — once from
    /// the cancellation and again when WebKit's in-flight callback lands. That
    /// would trap, so a clean run of many cancels is the assertion.
    @Test func repeatedCancellationIsSafe() async throws {
        let markdown = (1...500).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let html = HTMLRenderer().render(markdown: markdown, in: HTMLDocument())

        for _ in 0..<8 {
            let task = Task {
                try await WebKitPDFRenderer().renderPDF(html: html, pageSetup: PDFPageSetup())
            }
            task.cancel()
            _ = try? await task.value
        }
        #expect(Bool(true), "Reaching here without a continuation trap is the result")
    }

    @Test func asyncTimeoutIsEnforced() async throws {
        // Nothing is watching a clock for the async form except the session
        // itself, so a zero-ish timeout must still fail rather than hang.
        let html = HTMLRenderer().render(markdown: "Body.", in: HTMLDocument())
        await #expect(throws: PDFRenderError.self) {
            try await WebKitPDFRenderer(timeout: 0.001)
                .renderPDF(html: html, pageSetup: PDFPageSetup())
        }
    }

    // MARK: - Page furniture (spec §5)

    /// The document used for furniture checks: long enough to paginate, and
    /// made of tokens that are easy to find in extracted text.
    private var multiPageHTML: String {
        let markdown = (1...200).map { "Paragraph number \($0)." }.joined(separator: "\n\n")
        return HTMLRenderer().render(markdown: markdown, in: HTMLDocument())
    }

    @Test func drawsPageNumbersAndSuppressesThemOnTheFirstPage() throws {
        let data = try WebKitPDFRenderer().renderPDF(
            html: multiPageHTML, pageSetup: PDFPageSetup(),
            furniture: .standard)

        let pages = PDFTextExtraction.pageTexts(of: data).map(trimmed)
        try #require(pages.count >= 3)

        // Furniture is drawn after the body text, so the page number is the
        // last thing on the page.
        #expect(pages[1].hasSuffix("2"), "Page 2 should end with its page number")
        #expect(pages[2].hasSuffix("3"))
        #expect(pages[0].hasSuffix("."),
                "Page 1 is suppressed by default — it ends with body text, not a number")
    }

    @Test func drawsNothingWhenFurnitureIsOff() throws {
        let data = try WebKitPDFRenderer().renderPDF(
            html: multiPageHTML, pageSetup: PDFPageSetup(), furniture: .none)
        #expect(trimmed(PDFTextExtraction.pageTexts(of: data)[1]).hasSuffix("."),
                "Body text is the last thing on the page")
    }

    @Test func runningHeadResolvesDocumentMetadata() throws {
        var furniture = PDFPageFurniture(slots: [.headerRight: "{title}"])
        furniture.showsOnFirstPage = true
        let data = try WebKitPDFRenderer().renderPDF(
            html: multiPageHTML, pageSetup: PDFPageSetup(),
            documentInfo: PDFDocumentInfo(title: "Zzyzx"), furniture: furniture)

        #expect(PDFTextExtraction.pageTexts(of: data)[0].contains("Zzyzx"))
    }

    @Test func furnitureIsSkippedWhenTheMarginCannotHoldIt() throws {
        // Zero margins: drawing would put the number over the body text or off
        // the page, so it must be omitted instead.
        let setup = PDFPageSetup(margins: .uniform(pt: 0))
        let data = try WebKitPDFRenderer().renderPDF(
            html: multiPageHTML, pageSetup: setup, furniture: .standard)

        #expect(trimmed(PDFTextExtraction.pageTexts(of: data)[1]).hasSuffix("."),
                "No room for furniture, so none is drawn")
    }

    // MARK: - Margin bleed

    /// End-to-end check that the margins stay clean through the real pipeline.
    ///
    /// Deliberately broad rather than targeted: it does **not** reliably
    /// reproduce the margin-bleed defect (whether an image lands exactly on a
    /// slice boundary depends on layout this test cannot pin down), so it is an
    /// invariant, not the regression test. The deterministic reproduction —
    /// which does fail without the clip — is
    /// `PDFAssemblerTests.sliceOverflowIsClippedToTheContentBox`.
    ///
    /// Pixels are the only witness either way: the text extractor sees nothing
    /// amiss, and an image XObject legitimately remains in the page's resource
    /// dictionary even when its drawing is fully clipped away.
    @Test func contentNeverBleedsIntoTheMargins() throws {
        // A tall image among paragraphs, sized so it lands across a page
        // boundary rather than tidily inside one.
        let image = try oneByOnePNGDataURI()
        var markdown = ""
        for index in 1...40 {
            markdown += "Paragraph number \(index) with enough words to wrap onto "
            markdown += "a second line of running text.\n\n"
            if index % 7 == 0 {
                markdown += "<img src=\"\(image)\" style=\"width: 300px; height: 260px;\">\n\n"
            }
        }
        let html = HTMLRenderer(options: HTMLRenderOptions(rawHTMLPolicy: .pass))
            .render(markdown: markdown, in: HTMLDocument())

        let margin = 72.0
        let setup = PDFPageSetup(margins: .uniform(pt: margin))
        let data = try WebKitPDFRenderer().renderPDF(html: html, pageSetup: setup,
                                                     furniture: .none)

        let document = try #require(openPDF(data))
        try #require(document.numberOfPages >= 3)

        for pageNumber in 1...document.numberOfPages {
            let bands = PDFPageRaster.marginBands(pageWidth: setup.pageSize.widthPt,
                                                  pageHeight: setup.pageSize.heightPt,
                                                  margin: margin)
            for (index, band) in bands.enumerated() {
                #expect(!PDFPageRaster.hasMarks(in: band, onPage: pageNumber, of: data),
                        "Page \(pageNumber) has content in margin band \(index)")
            }
        }
    }

    /// A solid 1×1 PNG, stretched by CSS — keeps the fixture inline and makes
    /// any bleed unmistakably visible as solid ink.
    private func oneByOnePNGDataURI() throws -> String {
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        return "data:image/png;base64,\(base64)"
    }

    // MARK: - Slicing correctness (spec §7 regression)

    /// The load-bearing check for the whole slice-and-assemble approach,
    /// promoted from a scratch script: every line of a numbered document must
    /// appear exactly once across the pages — none duplicated by an overlapping
    /// slice, none lost to a gap, none bisected into garbage.
    ///
    /// The line height is deliberately chosen so page boundaries fall *through*
    /// lines rather than between them; that is the geometry that produced
    /// garbled output before the paginator existed.
    @Test func everyLineSurvivesSlicingExactlyOnce() throws {
        let count = 159
        let lines = (1...count).map { "<div>LINE-\(String(format: "%03d", $0))</div>" }
        let html = """
        <html><head><style>
        div { font-size: 14pt; line-height: 25pt; font-family: Helvetica; }
        </style></head><body>\(lines.joined())</body></html>
        """

        let data = try WebKitPDFRenderer().renderPDF(
            html: html, pageSetup: PDFPageSetup(),
            style: PDFStyle(usesDefaultStylesheet: false), furniture: .none)
        let text = PDFTextExtraction.text(of: data)

        var missing: [String] = []
        var duplicated: [String] = []
        for index in 1...count {
            let token = "LINE-\(String(format: "%03d", index))"
            switch text.components(separatedBy: token).count - 1 {
            case 0: missing.append(token)
            case 1: break
            default: duplicated.append(token)
            }
        }

        #expect(missing.isEmpty, "Lines lost between pages: \(missing.prefix(5))")
        #expect(duplicated.isEmpty, "Lines repeated across pages: \(duplicated.prefix(5))")
    }

    /// CoreGraphics rather than PDFKit — the phase excludes PDFKit, and tests
    /// have no more business reaching for it than the renderer does.
    private func openPDF(_ data: Data) -> CGPDFDocument? {
        CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)
    }

    private func entry(_ key: String, in document: CGPDFDocument) -> String? {
        guard let info = document.info else { return nil }
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(info, key, &value), let value else { return nil }
        return CGPDFStringCopyTextString(value) as String?
    }
}

/// Guards the one invariant that makes paged output mean anything: a length
/// the author states must be that length on the paper.
///
/// This is what `WebKitPDFRenderer.cssPointScale` buys. Without it, a CSS
/// pixel became a PDF point, so every CSS `pt` — including `PDFStyle`'s body
/// size — landed 96/72 too large: an 11pt body printed at 14.67pt, and a
/// 2in rule measured 2.67in. The bug was invisible to every other test in this
/// file, because *relative* sizing stayed self-consistent and the page count
/// still tracked the requested size; only a physical measurement catches it.
@Suite("PDF physical scale")
struct PDFPhysicalScaleTests {

    private let setup = PDFPageSetup()

    /// A page whose only mark is one filled block of the requested size.
    private func render(block style: String,
                        pdfStyle: PDFStyle = PDFStyle()) throws -> CGRect {
        var document = HTMLDocument()
        // Unlayered, so it beats the default stylesheet without argument.
        document.styles = ["#probe { background: #000; }"]
        let html = document.compose(body: "<div id=\"probe\" style=\"\(style)\"></div>\n")
        let data = try WebKitPDFRenderer().renderPDF(html: html, pageSetup: setup,
                                                     style: pdfStyle, furniture: .none)
        return try #require(PDFPageRaster.inkBounds(onPage: 1, of: data),
                            "The probe block left no ink")
    }

    /// One point of slack for rasterization landing on pixel boundaries.
    private func expect(_ measured: Double, isAbout expected: Double,
                        _ label: String,
                        sourceLocation: Testing.SourceLocation = #_sourceLocation) {
        #expect(abs(measured - expected) <= 1,
                "\(label): expected ~\(expected)pt, measured \(measured)pt",
                sourceLocation: sourceLocation)
    }

    /// `144pt`, `2in` and `192px` are the same physical length by definition,
    /// and all three are 144 PDF points. A regression makes all three 192.
    @Test(arguments: ["144pt", "2in", "192px"])
    func absoluteLengthsLandAtTheirPhysicalSize(_ width: String) throws {
        let ink = try render(block: "width: \(width); height: 36pt;")
        expect(ink.width, isAbout: 144, "A block declared \(width) wide")
        expect(ink.height, isAbout: 36, "…and 36pt tall")
    }

    /// The user-facing half: `PDFStyle.bodyPointSize` is a *point* size, so a
    /// 1em box under a 24pt body must measure 24pt. This is the assertion that
    /// would have failed at 32pt before the fix.
    @Test func bodyPointSizeIsPhysicalPoints() throws {
        let ink = try render(block: "width: 1em; height: 1em;",
                             pdfStyle: PDFStyle(bodyPointSize: 24))
        expect(ink.width, isAbout: 24, "1em under a 24pt body")
        expect(ink.height, isAbout: 24, "1em under a 24pt body")
    }

    /// Page geometry must be untouched by the scale: the content box still
    /// starts exactly at the margin, and a full-width block still spans it.
    @Test func theContentBoxKeepsItsGeometry() throws {
        let ink = try render(block: "width: 100%; height: 36pt;")
        expect(ink.width, isAbout: setup.contentWidthPt, "A full-width block")
        expect(ink.minX, isAbout: 72, "…starting at the left margin")
        expect(setup.pageSize.heightPt - ink.maxY, isAbout: 72, "…and below the top margin")
    }
}

#endif
