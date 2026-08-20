//
//  PDFPageRaster.swift
//  MarkdownScribeTests
//
//  Test support: rasterizes PDF pages so tests can assert on *marks*, not just
//  on text and resource dictionaries.
//

#if canImport(CoreGraphics)

import CoreGraphics
import Foundation

/// Renders PDF pages to bitmaps and answers "is anything drawn here?".
///
/// Needed because the margin-bleed class of bug is invisible to every cheaper
/// check: the text extractor sees nothing wrong (the stray marks are an image),
/// and the XObject *reference* legitimately stays in the page's resources even
/// when the content is fully clipped. Only the pixels tell the truth.
enum PDFPageRaster {

    /// Whether any non-white pixel appears inside `rect` (PDF user space,
    /// origin bottom-left) on the given 1-based page.
    static func hasMarks(in rect: CGRect, onPage pageNumber: Int, of data: Data) -> Bool {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: pageNumber) else { return false }

        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width.rounded(.up))
        let height = Int(box.height.rounded(.up))
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.drawPDFPage(page)

        guard let pixels = context.data else { return false }
        let bytesPerRow = context.bytesPerRow
        let buffer = pixels.assumingMemoryBound(to: UInt8.self)

        // Clamp the query to the page, and treat near-white as blank so
        // antialiasing at glyph edges outside the band cannot false-positive.
        let minX = max(0, Int(rect.minX)), maxX = min(width, Int(rect.maxX.rounded(.up)))
        let minY = max(0, Int(rect.minY)), maxY = min(height, Int(rect.maxY.rounded(.up)))
        guard minX < maxX, minY < maxY else { return false }

        for y in minY..<maxY {
            // Bitmap rows run top-down; PDF user space runs bottom-up.
            let row = (height - 1 - y) * bytesPerRow
            for x in minX..<maxX where buffer[row + x] < 240 {
                return true
            }
        }
        return false
    }

    /// The bounding box of every non-white mark on `pageNumber`, in PDF user
    /// space (origin bottom-left), or `nil` when the page is blank.
    ///
    /// This is how a test measures what something *physically* came out as,
    /// which no other check can answer: text extraction reports characters and
    /// the resource dictionary reports references, but neither knows how big
    /// anything is on the paper.
    static func inkBounds(onPage pageNumber: Int, of data: Data) -> CGRect? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: pageNumber) else { return nil }

        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width.rounded(.up))
        let height = Int(box.height.rounded(.up))
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.drawPDFPage(page)

        guard let pixels = context.data else { return nil }
        let bytesPerRow = context.bytesPerRow
        let buffer = pixels.assumingMemoryBound(to: UInt8.self)

        var minX = width, maxX = -1, minTop = height, maxTop = -1
        for top in 0..<height {
            let row = top * bytesPerRow
            for x in 0..<width where buffer[row + x] < 240 {
                minX = min(minX, x); maxX = max(maxX, x)
                minTop = min(minTop, top); maxTop = max(maxTop, top)
            }
        }
        guard maxX >= 0 else { return nil }

        // Bitmap rows run top-down; PDF user space runs bottom-up.
        let minY = Double(height - 1 - maxTop)
        return CGRect(x: Double(minX), y: minY,
                      width: Double(maxX - minX + 1),
                      height: Double(maxTop - minTop + 1))
    }

    /// The margin bands of a page, as rects in PDF user space.
    static func marginBands(pageWidth: Double, pageHeight: Double,
                            margin: Double) -> [CGRect] {
        [
            CGRect(x: 0, y: pageHeight - margin, width: pageWidth, height: margin),  // top
            CGRect(x: 0, y: 0, width: pageWidth, height: margin),                    // bottom
            CGRect(x: 0, y: 0, width: margin, height: pageHeight),                   // left
            CGRect(x: pageWidth - margin, y: 0, width: margin, height: pageHeight)   // right
        ]
    }
}

#endif
