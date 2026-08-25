//
//  MeasurementScriptTests.swift
//  MarkdownScribe
//
//  Covers the half of the pagination engine written in JavaScript: which break
//  candidates WebKit is asked to offer for a laid-out document. The scoring of
//  those candidates is `PDFPaginatorTests`; this suite is about what reaches
//  the scorer in the first place.
//

#if canImport(WebKit)

import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF break measurement", .serialized)
struct MeasurementScriptTests {

    // MARK: - Atomic elements

    /// Every MathML token element (`mi`, `mo`, `mn`) computes as a block leaf,
    /// so without an explicit rule each one offers a break at its own bottom
    /// edge — candidates straight through the waist of an expression. A
    /// fraction cut horizontally is unreadable, and unlike a paragraph there is
    /// no line structure to cut along.
    @Test func noBreakIsOfferedInsideAMathExpression() throws {
        let math = MeasurementHarness.nestedFraction(depth: 4)
        let result = try MeasurementHarness.measure(
            html: MeasurementHarness.page("<p>before</p>\(math)<p>after</p>"),
            probeSelector: "math")

        let probe = try #require(result.probe, "the math element should have been found")
        #expect(probe.bottom - probe.top > 40,
                "the fixture has to be tall enough for an interior break to be possible")
        #expect(result.offsetsInsideProbe.isEmpty,
                "no break may fall inside the expression; got \(result.offsetsInsideProbe)")
    }

    /// The expression's trailing edge is still a legal break — making math
    /// atomic must not make it invisible to the paginator, or a document could
    /// never break after one.
    @Test func mathStillOffersItsTrailingEdge() throws {
        let math = MeasurementHarness.nestedFraction(depth: 3)
        let result = try MeasurementHarness.measure(
            html: MeasurementHarness.page("<p>before</p>\(math)<p>after</p>"),
            probeSelector: "math")

        let probe = try #require(result.probe)
        let atEdge = result.breaks.map(\.offset).contains { abs($0 - probe.bottom) < 1.5 }
        #expect(atEdge, "the bottom edge of the math should be a candidate")
    }

    /// `tagName` is uppercased only for HTML-namespace elements; SVG and MathML
    /// report their local name as authored, so the `ATOMIC` table's `SVG` entry
    /// never matched until the lookup was normalized.
    ///
    /// The symptom was not a break *through* an SVG — its children are not
    /// block leaves, so none were offered either way — but a missing one *after*
    /// it. Falling through the atomic branch, an `svg` computes `display:
    /// inline`, fails `isBlock`, and is skipped entirely: a lone illustration
    /// contributed no candidate at all, and the paginator had to reach back to
    /// whatever preceded it. That is what this asserts, since it is what
    /// actually changed.
    @Test func svgOffersItsTrailingEdge() throws {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="200" height="120">\
        <rect x="0" y="0" width="200" height="60" fill="black"/>\
        <rect x="0" y="60" width="200" height="60" fill="gray"/></svg>
        """
        let result = try MeasurementHarness.measure(
            html: MeasurementHarness.page("<p>before</p><div>\(svg)</div><p>after</p>"),
            probeSelector: "svg")

        let probe = try #require(result.probe)
        #expect(probe.bottom - probe.top > 40)
        #expect(result.breaks.map(\.offset).contains { abs($0 - probe.bottom) < 1.5 },
                "the bottom edge of the SVG should be a candidate")
        #expect(result.offsetsInsideProbe.isEmpty,
                "and nothing inside it; got \(result.offsetsInsideProbe)")
    }

    /// The subtree suppression is deliberately narrow. A table's rows are
    /// offered as break points on purpose — only foreign-namespace content
    /// (MathML, SVG) hides its interior — so a change to the atomic handling
    /// must not quietly make long tables unbreakable.
    @Test func tableRowsAreStillOfferedAsBreaks() throws {
        let rows = (1...12).map { "<tr><td>row \($0)</td></tr>" }.joined()
        let result = try MeasurementHarness.measure(
            html: MeasurementHarness.page("<table><tbody>\(rows)</tbody></table>"),
            probeSelector: "table")

        let probe = try #require(result.probe)
        #expect(!result.offsetsInsideProbe.isEmpty,
                "row gaps inside a table remain legal breaks")
        #expect(probe.bottom > probe.top)
    }

    // MARK: - Ordinary content still measures

    /// A guard on the harness itself as much as the script: if this went quiet,
    /// the assertions above would pass vacuously.
    @Test func paragraphsOfferOneBreakPerLine() throws {
        let prose = String(repeating: "word ", count: 120)
        let result = try MeasurementHarness.measure(
            html: MeasurementHarness.page("<p>\(prose)</p>"),
            probeSelector: "p")

        #expect(result.height > 0)
        #expect(result.breaks.count >= 4,
                "a wrapped paragraph should offer several line-level candidates")
    }
}

#endif
