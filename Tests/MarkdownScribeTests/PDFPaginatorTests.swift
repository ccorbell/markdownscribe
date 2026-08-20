//
//  PDFPaginatorTests.swift
//  MarkdownScribe
//

import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF pagination")
struct PDFPaginatorTests {

    // MARK: Covering the document

    @Test func shortDocumentIsOnePage() {
        let pages = PDFPaginator.paginate(contentHeight: 300, pageContentHeight: 648)
        #expect(pages == [PDFPaginator.Page(offset: 0, height: 300)],
                "A page is only as tall as the content it holds")
    }

    @Test func exactMultipleDoesNotEmitATrailingEmptyPage() {
        let pages = PDFPaginator.paginate(contentHeight: 1296, pageContentHeight: 648)
        #expect(pages.count == 2)
        #expect(pages.last?.end == 1296)
    }

    @Test func pagesAreContiguousAndCoverEverything() {
        let pages = PDFPaginator.paginate(contentHeight: 2000, pageContentHeight: 648,
                                          candidates: stride(from: 0.0, to: 2000, by: 23).map { $0 })
        #expect(pages.first?.offset == 0)
        #expect(pages.last?.end == 2000)
        for (a, b) in zip(pages, pages.dropFirst()) {
            #expect(a.end == b.offset, "No gaps and no overlaps between pages")
        }
        #expect(pages.allSatisfy { $0.height > 0 })
    }

    @Test func emptyOrDegenerateInputYieldsNoPages() {
        #expect(PDFPaginator.paginate(contentHeight: 0, pageContentHeight: 648).isEmpty)
        #expect(PDFPaginator.paginate(contentHeight: -5, pageContentHeight: 648).isEmpty)
        #expect(PDFPaginator.paginate(contentHeight: 500, pageContentHeight: 0).isEmpty)
    }

    // MARK: Breaking at candidates

    @Test func breaksAtTheLowestCandidateThatFits() {
        // Lines every 25pt; a 100pt page must stop at 100, not slice at 112.
        let candidates = stride(from: 25.0, through: 500, by: 25).map { $0 }
        let pages = PDFPaginator.paginate(contentHeight: 500, pageContentHeight: 112,
                                          candidates: candidates)
        #expect(pages[0] == PDFPaginator.Page(offset: 0, height: 100))
        #expect(pages[1] == PDFPaginator.Page(offset: 100, height: 100))
        #expect(pages.allSatisfy { $0.height <= 112 })
    }

    @Test func neverBreaksThroughAContentRun() {
        // The regression this whole type exists for: with 25pt lines and a
        // 792pt budget, naive slicing cuts line 32 in half.
        let lineHeight = 25.0
        let candidates = stride(from: lineHeight, through: 4000, by: lineHeight).map { $0 }
        let pages = PDFPaginator.paginate(contentHeight: 4000, pageContentHeight: 792,
                                          candidates: candidates)
        for page in pages.dropLast() {
            #expect(page.end.truncatingRemainder(dividingBy: lineHeight) == 0,
                    "Every break lands on a line boundary, not through a line")
        }
    }

    @Test func candidatesNeedNotBeSortedOrInRange() {
        let pages = PDFPaginator.paginate(contentHeight: 400, pageContentHeight: 150,
                                          candidates: [300, -20, 100, 9999, 200, .nan, 100])
        #expect(pages[0] == PDFPaginator.Page(offset: 0, height: 100))
        #expect(pages[1] == PDFPaginator.Page(offset: 100, height: 100))
        #expect(pages.last?.end == 400)
    }

    @Test func fallsBackToAHardCutWhenNothingFits() {
        // A 900pt image on a 648pt page: no legal break exists, so cut at the
        // budget rather than dropping the content or looping forever.
        let pages = PDFPaginator.paginate(contentHeight: 900, pageContentHeight: 648,
                                          candidates: [900])
        #expect(pages == [PDFPaginator.Page(offset: 0, height: 648),
                          PDFPaginator.Page(offset: 648, height: 252)])
    }

    @Test func candidateAtTheExactBudgetIsUsed() {
        let pages = PDFPaginator.paginate(contentHeight: 300, pageContentHeight: 100,
                                          candidates: [100, 200])
        #expect(pages.count == 3)
        #expect(pages[0].height == 100)
    }

    // MARK: Safety

    @Test func absurdDocumentsHitThePageLimitInsteadOfRunningAway() {
        let pages = PDFPaginator.paginate(contentHeight: 10_000_000, pageContentHeight: 100)
        #expect(pages.count == PDFPaginator.pageLimit,
                "A runaway paginator is the failure mode to avoid, not to hide")
    }

    // MARK: Geometry the paginator is fed

    @Test func contentBoxIsThePageInsetByItsMargins() {
        let setup = PDFPageSetup()  // US Letter, 1in
        #expect(setup.contentWidthPt == 612 - 144)
        #expect(setup.contentHeightPt == 792 - 144)
    }

    @Test func contentBoxStaysPositiveWhenMarginsSwallowThePage() {
        let setup = PDFPageSetup(pageSize: .usLetter, margins: .uniform(pt: 500))
        #expect(setup.contentWidthPt > 0)
        #expect(setup.contentHeightPt > 0)
    }
}

// MARK: - Break quality (spec §4)

@Suite("PDF break quality")
struct PDFBreakQualityTests {

    private typealias Break = PDFPaginator.Break
    private let penalty = PDFPaginator.Penalty.self

    /// Where the first page ends, which is what every scoring decision is
    /// ultimately about.
    private func firstBreak(_ breaks: [Break],
                            contentHeight: Double = 3000,
                            pageContentHeight: Double = 648) -> Double? {
        PDFPaginator.paginate(contentHeight: contentHeight,
                              pageContentHeight: pageContentHeight,
                              breaks: breaks).first?.end
    }

    // MARK: Scoring

    @Test func cleanGapSlightlyHigherBeatsMidParagraphAtTheBottom() {
        // 20pt of whitespace (cost 5) to avoid a mid-paragraph break (cost 10).
        let chosen = firstBreak([
            Break(offset: 628, penalty: PDFPaginator.Penalty.blockGap),
            Break(offset: 648, penalty: PDFPaginator.Penalty.insideParagraph)
        ])
        #expect(chosen == 628)
    }

    @Test func fillingThePageWinsWhenTheCleanGapIsFarTooHigh() {
        // 300pt of whitespace (cost 75) is not worth avoiding a 10-cost break.
        let chosen = firstBreak([
            Break(offset: 348, penalty: PDFPaginator.Penalty.blockGap),
            Break(offset: 648, penalty: PDFPaginator.Penalty.insideParagraph)
        ])
        #expect(chosen == 648)
    }

    @Test func headingIsNotStrandedAtTheBottomOfAPage() {
        // The heading ends at 640; taking it would leave the heading alone.
        // Backing up to the previous block gap costs 40pt of page — cheap
        // next to a stranded heading.
        let chosen = firstBreak([
            Break(offset: 608, penalty: PDFPaginator.Penalty.blockGap),
            Break(offset: 640, penalty: PDFPaginator.Penalty.afterHeading)
        ])
        #expect(chosen == 608, "A heading must not end a page")
    }

    @Test func widowsAndOrphansAreAvoided() {
        let chosen = firstBreak([
            Break(offset: 560, penalty: PDFPaginator.Penalty.insideParagraph),
            Break(offset: 645, penalty: PDFPaginator.Penalty.widowOrOrphan)
        ])
        #expect(chosen == 560)
    }

    @Test func headingIsNotSplitAcrossPages() {
        let chosen = firstBreak([
            Break(offset: 500, penalty: PDFPaginator.Penalty.insideParagraph),
            Break(offset: 646, penalty: PDFPaginator.Penalty.insideHeading)
        ])
        #expect(chosen == 500)
    }

    /// The penalties must stay ordered even if their values are retuned —
    /// that ordering is the actual contract.
    @Test func penaltyScaleIsOrdered() {
        #expect(PDFPaginator.Penalty.blockGap < PDFPaginator.Penalty.insideParagraph)
        #expect(PDFPaginator.Penalty.insideParagraph < PDFPaginator.Penalty.widowOrOrphan)
        #expect(PDFPaginator.Penalty.widowOrOrphan < PDFPaginator.Penalty.insideHeading)
        #expect(PDFPaginator.Penalty.insideHeading < PDFPaginator.Penalty.afterHeading)
    }

    /// A widow penalty is worth more than any whole page of whitespace, so it
    /// is effectively never taken when an alternative exists.
    @Test func severePenaltiesOutweighAnyAmountOfWhitespace() {
        let pageHeight = 648.0
        #expect(PDFPaginator.Penalty.widowOrOrphan
                > PDFPaginator.blankSpaceWeight * pageHeight)
    }

    // MARK: Mandatory breaks

    @Test func mandatoryBreakIsHonoredEvenWhenItWastesThePage() {
        let chosen = firstBreak([
            Break(offset: 100, isMandatory: true),
            Break(offset: 640, penalty: PDFPaginator.Penalty.blockGap)
        ])
        #expect(chosen == 100, "break-before: page is an instruction, not a preference")
    }

    @Test func earliestMandatoryBreakWins() {
        let chosen = firstBreak([
            Break(offset: 300, isMandatory: true),
            Break(offset: 100, isMandatory: true)
        ])
        #expect(chosen == 100)
    }

    @Test func mandatoryBreakBeyondTheBudgetDoesNotApplyToThisPage() {
        let pages = PDFPaginator.paginate(contentHeight: 3000, pageContentHeight: 648,
                                          breaks: [Break(offset: 900, isMandatory: true),
                                                   Break(offset: 640)])
        #expect(pages.first?.end == 640)
        #expect(pages.dropFirst().first?.end == 900, "…but it applies to the next one")
    }

    @Test func mandatoryBreakAtTheDocumentEndDoesNotAddABlankPage() {
        let pages = PDFPaginator.paginate(contentHeight: 500, pageContentHeight: 648,
                                          breaks: [Break(offset: 500, isMandatory: true)])
        #expect(pages == [PDFPaginator.Page(offset: 0, height: 500)])
    }

    // MARK: Fallbacks preserved from Phase 1

    @Test func hardCutsWhenNothingFits() {
        // One 900pt-tall object: no legal break inside the first page.
        let pages = PDFPaginator.paginate(contentHeight: 1500, pageContentHeight: 648,
                                          breaks: [Break(offset: 900)])
        #expect(pages.first == PDFPaginator.Page(offset: 0, height: 648),
                "Unpaginatable content is cut rather than dropped")
    }

    @Test func pageLimitStillCaps() {
        let pages = PDFPaginator.paginate(contentHeight: 10_000_000,
                                          pageContentHeight: 10, breaks: [])
        #expect(pages.count == PDFPaginator.pageLimit)
    }

    @Test func nonFinitePenaltiesAreIgnoredRatherThanPoisoningTheScore() {
        let chosen = firstBreak([
            Break(offset: 600, penalty: .nan),
            Break(offset: 640, penalty: PDFPaginator.Penalty.blockGap)
        ])
        #expect(chosen == 640)
    }

    @Test func pagesStillCoverTheDocumentExactly() {
        let breaks = stride(from: 20.0, to: 3000, by: 20).map {
            Break(offset: $0, penalty: $0.truncatingRemainder(dividingBy: 100) == 0
                  ? PDFPaginator.Penalty.blockGap : PDFPaginator.Penalty.insideParagraph)
        }
        let pages = PDFPaginator.paginate(contentHeight: 3000, pageContentHeight: 648,
                                          breaks: breaks)
        #expect(pages.first?.offset == 0)
        #expect(pages.last?.end == 3000)
        for (a, b) in zip(pages, pages.dropFirst()) {
            #expect(a.end == b.offset)
        }
        #expect(pages.allSatisfy { $0.height > 0 })
    }
}

// MARK: - Measurement decoding

@Suite("PDF measurement decoding")
struct PDFMeasurementDecodingTests {

    @Test func decodesOffsetsPenaltiesAndMandatoryFlags() {
        let raw: Any = [
            ["y": 100.0, "penalty": 0.0, "mandatory": false],
            ["y": 200.0, "penalty": 600.0, "mandatory": true]
        ]
        let breaks = PDFPaginator.breaks(fromMeasurement: raw)
        #expect(breaks == [PDFPaginator.Break(offset: 100, penalty: 0),
                           PDFPaginator.Break(offset: 200, penalty: 600, isMandatory: true)])
    }

    @Test func missingPenaltyDefaultsToACleanGap() {
        let breaks = PDFPaginator.breaks(fromMeasurement: [["y": 50.0]] as Any)
        #expect(breaks == [PDFPaginator.Break(offset: 50,
                                              penalty: PDFPaginator.Penalty.blockGap)])
    }

    @Test func malformedMeasurementIsDroppedRatherThanFailingTheExport() {
        #expect(PDFPaginator.breaks(fromMeasurement: nil).isEmpty)
        #expect(PDFPaginator.breaks(fromMeasurement: "nonsense").isEmpty)
        #expect(PDFPaginator.breaks(fromMeasurement: [["nope": 1.0]] as Any).isEmpty)
        #expect(PDFPaginator.breaks(fromMeasurement: [["y": Double.nan]] as Any).isEmpty)
    }
}
