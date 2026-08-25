//
//  PDFPaginator.swift
//  MarkdownScribe
//

import Foundation

/// Chooses where a continuously-laid-out document is cut into pages.
///
/// This is the piece that makes `WKPDFConfiguration.rect` slicing usable.
/// Slicing at fixed page-height intervals bisects whatever line happens to
/// straddle the boundary — the top half of the glyphs ends one page and the
/// bottom half opens the next (measured; see `pdf-webkit-findings.md` §8). So
/// the renderer measures the document in JavaScript and hands the legal break
/// positions here, each carrying a *penalty* saying how bad a break there would
/// look; this type picks which ones to use.
///
/// Pure and synchronous by design: all the interesting behavior is decided
/// here, where it can be tested without WebKit.
enum PDFPaginator {

    /// A place the document *may* be cut, and how much we would rather not.
    struct Break: Equatable {
        /// Offset in CSS points from the top of the document.
        var offset: Double
        /// How undesirable this break is. Zero is ideal (a gap between
        /// blocks); larger is worse. See `Penalty` for the scale.
        var penalty: Double
        /// A CSS-requested `break-before: page` / `break-after: page`. Honored
        /// unconditionally — the author asked for it, so it is not weighed
        /// against anything.
        var isMandatory: Bool

        init(offset: Double, penalty: Double = 0, isMandatory: Bool = false) {
            self.offset = offset
            self.penalty = penalty
            self.isMandatory = isMandatory
        }
    }

    /// The penalty scale, shared with the measurement script (which assigns
    /// these values while walking the DOM — keep the two in step).
    ///
    /// The numbers are ordinal, not physical: what matters is their ratio to
    /// each other and to `blankSpaceWeight`, which converts leftover space on
    /// the page into the same currency.
    enum Penalty {
        /// A gap between two block elements. The break we actually want.
        static let blockGap: Double = 0
        /// Between two lines of the same paragraph. Legal and common; mildly
        /// worse than a block gap.
        static let insideParagraph: Double = 10
        /// Leaves fewer than two lines of a paragraph on one side of the
        /// break — a widow or an orphan.
        static let widowOrOrphan: Double = 200
        /// Splits a heading across two pages.
        static let insideHeading: Double = 400
        /// Leaves a heading as the last thing on a page, its content starting
        /// on the next. The worst of the ordinary cases.
        static let afterHeading: Double = 600
    }

    /// How much one point of unused space at the bottom of a page costs, in
    /// penalty units.
    ///
    /// Calibrated against `Penalty.insideParagraph` (10): at 0.25, giving up
    /// 40pt of page to reach a clean block gap exactly breaks even with taking
    /// a mid-paragraph break at the very bottom. Below ~40pt — a couple of
    /// lines — the clean gap wins; much beyond that, filling the page wins.
    /// That is the trade we want, and it keeps `widowOrOrphan` (200 ≈ 800pt)
    /// effectively absolute, since no page is that tall.
    static let blankSpaceWeight: Double = 0.25

    /// One page's window into the continuous layout, in CSS points measured
    /// from the top of the document.
    struct Page: Equatable {
        /// Distance from the document top to this page's first pixel.
        var offset: Double
        /// How much of the document this page shows. Never more than the
        /// page's content height; usually less, because we stop at a line
        /// boundary rather than filling exactly.
        var height: Double

        var end: Double { offset + height }
    }

    /// Refuses to emit more than this many pages. Pure defensive: a runaway
    /// paginator is exactly the failure mode observed from the print path, and
    /// silently producing a multi-gigabyte file is worse than an error.
    static let pageLimit = 2000

    /// Splits `contentHeight` points of document into pages of at most
    /// `pageContentHeight`, choosing the cheapest legal break for each page.
    ///
    /// For each page, among the breaks that fall inside the remaining budget,
    /// this minimizes `penalty + blankSpaceWeight × (budget − offset)` — so a
    /// clean gap a little higher up beats a mid-paragraph break at the very
    /// bottom, while a *lot* of trailing whitespace is still resisted. A
    /// mandatory break short-circuits the scoring entirely.
    ///
    /// When no break falls inside the budget — a single line, image, table row,
    /// or math expression taller than the page — the page is cut at exactly the
    /// budget. That content is genuinely unpaginatable at this page size, and a
    /// hard cut loses less than dropping it. Math reaches this path more readily
    /// than the rest now that it is atomic: a deeply nested expression offers no
    /// interior break by design, so one taller than the text block is cut rather
    /// than lost.
    static func paginate(contentHeight: Double,
                         pageContentHeight: Double,
                         breaks: [Break]) -> [Page] {
        guard contentHeight > 0, pageContentHeight > 0 else { return [] }

        let legal = breaks
            .filter { $0.offset.isFinite && $0.offset > 0 && $0.offset < contentHeight
                      && $0.penalty.isFinite }
            .sorted { $0.offset < $1.offset }

        var pages: [Page] = []
        var offset: Double = 0

        while offset < contentHeight, pages.count < pageLimit {
            let remaining = contentHeight - offset
            let budget = offset + pageContentHeight

            // A mandatory break inside the budget wins outright — but only if
            // there is real content after it, otherwise honoring it would emit
            // a trailing blank page.
            if let forced = legal.first(where: {
                $0.isMandatory && $0.offset > offset && $0.offset <= budget
            }), forced.offset < contentHeight {
                pages.append(Page(offset: offset, height: forced.offset - offset))
                offset = forced.offset
                continue
            }

            if remaining <= pageContentHeight {
                pages.append(Page(offset: offset, height: remaining))
                break
            }

            let candidates = legal.filter { $0.offset > offset && $0.offset <= budget }
            let chosen = candidates.min { lhs, rhs in
                cost(of: lhs, budget: budget) < cost(of: rhs, budget: budget)
            }
            let next = settled(chosen?.offset ?? budget, budget: budget)
            pages.append(Page(offset: offset, height: next - offset))
            offset = next
        }

        return pages
    }

    /// Rounds a break up to a whole point, without exceeding the page budget.
    ///
    /// Break offsets are fractional (a line bottom lands at 1860.390625), and a
    /// slice starting mid-point leaves a hairline of the *previous* page's
    /// content — most visibly the bottom row of an image — showing at the top
    /// of the next. Rounding up gives that partial row to the page whose
    /// content it belongs to. The shift is under one point, always into the gap
    /// that follows the break.
    private static func settled(_ offset: Double, budget: Double) -> Double {
        min(offset.rounded(.up), budget)
    }

    /// Convenience for callers (and tests) with no penalty information: every
    /// offset is an equally good break.
    static func paginate(contentHeight: Double,
                         pageContentHeight: Double,
                         candidates: [Double] = []) -> [Page] {
        paginate(contentHeight: contentHeight,
                 pageContentHeight: pageContentHeight,
                 breaks: candidates.map { Break(offset: $0) })
    }

    /// What breaking here would cost: how ugly the break is, plus how much
    /// page we would waste to get it.
    private static func cost(of candidate: Break, budget: Double) -> Double {
        candidate.penalty + blankSpaceWeight * (budget - candidate.offset)
    }

    // MARK: - Measurement

    /// Reads the measurement script's output back into `Break` values.
    ///
    /// Tolerant by construction: the script runs in a page we do not fully
    /// control, so anything malformed is dropped rather than failing the
    /// export. A document that measures to nothing still renders — as one
    /// hard-cut page per budget.
    ///
    /// - Parameter scale: converts the script's units into this type's. The
    ///   script reports **CSS pixels** (that is what `getClientRects` returns),
    ///   while everything here — page budgets, `blankSpaceWeight`'s
    ///   calibration, the whole-unit rounding in `settled` — is in **points**.
    ///   The renderer passes its `pageZoom`, which is exactly that ratio. The
    ///   default of 1 is for tests, which state offsets in points already.
    static func breaks(fromMeasurement raw: Any?, scale: Double = 1) -> [Break] {
        guard let entries = raw as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let offset = entry["y"] as? Double, offset.isFinite else { return nil }
            let penalty = (entry["penalty"] as? Double) ?? Penalty.blockGap
            let mandatory = (entry["mandatory"] as? Bool) ?? false
            return Break(offset: offset * scale,
                         penalty: penalty.isFinite ? penalty : Penalty.insideParagraph,
                         isMandatory: mandatory)
        }
    }

    /// JavaScript that measures the document and reports everything the
    /// paginator needs: total height, plus every legal break with a penalty
    /// describing how bad it would look.
    ///
    /// Per-*line* resolution is the point. An element's bounding box only tells
    /// us where a paragraph ends; `Range.getClientRects()` over its contents
    /// returns one rect per rendered line, which is the granularity a break has
    /// to respect. Elements that must not be split — images, table rows, code
    /// blocks, anything with `break-inside: avoid` — contribute only their
    /// trailing edge.
    ///
    /// The penalty constants here mirror `PDFPaginator.Penalty`.
    static let measurementScript = """
    (function () {
        var PENALTY = {
            blockGap: \(Penalty.blockGap),
            insideParagraph: \(Penalty.insideParagraph),
            widowOrOrphan: \(Penalty.widowOrOrphan),
            insideHeading: \(Penalty.insideHeading),
            afterHeading: \(Penalty.afterHeading)
        };

        var scrollOffset = window.scrollY || 0;
        var breaks = [];

        function add(bottom, penalty, mandatory) {
            if (isFinite(bottom)) {
                breaks.push({ y: bottom + scrollOffset, penalty: penalty,
                              mandatory: !!mandatory });
            }
        }

        // Headings, plus a definition-list term: blocks whose content leads
        // directly into what follows, so a break at their trailing edge
        // strands them from it.
        var HEADINGS = { H1: 1, H2: 1, H3: 1, H4: 1, H5: 1, H6: 1, DT: 1 };

        // Elements that are never split internally. `pre` and `table` are here
        // by policy (a bisected code block or table reads badly); `math` too,
        // since an expression cut through the waist is unreadable and has no
        // line structure to cut along; the rest are atomic in the layout sense.
        var ATOMIC = { IMG: 1, SVG: 1, CANVAS: 1, VIDEO: 1, IFRAME: 1, HR: 1,
                       TR: 1, PRE: 1, TABLE: 1, FIGURE: 1, MATH: 1 };

        // Atomic elements whose *descendants* must be suppressed as well.
        //
        // The walk below is a flat document-order list, so marking an element
        // atomic skips only that element — its children are still visited and
        // still offer breaks. For a `table` that is deliberate: the engine
        // offers the gaps between its rows. For MathML and SVG it is wrong.
        // Every MathML token element (`mi`, `mo`, `mn`) computes as a block
        // leaf, so without this each one contributes a break candidate through
        // the middle of the expression that contains it.
        var ATOMIC_SUBTREE = { MATH: 1, SVG: 1 };

        // `tagName` is uppercased only for elements in the HTML namespace.
        // MathML and SVG are foreign elements and report their local name as
        // authored — `math`, `svg` — so these tables have to be consulted
        // case-insensitively, or precisely the two entries that need them
        // never match.
        function tag(el) {
            return el.tagName.toUpperCase();
        }

        function isBlock(el) {
            var display = getComputedStyle(el).display;
            return display === 'block' || display === 'list-item'
                || display === 'table' || display === 'table-row'
                || display === 'flex' || display === 'grid';
        }

        // A block with no block-level children — the thing that actually owns
        // lines of text.
        function isLeafBlock(el) {
            for (var i = 0; i < el.children.length; i++) {
                if (isBlock(el.children[i])) { return false; }
            }
            return true;
        }

        // getClientRects() returns one rect per inline fragment, so a line with
        // inline markup yields several. Group them into lines by their bottom
        // edge.
        function lineBottoms(el) {
            var range = document.createRange();
            range.selectNodeContents(el);
            var rects = range.getClientRects();
            var bottoms = [];
            for (var i = 0; i < rects.length; i++) {
                if (rects[i].height <= 0) { continue; }
                var bottom = rects[i].bottom;
                var merged = false;
                for (var j = 0; j < bottoms.length; j++) {
                    if (Math.abs(bottoms[j] - bottom) < 1.5) {
                        bottoms[j] = Math.max(bottoms[j], bottom);
                        merged = true;
                        break;
                    }
                }
                if (!merged) { bottoms.push(bottom); }
            }
            bottoms.sort(function (a, b) { return a - b; });
            return bottoms;
        }

        var all = document.body.querySelectorAll('*');
        // The element whose subtree is currently being suppressed, if any.
        // Document order guarantees a node's descendants follow it immediately,
        // so one reference is enough to skip a whole subtree.
        var suppressing = null;

        for (var i = 0; i < all.length; i++) {
            var el = all[i];

            if (suppressing) {
                if (suppressing.contains(el)) { continue; }
                suppressing = null;
            }

            var style = getComputedStyle(el);
            if (style.display === 'none' || style.visibility === 'hidden') { continue; }

            var box = el.getBoundingClientRect();
            if (box.height <= 0) { continue; }

            // Author-requested breaks, honored unconditionally.
            if (style.breakBefore === 'page' || style.pageBreakBefore === 'always') {
                add(box.top, 0, true);
            }
            if (style.breakAfter === 'page' || style.pageBreakAfter === 'always') {
                add(box.bottom, 0, true);
            }

            var atomic = ATOMIC[tag(el)] === 1
                || style.breakInside === 'avoid' || style.pageBreakInside === 'avoid';
            if (atomic) {
                // Only the trailing edge is legal; nothing inside is offered.
                add(box.bottom, PENALTY.blockGap);
                if (ATOMIC_SUBTREE[tag(el)] === 1) { suppressing = el; }
                continue;
            }

            if (!isBlock(el) || !isLeafBlock(el)) { continue; }

            var heading = HEADINGS[tag(el)] === 1;
            var bottoms = lineBottoms(el);

            for (var k = 0; k < bottoms.length; k++) {
                var isLast = (k === bottoms.length - 1);
                if (isLast) {
                    // The gap after this block. Breaking here strands a
                    // heading if that is what this block was.
                    add(bottoms[k], heading ? PENALTY.afterHeading : PENALTY.blockGap);
                    continue;
                }
                var linesBefore = k + 1;
                var linesAfter = bottoms.length - linesBefore;
                var penalty = heading ? PENALTY.insideHeading : PENALTY.insideParagraph;
                if (linesBefore < 2 || linesAfter < 2) {
                    penalty = Math.max(penalty, PENALTY.widowOrOrphan);
                }
                add(bottoms[k], penalty);
            }
        }

        return {
            height: document.documentElement.scrollHeight,
            breaks: breaks
        };
    })();
    """
}
