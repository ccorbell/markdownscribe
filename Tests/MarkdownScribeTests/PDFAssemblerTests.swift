//
//  PDFAssemblerTests.swift
//  MarkdownScribe
//

#if canImport(CoreGraphics)

import CoreGraphics
import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF assembly")
struct PDFAssemblerTests {

    private let setup = PDFPageSetup(margins: .uniform(pt: 72))

    /// A single-page PDF whose content deliberately paints outside its own
    /// mediaBox — which is exactly what WebKit's slices do. WebKit emits whole
    /// elements and relies on the box to clip them, so a slice boundary that
    /// falls through an image yields a page with ink above and below its box.
    private func overflowingSlice() -> Data {
        let contentWidth = setup.contentWidthPt
        let sliceHeight = 400.0
        let output = NSMutableData()
        let consumer = CGDataConsumer(data: output)!
        var mediaBox = CGRect(x: 0, y: 0, width: contentWidth, height: sliceHeight)
        let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)!

        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        // Ink well beyond the box on every side.
        context.fill(CGRect(x: -200, y: -200,
                            width: contentWidth + 400, height: sliceHeight + 400))
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }

    /// The defect this guards: `drawPDFPage` does **not** clip to the source
    /// page's mediaBox, so without an explicit clip the overflow lands in the
    /// margins — in the case that surfaced it, a 71pt band of an image at the
    /// top of the following page, on top of the page furniture.
    @Test func sliceOverflowIsClippedToTheContentBox() throws {
        let data = try PDFAssembler.assemble(slices: [overflowingSlice(),
                                                      overflowingSlice()],
                                             pageSetup: setup)

        for pageNumber in 1...2 {
            let bands = PDFPageRaster.marginBands(pageWidth: setup.pageSize.widthPt,
                                                  pageHeight: setup.pageSize.heightPt,
                                                  margin: 72)
            for (index, band) in bands.enumerated() {
                #expect(!PDFPageRaster.hasMarks(in: band, onPage: pageNumber, of: data),
                        "Page \(pageNumber) band \(index): slice content escaped the margin box")
            }
        }
    }

    /// …while the content that belongs on the page is still drawn, so the clip
    /// cannot be "fixed" by simply drawing nothing.
    @Test func clippedSliceStillDrawsItsContent() throws {
        let data = try PDFAssembler.assemble(slices: [overflowingSlice()], pageSetup: setup)
        let inside = CGRect(x: 72, y: setup.pageSize.heightPt - 72 - 400,
                            width: setup.contentWidthPt, height: 400)
        #expect(PDFPageRaster.hasMarks(in: inside, onPage: 1, of: data))
    }

    @Test func everySliceBecomesAFullSizePage() throws {
        let data = try PDFAssembler.assemble(slices: [overflowingSlice()], pageSetup: setup)
        let document = try #require(CGDataProvider(data: data as CFData)
            .flatMap(CGPDFDocument.init))
        let box = try #require(document.page(at: 1)).getBoxRect(.mediaBox)
        // Converted explicitly: comparing CGFloat against Double inside
        // #expect goes through an implicit conversion the macro expansion does
        // not preserve, and reports 612.0 != 612.0.
        #expect(Double(box.width) == setup.pageSize.widthPt)
        #expect(Double(box.height) == setup.pageSize.heightPt)
    }

    @Test func emptyInputIsAnError() {
        #expect(throws: PDFRenderError.self) {
            try PDFAssembler.assemble(slices: [], pageSetup: setup)
        }
    }
}

#endif
