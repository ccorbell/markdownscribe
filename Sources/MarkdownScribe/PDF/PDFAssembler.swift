//
//  PDFAssembler.swift
//  MarkdownScribe
//

#if canImport(CoreGraphics) && canImport(CoreText)

import CoreGraphics
import CoreText
import Foundation

/// Combines the renderer's per-page slices into one PDF at the intended page
/// size, placing each slice inside the margin box.
///
/// Deliberately **CoreGraphics, not PDFKit**: the phase excludes PDFKit, and
/// `CGPDFContext` covers assembly completely — including the document-info
/// dictionary, via auxiliary-info keys. WebKit drops the HTML `<meta>` tags
/// and even `<title>` on its way to PDF (`pdf-webkit-findings.md` §4), so this
/// is where document info actually gets set.
///
/// Slices arrive sized to their *content* — a short final page is genuinely
/// short — so this is also what makes every emitted page a uniform
/// `pageSize`, with the slice pinned to the top of the margin box and the
/// remainder left blank.
enum PDFAssembler {

    /// Draws each slice as one page of a new PDF.
    ///
    /// - Parameter slices: single-page PDFs, in reading order.
    /// - Parameter pageSetup: the page size and margins to lay them into.
    /// - Parameter documentInfo: populates the PDF's info dictionary, and
    ///   supplies `{title}`/`{author}` to any running heads.
    /// - Parameter furniture: page numbers and running heads, drawn into the
    ///   margins after each slice is placed.
    /// - Parameter links: each page's link annotations and destinations, in
    ///   slice coordinates (`PDFLinks.layout`). Pages beyond the end of the
    ///   array get none.
    static func assemble(slices: [Data],
                         pageSetup: PDFPageSetup,
                         documentInfo: PDFDocumentInfo = PDFDocumentInfo(),
                         furniture: PDFPageFurniture = .none,
                         links: [PDFLinks.PageLinks] = []) throws -> Data {
        guard !slices.isEmpty else {
            throw PDFRenderError.pdfCreationFailed("No pages to assemble.")
        }

        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output) else {
            throw PDFRenderError.pdfCreationFailed("Could not open a PDF consumer.")
        }
        var mediaBox = CGRect(x: 0, y: 0,
                              width: pageSetup.widthPt,
                              height: pageSetup.heightPt)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox,
                                      auxiliaryInfo(documentInfo)) else {
            throw PDFRenderError.pdfCreationFailed("Could not open a PDF context.")
        }

        let origin = pageSetup.contentOrigin
        for (index, slice) in slices.enumerated() {
            guard let provider = CGDataProvider(data: slice as CFData),
                  let document = CGPDFDocument(provider),
                  let page = document.page(at: 1) else {
                throw PDFRenderError.pdfCreationFailed("Page \(index + 1) is not a readable PDF.")
            }
            let box = page.getBoxRect(.mediaBox)

            context.beginPDFPage(nil)
            context.saveGState()

            // Clip to the slice's own extent before drawing it.
            //
            // Load-bearing: `drawPDFPage` does **not** clip to the source
            // page's mediaBox, and WebKit's slices routinely draw beyond it —
            // it emits whole elements and lets the box do the clipping. Without
            // this, an element straddling a slice boundary (an image is the
            // obvious case) bleeds out of the content box and paints into the
            // margin band of the adjoining page, where it also collides with
            // the page furniture.
            let destination = CGRect(x: origin.x,
                                     y: pageSetup.heightPt
                                         - pageSetup.margins.points(on: .top)
                                         - box.height,
                                     width: box.width,
                                     height: box.height)
            context.clip(to: destination)

            // PDF's origin is bottom-left, so pinning the slice to the *top*
            // of the margin box means offsetting by the slice's own height.
            context.translateBy(x: origin.x - box.origin.x,
                                y: pageSetup.heightPt
                                    - pageSetup.margins.points(on: .top)
                                    - box.height - box.origin.y)
            context.drawPDFPage(page)
            context.restoreGState()

            if index < links.count {
                addLinks(links[index], pageSetup: pageSetup, into: context)
            }

            drawFurniture(furniture, pageIndex: index, pageCount: slices.count,
                          documentInfo: documentInfo, pageSetup: pageSetup, into: context)

            context.endPDFPage()
        }

        context.closePDF()
        return output as Data
    }

    // MARK: - Links

    /// Writes one page's link annotations and destinations.
    ///
    /// Called with the graphics state restored, so the rects and points are in
    /// the page's default user space — which is what these calls read them
    /// in. The slice coordinates are top-left based, and are placed exactly as
    /// the slice itself was: its top edge pinned to the top of the margin box.
    ///
    /// A link may name a destination on a later page. That is fine: Quartz
    /// resolves destination names when the document closes, and writes each
    /// link as an explicit page reference.
    private static func addLinks(_ links: PDFLinks.PageLinks,
                                 pageSetup: PDFPageSetup,
                                 into context: CGContext) {
        guard !links.isEmpty else { return }
        let left = pageSetup.contentOrigin.x
        let top = pageSetup.heightPt - pageSetup.margins.points(on: .top)

        for destination in links.destinations {
            context.addDestination(destination.name as CFString,
                                   at: CGPoint(x: left + destination.point.x,
                                               y: top - destination.point.y))
        }

        for annotation in links.annotations {
            let rect = CGRect(x: left + annotation.rect.minX,
                              y: top - annotation.rect.maxY,
                              width: annotation.rect.width,
                              height: annotation.rect.height)
            switch annotation.target {
            case .url(let url):
                context.setURL(url as CFURL, for: rect)
            case .anchor(let name):
                context.setDestination(name as CFString, for: rect)
            }
        }
    }

    // MARK: - Furniture

    /// How far the furniture's baseline sits from the page edge, as a fraction
    /// of that margin.
    ///
    /// 0.4 puts a 9pt footer baseline 28.8pt above the bottom edge of a page
    /// with 1in margins: comfortably inside the margin band, and ~35pt clear of
    /// the content box above it. Stated here because it is exactly the sort of
    /// constant that gets "tidied" into something that overlaps the text.
    private static let baselineMarginFraction: Double = 0.4

    /// Draws one page's headers and footers into the margin band.
    ///
    /// Nothing is drawn when the margin is too shallow to hold the text —
    /// running off the page or over the body copy is worse than omitting a
    /// page number, and a zero-margin document has asked for edge-to-edge
    /// content anyway.
    private static func drawFurniture(_ furniture: PDFPageFurniture,
                                      pageIndex: Int,
                                      pageCount: Int,
                                      documentInfo: PDFDocumentInfo,
                                      pageSetup: PDFPageSetup,
                                      into context: CGContext) {
        guard !furniture.isEmpty else { return }

        let font = CTFontCreateWithName(furniture.fontName as CFString,
                                        furniture.fontSize, nil)
        let pageHeight = pageSetup.heightPt
        let topMargin = pageSetup.margins.points(on: .top)
        let bottomMargin = pageSetup.margins.points(on: .bottom)
        // The band must hold the line's full extent, not just its point size.
        let needed = Double(CTFontGetAscent(font) + CTFontGetDescent(font))

        for slot in PDFPageFurniture.Slot.allCases {
            guard let text = furniture.text(for: slot, pageIndex: pageIndex,
                                            pageCount: pageCount,
                                            documentInfo: documentInfo) else { continue }
            let margin = slot.isHeader ? topMargin : bottomMargin
            guard margin >= needed else { continue }

            let baselineY = slot.isHeader
                ? pageHeight - margin * baselineMarginFraction
                : margin * baselineMarginFraction

            draw(text, font: font, alignment: slot.alignment,
                 baselineY: baselineY, pageSetup: pageSetup, into: context)
        }
    }

    private static func draw(_ text: String,
                             font: CTFont,
                             alignment: PDFPageFurniture.Slot.Alignment,
                             baselineY: Double,
                             pageSetup: PDFPageSetup,
                             into context: CGContext) {
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: CGColor(gray: 0, alpha: 1)
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)

        // Slots align to the content box, so furniture lines up with the text
        // column rather than with the paper.
        let left = pageSetup.contentOrigin.x
        let right = left + pageSetup.contentWidthPt
        let x: Double = switch alignment {
        case .leading: left
        case .center: left + (pageSetup.contentWidthPt - width) / 2
        case .trailing: right - width
        }

        context.saveGState()
        context.textPosition = CGPoint(x: x, y: baselineY)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// The info-dictionary entries, as `CGPDFContext` auxiliary info. Absent
    /// fields are omitted rather than written empty, so a document with no
    /// frontmatter gets no spurious blank metadata.
    private static func auxiliaryInfo(_ info: PDFDocumentInfo) -> CFDictionary {
        var entries: [CFString: Any] = [kCGPDFContextCreator: "MarkdownScribe"]
        if let title = info.title { entries[kCGPDFContextTitle] = title }
        if let author = info.author { entries[kCGPDFContextAuthor] = author }
        if let subject = info.subject { entries[kCGPDFContextSubject] = subject }
        if let keywords = info.keywords { entries[kCGPDFContextKeywords] = keywords }
        return entries as CFDictionary
    }
}

#endif
