//
//  PDFPageSetup.swift
//  MarkdownScribe
//

import Foundation

/// The single source of truth for PDF page geometry. The `@page` CSS handed to
/// the paginating engine is *derived* from this (`pageCSS()`) — callers never
/// hand-author page rules.
///
/// Margins are deliberately narrow: one uniform value, kept as an enum rather
/// than a bare number so that CSS-shorthand margins (1/2/4 values), named sides,
/// and mirrored/recto-verso geometry can join as new cases without a
/// source-breaking change.
public struct PDFPageSetup: Sendable, Equatable {

    /// A page size, always stated in its **portrait** dimensions. Turning the
    /// paper is `orientation`'s job, not a second set of cases here — otherwise
    /// every size would need a landscape twin and callers would have to know
    /// which of the pair they held.
    public enum PageSize: Sendable, Equatable {
        case a3                                         // 297 × 420mm
        case a4                                         // 210 × 297mm
        case a5                                         // 148 × 210mm
        case b5                                         // ISO B5, 176 × 250mm
        case usLetter                                   // default — 8.5 × 11in
        case usLetterHalf                               // 5.5 × 8.5in
        case usLegal                                    // 8.5 × 14in
        case tabloid                                    // 11 × 17in
        case custom(widthPt: Double, heightPt: Double)  // 72pt = 1in

        /// Portrait width in points. Metric sizes are rounded to whole points,
        /// which is the convention every PDF producer uses and keeps the
        /// slicing arithmetic on integers.
        public var widthPt: Double {
            switch self {
            case .a3: 842
            case .a4: 595
            case .a5: 420
            case .b5: 499
            case .usLetter: 612
            case .usLetterHalf: 396
            case .usLegal: 612
            case .tabloid: 792
            case .custom(let width, _): width
            }
        }

        /// Portrait height in points.
        public var heightPt: Double {
            switch self {
            case .a3: 1191
            case .a4: 842
            case .a5: 595
            case .b5: 709
            case .usLetter: 792
            case .usLetterHalf: 612
            case .usLegal: 1008
            case .tabloid: 1224
            case .custom(_, let height): height
            }
        }
    }

    /// Which way the paper is turned.
    ///
    /// Deliberately a property of the *setup* rather than of `PageSize`: every
    /// consumer of the page dimensions goes through `widthPt`/`heightPt` below,
    /// so the swap happens in exactly one place and nothing downstream — the
    /// paginator's budget, the web view's frame, the assembler's mediaBox — has
    /// to know orientation exists.
    public enum Orientation: String, Sendable, Equatable, CaseIterable {
        case portrait
        case landscape
    }

    /// Phase 1 exposes a single uniform margin. Kept as an enum so per-side
    /// and shorthand cases can join it later.
    public enum Margins: Sendable, Equatable {
        case uniform(pt: Double)

        /// The margin box as a CSS `margin` shorthand value (points).
        var css: String {
            switch self {
            case .uniform(let points): "\(PDFPageSetup.format(points))pt"
            }
        }

        /// Points of margin on the given side. Trivial today; the reason the
        /// rest of the code asks per-side is so that adding non-uniform cases
        /// stays a change to this one switch.
        func points(on side: Side) -> Double {
            switch self {
            case .uniform(let points): points
            }
        }

        enum Side { case top, bottom, leading, trailing }
    }

    public var pageSize: PageSize
    public var margins: Margins
    public var orientation: Orientation

    public init(pageSize: PageSize = .usLetter,
                margins: Margins = .uniform(pt: 72),
                orientation: Orientation = .portrait) {
        self.pageSize = pageSize
        self.margins = margins
        self.orientation = orientation
    }

    /// The page's width on paper, with orientation applied. **Every consumer of
    /// page dimensions reads this rather than `pageSize.widthPt`**, which is
    /// always the portrait figure.
    public var widthPt: Double {
        orientation == .landscape ? pageSize.heightPt : pageSize.widthPt
    }

    /// The page's height on paper, with orientation applied.
    public var heightPt: Double {
        orientation == .landscape ? pageSize.widthPt : pageSize.heightPt
    }

    /// The width available to content, inside the margins. This is the width
    /// the web view lays out at, so CSS never needs to know about margins.
    public var contentWidthPt: Double {
        max(1, widthPt - margins.points(on: .leading) - margins.points(on: .trailing))
    }

    /// The height available to content on one page, inside the margins. This
    /// is the budget the paginator fills.
    public var contentHeightPt: Double {
        max(1, heightPt - margins.points(on: .top) - margins.points(on: .bottom))
    }

    /// Where the content box sits on the page, measured from the bottom-left
    /// origin PDF uses.
    var contentOrigin: (x: Double, y: Double) {
        (x: margins.points(on: .leading), y: margins.points(on: .bottom))
    }

    /// The derived `@page` rule. Dimensions are emitted in explicit points so
    /// there is no DPI ambiguity between our numbers and the engine's
    /// rasterization.
    ///
    /// Note that WebKit's `createPDF` **ignores** this entirely (see
    /// `pdf-webkit-findings.md` §1–2) — real geometry comes from
    /// `contentWidthPt` / `contentHeightPt` driving the paginator. The rule is
    /// still emitted because it costs nothing and any future paginating
    /// renderer (or a browser opening the same HTML) will honor it.
    public func pageCSS() -> String {
        let width = Self.format(widthPt)
        let height = Self.format(heightPt)
        return "@page { size: \(width)pt \(height)pt; margin: \(margins.css); }"
    }

    /// Trims the trailing `.0` from whole numbers so the common case reads
    /// `612pt`, not `612.0pt`.
    static func format(_ value: Double) -> String {
        value == value.rounded() && value.magnitude < 1e15
            ? String(Int(value))
            : String(value)
    }
}

// MARK: - Parsing

extension PDFPageSetup {

    /// A page size by name, case- and separator-insensitive.
    ///
    /// This is a *command* parser, not a document one: page geometry comes from
    /// the host's settings, never from a document's front matter. `mdscribe`'s
    /// `--page-size` is the caller.
    public static func parsePageSize(_ raw: String) -> PageSize? {
        switch normalized(raw) {
        case "a3": .a3
        case "a4": .a4
        case "a5": .a5
        case "b5", "iso-b5": .b5
        case "letter", "us-letter", "usletter": .usLetter
        case "half-letter", "letter-half", "us-letter-half", "usletterhalf",
             "statement": .usLetterHalf
        case "legal", "us-legal", "uslegal": .usLegal
        case "tabloid", "ledger": .tabloid
        default: nil
        }
    }

    /// `portrait` / `landscape`, case- and separator-insensitive.
    public static func parseOrientation(_ raw: String) -> Orientation? {
        Orientation(rawValue: normalized(raw))
    }

    /// Lowercases, trims, and folds spaces and underscores to hyphens so
    /// `US Letter`, `us_letter` and `us-letter` all name the same paper.
    private static func normalized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "_", with: "-")
            .replacingOccurrences(of: " ", with: "-")
    }

    /// A single length in inches (`1in`, `1.5 in`) or points (`72pt`), or a
    /// bare number read as points. Negative and non-finite values are rejected.
    public static func parseLength(_ raw: String) -> Double? {
        let text = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return nil }

        let pointsPerUnit: Double
        var number = text
        if text.hasSuffix("in") {
            pointsPerUnit = 72
            number = String(text.dropLast(2))
        } else if text.hasSuffix("pt") {
            pointsPerUnit = 1
            number = String(text.dropLast(2))
        } else {
            pointsPerUnit = 1
        }

        guard let value = Double(number.trimmingCharacters(in: .whitespaces)),
              value.isFinite, value >= 0 else { return nil }
        return value * pointsPerUnit
    }
}
