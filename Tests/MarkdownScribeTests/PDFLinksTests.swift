//
//  PDFLinksTests.swift
//  MarkdownScribe
//
//  The pure half of PDF links: reading the script's report, and distributing
//  links and destinations over pages. What WebKit actually reports is
//  `PDFLinkMeasurementTests`; what lands in the file is covered there and in
//  `PDFAssemblerTests`.
//

#if canImport(CoreGraphics)

import CoreGraphics
import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF link layout")
struct PDFLinksTests {

    private let pages = [
        PDFPaginator.Page(offset: 0, height: 600),
        PDFPaginator.Page(offset: 600, height: 580),
        PDFPaginator.Page(offset: 1180, height: 300)
    ]

    private func measured(links: [PDFLinks.Link],
                          anchors: [String: CGPoint] = [:]) -> PDFLinks.Measured {
        PDFLinks.Measured(links: links, anchors: anchors)
    }

    // MARK: - Layout

    @Test func linkRectLandsOnItsPageInSliceCoordinates() {
        let link = PDFLinks.Link(target: .url(URL(string: "https://example.com")!),
                                 rects: [CGRect(x: 20, y: 700, width: 80, height: 14)])
        let layout = PDFLinks.layout(measured(links: [link]), pages: pages, contentWidth: 468)

        #expect(layout.count == 3)
        #expect(layout[0].annotations.isEmpty)
        #expect(layout[1].annotations == [
            PDFLinks.Annotation(rect: CGRect(x: 20, y: 100, width: 80, height: 14),
                                target: link.target)
        ])
        #expect(layout[2].annotations.isEmpty)
    }

    /// One rect per line: a wrapped link is clickable on each line, and not
    /// across the space between them.
    @Test func eachLineOfAWrappedLinkIsItsOwnAnnotation() {
        let link = PDFLinks.Link(target: .anchor("a"),
                                 rects: [CGRect(x: 300, y: 40, width: 160, height: 14),
                                         CGRect(x: 0, y: 58, width: 90, height: 14)])
        let layout = PDFLinks.layout(measured(links: [link], anchors: ["a": CGPoint(x: 0, y: 900)]),
                                     pages: pages, contentWidth: 468)
        #expect(layout[0].annotations.map(\.rect) == link.rects)
    }

    /// A hard cut through content taller than the page can split a line; each
    /// side keeps the part of the link it actually shows.
    @Test func aRectAcrossAPageCutIsClippedOntoBothPages() {
        let link = PDFLinks.Link(target: .url(URL(string: "https://example.com")!),
                                 rects: [CGRect(x: 10, y: 590, width: 50, height: 20)])
        let layout = PDFLinks.layout(measured(links: [link]), pages: pages, contentWidth: 468)

        #expect(layout[0].annotations.map(\.rect) == [CGRect(x: 10, y: 590, width: 50, height: 10)])
        #expect(layout[1].annotations.map(\.rect) == [CGRect(x: 10, y: 0, width: 50, height: 10)])
    }

    @Test func aRectOutsideTheColumnIsClippedToIt() {
        let link = PDFLinks.Link(target: .url(URL(string: "https://example.com")!),
                                 rects: [CGRect(x: 440, y: 10, width: 60, height: 14)])
        let layout = PDFLinks.layout(measured(links: [link]), pages: pages, contentWidth: 468)
        #expect(layout[0].annotations.map(\.rect) == [CGRect(x: 440, y: 10, width: 28, height: 14)])
    }

    @Test func destinationGoesOnThePageContainingTheTarget() {
        let link = PDFLinks.Link(target: .anchor("later"),
                                 rects: [CGRect(x: 0, y: 10, width: 50, height: 14)])
        let layout = PDFLinks.layout(
            measured(links: [link], anchors: ["later": CGPoint(x: 0, y: 1250)]),
            pages: pages, contentWidth: 468)

        #expect(layout[0].destinations.isEmpty)
        #expect(layout[1].destinations.isEmpty)
        #expect(layout[2].destinations == [
            PDFLinks.Destination(name: "later", point: CGPoint(x: 0, y: 70))
        ])
        // The link itself stays where its text is.
        #expect(layout[0].annotations.count == 1)
    }

    /// A page's window is half-open: a target exactly at a break belongs to
    /// the page it opens, which is where a heading starting a page is seen.
    @Test func targetExactlyOnABreakBelongsToTheFollowingPage() {
        let layout = PDFLinks.layout(
            measured(links: [PDFLinks.Link(target: .anchor("top"),
                                           rects: [CGRect(x: 0, y: 0, width: 5, height: 5)])],
                     anchors: ["top": CGPoint(x: 0, y: 600)]),
            pages: pages, contentWidth: 468)
        #expect(layout[1].destinations.map(\.point) == [CGPoint(x: 0, y: 0)])
    }

    @Test func targetPastTheEndGoesOnTheLastPage() {
        let layout = PDFLinks.layout(
            measured(links: [PDFLinks.Link(target: .anchor("end"),
                                           rects: [CGRect(x: 0, y: 0, width: 5, height: 5)])],
                     anchors: ["end": CGPoint(x: 0, y: 1480)]),
            pages: pages, contentWidth: 468)
        #expect(layout[2].destinations.map(\.point) == [CGPoint(x: 0, y: 300)])
    }

    @Test func noPagesMeansNoLayout() {
        #expect(PDFLinks.layout(PDFLinks.Measured(), pages: [], contentWidth: 468).isEmpty)
    }

    // MARK: - Reading the measurement

    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [String: Any] {
        ["x": x, "y": y, "width": w, "height": h]
    }

    @Test func measurementIsScaledToPoints() {
        let raw: [String: Any] = [
            "links": [["anchor": "s", "rects": [rect(40, 80, 120, 20)]]],
            "anchors": ["s": ["x": 8.0, "y": 400.0]]
        ]
        let result = PDFLinks.measured(from: raw, scale: 0.75)
        #expect(result.links == [PDFLinks.Link(target: .anchor("s"),
                                               rects: [CGRect(x: 30, y: 60, width: 90, height: 15)])])
        #expect(result.anchors == ["s": CGPoint(x: 6, y: 300)])
    }

    @Test(arguments: [
        "https://example.com/page", "http://example.com", "mailto:someone@example.com",
        "tel:+15555550100", "x-devonthink-item://ABC"
    ])
    func linkableURLsAreKept(_ href: String) {
        let raw: [String: Any] = ["links": [["url": href, "rects": [rect(0, 0, 10, 10)]]]]
        #expect(PDFLinks.measured(from: raw).links.count == 1)
    }

    /// What a relative link resolves to in either kind of render, plus the
    /// page-scoped schemes.
    @Test(arguments: [
        "file:///Users/someone/chapter-2.md", "about:blank", "applewebdata://x/chapter-2.md",
        "javascript:void(0)", "data:text/plain,hi", "blob:https://example.com/1",
        "FILE:///shouting", "chapter-2.md", ""
    ])
    func unlinkableURLsAreDropped(_ href: String) {
        let raw: [String: Any] = ["links": [["url": href, "rects": [rect(0, 0, 10, 10)]]]]
        #expect(PDFLinks.measured(from: raw).links.isEmpty)
    }

    @Test func anchorLinkWithoutAReportedTargetIsDropped() {
        let raw: [String: Any] = ["links": [["anchor": "missing", "rects": [rect(0, 0, 10, 10)]]]]
        #expect(PDFLinks.measured(from: raw).links.isEmpty)
    }

    /// Every destination written must have a link into it.
    @Test func anchorsNothingLinksToAreDropped() {
        let raw: [String: Any] = [
            "links": [["anchor": "kept", "rects": [rect(0, 0, 10, 10)]],
                      ["anchor": "unseen", "rects": [rect(0, 0, 0, 10)]]],
            "anchors": ["kept": ["x": 0.0, "y": 1.0], "unseen": ["x": 0.0, "y": 2.0]]
        ]
        let result = PDFLinks.measured(from: raw)
        #expect(result.links.map(\.target) == [.anchor("kept")])
        #expect(Array(result.anchors.keys) == ["kept"])
    }

    @Test func malformedEntriesAreDroppedRatherThanFailing() {
        let raw: [String: Any] = [
            "links": [
                ["url": "https://example.com", "rects": [["x": "nope"]]],
                ["rects": [rect(0, 0, 10, 10)]],
                ["url": "https://example.com", "rects": [rect(0, 0, 10, 10),
                                                          rect(0, 0, -1, 10),
                                                          ["x": Double.nan, "y": 0.0,
                                                           "width": 5.0, "height": 5.0]]]
            ],
            "anchors": ["bad": ["x": 1.0]]
        ]
        let result = PDFLinks.measured(from: raw)
        #expect(result.links.count == 1)
        #expect(result.links.first?.rects.count == 1)
        #expect(result.anchors.isEmpty)

        #expect(PDFLinks.measured(from: nil) == PDFLinks.Measured())
        #expect(PDFLinks.measured(from: "garbage") == PDFLinks.Measured())
    }
}

#endif
