//
//  PDFLinkExtraction.swift
//  MarkdownScribeTests
//
//  Test support: reads link annotations back out of a generated PDF.
//

#if canImport(CoreGraphics)

import CoreGraphics
import Foundation

/// Reads each page's `/Link` annotations with `CGPDFDocument`.
///
/// Not PDFKit, for the same reason as `PDFTextExtraction`. It handles exactly
/// what Quartz writes: a URI action for an external link, and for an internal
/// one an explicit `/Dest [page /XYZ left top zoom]` — Quartz resolves
/// destination names when the document closes, so no name tree is involved.
enum PDFLinkExtraction {

    struct Annotation {
        /// PDF user space, origin bottom-left.
        var rect: CGRect
        var uri: String?
        /// 1-based page number of the destination, for an internal link.
        var destinationPage: Int?
        /// The destination's `/XYZ` left/top, in PDF user space.
        var destinationPoint: CGPoint?
    }

    /// Every page's link annotations; index 0 is page 1.
    static func annotations(of data: Data) -> [[Annotation]] {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider), document.numberOfPages > 0 else {
            return []
        }
        let pageDictionaries = (1...document.numberOfPages).map { document.page(at: $0)?.dictionary }

        return (1...document.numberOfPages).map { pageNumber in
            guard let page = document.page(at: pageNumber)?.dictionary else { return [] }
            var annots: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(page, "Annots", &annots), let annots else { return [] }

            return (0..<CGPDFArrayGetCount(annots)).compactMap { index -> Annotation? in
                var annotation: CGPDFDictionaryRef?
                var subtype: UnsafePointer<CChar>?
                guard CGPDFArrayGetDictionary(annots, index, &annotation), let annotation,
                      CGPDFDictionaryGetName(annotation, "Subtype", &subtype), let subtype,
                      String(cString: subtype) == "Link",
                      let rect = rect(in: annotation) else { return nil }

                var result = Annotation(rect: rect)

                var action: CGPDFDictionaryRef?
                var uri: CGPDFStringRef?
                if CGPDFDictionaryGetDictionary(annotation, "A", &action), let action,
                   CGPDFDictionaryGetString(action, "URI", &uri), let uri {
                    result.uri = CGPDFStringCopyTextString(uri) as String?
                }

                var destination: CGPDFArrayRef?
                var target: CGPDFDictionaryRef?
                if CGPDFDictionaryGetArray(annotation, "Dest", &destination), let destination,
                   CGPDFArrayGetDictionary(destination, 0, &target), let target {
                    result.destinationPage = pageDictionaries
                        .firstIndex { $0 == target }
                        .map { $0 + 1 }
                    var left: CGPDFReal = 0
                    var top: CGPDFReal = 0
                    if CGPDFArrayGetNumber(destination, 2, &left),
                       CGPDFArrayGetNumber(destination, 3, &top) {
                        result.destinationPoint = CGPoint(x: left, y: top)
                    }
                }
                return result
            }
        }
    }

    private static func rect(in annotation: CGPDFDictionaryRef) -> CGRect? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(annotation, "Rect", &array), let array,
              CGPDFArrayGetCount(array) == 4 else { return nil }
        var values = [CGPDFReal](repeating: 0, count: 4)
        for index in 0..<4 {
            guard CGPDFArrayGetNumber(array, index, &values[index]) else { return nil }
        }
        return CGRect(x: min(values[0], values[2]), y: min(values[1], values[3]),
                      width: abs(values[2] - values[0]), height: abs(values[3] - values[1]))
    }
}

#endif
