//
//  PDFTextExtraction.swift
//  MarkdownScribeTests
//
//  Test support: pulls the text back out of a generated PDF so tests can
//  assert on what actually landed on each page.
//

#if canImport(CoreGraphics)

import CoreGraphics
import Foundation

/// Extracts page text from PDF bytes using `CGPDFScanner`.
///
/// Deliberately **not PDFKit**: the renderer avoids it, and tests have no more
/// business reaching for it than the code under test does. A content-stream
/// scanner is more work than `PDFPage.string`, but it keeps the dependency
/// surface honest and is enough to answer the questions tests actually ask —
/// "is this token on this page", "did every token survive exactly once".
///
/// Caveats worth knowing before trusting a failure:
/// - Word spacing is inferred from the operators, not from glyph positions, so
///   inter-word spacing is approximate. Match on tokens, not on whole
///   sentences.
/// - Text is decoded as Latin-1 from the raw PDF string, which is right for
///   the ASCII fixtures here and would need a real encoding map otherwise.
enum PDFTextExtraction {

    /// The text of each page, in document order.
    static func pageTexts(of data: Data) -> [String] {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider), document.numberOfPages > 0 else {
            return []
        }
        return (1...document.numberOfPages).map { index in
            guard let page = document.page(at: index) else { return "" }
            return text(of: page)
        }
    }

    /// The whole document's text, pages joined by newlines.
    static func text(of data: Data) -> String {
        pageTexts(of: data).joined(separator: "\n")
    }

    private static func text(of page: CGPDFPage) -> String {
        let accumulator = PDFTextAccumulator()
        let table = CGPDFOperatorTableCreate()!
        defer { CGPDFOperatorTableRelease(table) }

        // Tj / ' / " take a single string; TJ takes an array of strings and
        // kerning numbers. Those four cover everything WebKit emits.
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, info in
            pdfAppendString(from: scanner, to: info)
        }
        CGPDFOperatorTableSetCallback(table, "'") { scanner, info in
            pdfAppendString(from: scanner, to: info)
        }
        CGPDFOperatorTableSetCallback(table, "\"") { scanner, info in
            pdfAppendString(from: scanner, to: info)
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, info in
            var array: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &array), let array else { return }
            for index in 0..<CGPDFArrayGetCount(array) {
                var string: CGPDFStringRef?
                if CGPDFArrayGetString(array, index, &string), let string {
                    pdfAppend(string, to: info)
                }
            }
        }
        // A new text line is a word boundary as far as we are concerned.
        CGPDFOperatorTableSetCallback(table, "Td") { _, info in pdfAppendSpace(to: info) }
        CGPDFOperatorTableSetCallback(table, "TD") { _, info in pdfAppendSpace(to: info) }
        CGPDFOperatorTableSetCallback(table, "T*") { _, info in pdfAppendSpace(to: info) }
        CGPDFOperatorTableSetCallback(table, "ET") { _, info in pdfAppendSpace(to: info) }

        let box = Unmanaged.passUnretained(accumulator).toOpaque()
        let stream = CGPDFContentStreamCreateWithPage(page)
        let scanner = CGPDFScannerCreate(stream, table, box)
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)

        return accumulator.text
    }
}

// Free functions, not members: a C function pointer cannot be formed from a
// closure that captures context, and referencing a static member counts.

private func pdfAppendString(from scanner: CGPDFScannerRef,
                             to info: UnsafeMutableRawPointer?) {
    var string: CGPDFStringRef?
    guard CGPDFScannerPopString(scanner, &string), let string else { return }
    pdfAppend(string, to: info)
}

private func pdfAppend(_ string: CGPDFStringRef, to info: UnsafeMutableRawPointer?) {
    guard let info, let bytes = CGPDFStringGetBytePtr(string) else { return }
    let length = CGPDFStringGetLength(string)
    guard length > 0 else { return }
    let buffer = UnsafeBufferPointer(start: bytes, count: length)
    let decoded = String(decoding: buffer, as: UTF8.self)
    // Non-UTF8 byte strings decode to replacement characters; fall back to
    // a byte-wise Latin-1 reading, which is what simple PDF fonts use.
    let text = decoded.contains("\u{FFFD}")
        ? String(buffer.map { Character(UnicodeScalar($0)) })
        : decoded
    Unmanaged<PDFTextAccumulator>.fromOpaque(info).takeUnretainedValue().append(text)
}

private func pdfAppendSpace(to info: UnsafeMutableRawPointer?) {
    guard let info else { return }
    Unmanaged<PDFTextAccumulator>.fromOpaque(info).takeUnretainedValue().append(" ")
}

/// Collects decoded text across scanner callbacks.
private final class PDFTextAccumulator {
    private(set) var text = ""
    func append(_ piece: String) { text += piece }
}

#endif
