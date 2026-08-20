//
//  PDFPageFurniture.swift
//  MarkdownScribe
//

import Foundation

/// Running heads and page numbers — everything drawn in the margins rather
/// than flowing with the text.
///
/// This is *not* CSS. WebKit ignores `@page` margin boxes entirely
/// (`pdf-webkit-findings.md` §3), so furniture is drawn directly into the PDF
/// context the assembler already opens. That also means it is unaffected by
/// anything a template does, which is the right call: the numbering has to
/// agree with the pagination we computed, not with the document's opinion.
public struct PDFPageFurniture: Sendable, Equatable {

    /// The six positions furniture can occupy. Header slots sit in the top
    /// margin, footer slots in the bottom.
    public enum Slot: String, Sendable, Equatable, CaseIterable {
        case headerLeft, headerCenter, headerRight
        case footerLeft, footerCenter, footerRight

        var isHeader: Bool {
            switch self {
            case .headerLeft, .headerCenter, .headerRight: true
            case .footerLeft, .footerCenter, .footerRight: false
            }
        }

        var alignment: Alignment {
            switch self {
            case .headerLeft, .footerLeft: .leading
            case .headerCenter, .footerCenter: .center
            case .headerRight, .footerRight: .trailing
            }
        }

        enum Alignment { case leading, center, trailing }
    }

    /// How page numbers are spelled.
    public enum Numbering: String, Sendable, Equatable {
        case arabic       // 1, 2, 3
        case romanLower   // i, ii, iii
        case romanUpper   // I, II, III
    }

    /// Template strings by slot. A slot with no entry draws nothing.
    ///
    /// Placeholders: `{page}`, `{pages}`, `{title}`, `{author}`. Anything else
    /// in braces is left alone — a document that legitimately contains `{x}`
    /// should print it, not lose it to a typo-detection rule we would then
    /// have to explain.
    public var slots: [Slot: String]

    public var numbering: Numbering

    /// The number printed on the first page. Later pages count up from here.
    public var startAt: Int

    /// Whether page 1 gets furniture. Defaults to **false**: a document's
    /// first page is normally its title page, where a number reads wrong.
    public var showsOnFirstPage: Bool

    /// Font used for furniture. Defaults to the body serif at a size that sits
    /// quietly under the text.
    public var fontName: String
    public var fontSize: Double

    public init(slots: [Slot: String] = [:],
                numbering: Numbering = .arabic,
                startAt: Int = 1,
                showsOnFirstPage: Bool = false,
                fontName: String = "Times New Roman",
                fontSize: Double = 9) {
        self.slots = slots
        self.numbering = numbering
        self.startAt = startAt
        self.showsOnFirstPage = showsOnFirstPage
        self.fontName = fontName
        self.fontSize = fontSize
    }

    /// The default: a centered page number in the footer, suppressed on page 1.
    public static let standard = PDFPageFurniture(slots: [.footerCenter: "{page}"])

    /// No furniture at all.
    public static let none = PDFPageFurniture()

    /// Whether anything would be drawn.
    public var isEmpty: Bool {
        slots.values.allSatisfy { $0.isEmpty }
    }

    // MARK: - Resolving text

    /// The text for `slot` on a given page, or `nil` if nothing should be
    /// drawn there.
    ///
    /// - Parameter pageIndex: zero-based position in the document.
    /// - Parameter pageCount: total pages, for `{pages}`.
    public func text(for slot: Slot,
                     pageIndex: Int,
                     pageCount: Int,
                     documentInfo: PDFDocumentInfo = PDFDocumentInfo()) -> String? {
        guard showsOnFirstPage || pageIndex > 0 else { return nil }
        guard let template = slots[slot], !template.isEmpty else { return nil }

        let number = startAt + pageIndex
        // `{pages}` is the *last printed number*, not the raw page count, so
        // that "{page} of {pages}" stays coherent when `startAt` is not 1.
        let lastNumber = startAt + max(pageCount - 1, 0)

        let resolved = template
            .replacingOccurrences(of: "{page}", with: format(number))
            .replacingOccurrences(of: "{pages}", with: format(lastNumber))
            .replacingOccurrences(of: "{title}", with: documentInfo.title ?? "")
            .replacingOccurrences(of: "{author}", with: documentInfo.author ?? "")

        let trimmed = resolved.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : resolved
    }

    /// Spells a page number in the configured numbering.
    func format(_ number: Int) -> String {
        switch numbering {
        case .arabic: String(number)
        case .romanLower: Self.roman(number)?.lowercased() ?? String(number)
        case .romanUpper: Self.roman(number) ?? String(number)
        }
    }

    /// Roman numerals, or `nil` where they are undefined (zero, negatives, and
    /// values large enough that the notation stops being useful) — callers
    /// fall back to arabic rather than printing nothing.
    static func roman(_ number: Int) -> String? {
        guard number > 0, number < 4000 else { return nil }
        // Subtractive pairs included, so 4/9/40/90/400/900 come out right.
        let values: [(Int, String)] = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"),
            (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
            (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")
        ]
        var remainder = number
        var result = ""
        for (value, numeral) in values {
            while remainder >= value {
                result += numeral
                remainder -= value
            }
        }
        return result
    }
}

// Furniture is configured by the host, never by the document: a manuscript's
// front matter carries editorial metadata (`title`, `author` — see
// `PDFDocumentInfo`), not page setup. `{title}` and `{author}` above are the
// only path from the document into the margins.
