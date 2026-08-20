//
//  PDFPageFurnitureTests.swift
//  MarkdownScribe
//

import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF page furniture")
struct PDFPageFurnitureTests {

    private let info = PDFDocumentInfo(title: "A Novel", author: "C. Corbell")

    private func footer(_ furniture: PDFPageFurniture,
                        page: Int, of count: Int = 10) -> String? {
        furniture.text(for: .footerCenter, pageIndex: page, pageCount: count,
                       documentInfo: info)
    }

    // MARK: Placeholders

    @Test func substitutesPageAndTotal() {
        let furniture = PDFPageFurniture(slots: [.footerCenter: "{page} of {pages}"])
        #expect(footer(furniture, page: 2) == "3 of 10")
    }

    @Test func substitutesTitleAndAuthor() {
        let furniture = PDFPageFurniture(slots: [.footerCenter: "{title} — {author}"])
        #expect(footer(furniture, page: 1) == "A Novel — C. Corbell")
    }

    @Test func unknownPlaceholdersPassThroughLiterally() {
        // A document may legitimately contain braces; losing them would be
        // worse than printing something the author can see and fix.
        let furniture = PDFPageFurniture(slots: [.footerCenter: "{page} {nope}"])
        #expect(footer(furniture, page: 1) == "2 {nope}")
    }

    @Test func absentMetadataSubstitutesEmptyRatherThanTheLiteral() {
        let furniture = PDFPageFurniture(slots: [.footerCenter: "{author}x"])
        #expect(furniture.text(for: .footerCenter, pageIndex: 1, pageCount: 3,
                               documentInfo: PDFDocumentInfo()) == "x")
    }

    @Test func slotThatResolvesToNothingDrawsNothing() {
        let furniture = PDFPageFurniture(slots: [.footerCenter: "{author}"])
        #expect(furniture.text(for: .footerCenter, pageIndex: 1, pageCount: 3,
                               documentInfo: PDFDocumentInfo()) == nil)
    }

    @Test func emptySlotsDrawNothing() {
        #expect(footer(PDFPageFurniture(slots: [.footerCenter: ""]), page: 1) == nil)
        #expect(footer(PDFPageFurniture(), page: 1) == nil)
        #expect(PDFPageFurniture.none.isEmpty)
    }

    // MARK: First-page suppression and offsets

    @Test func firstPageIsSuppressedByDefault() {
        let furniture = PDFPageFurniture.standard
        #expect(footer(furniture, page: 0) == nil, "A title page carries no number")
        #expect(footer(furniture, page: 1) == "2")
    }

    @Test func firstPageCanBeTurnedOn() {
        var furniture = PDFPageFurniture.standard
        furniture.showsOnFirstPage = true
        #expect(footer(furniture, page: 0) == "1")
    }

    @Test func startAtOffsetsEveryPage() {
        var furniture = PDFPageFurniture(slots: [.footerCenter: "{page} of {pages}"])
        furniture.startAt = 5
        furniture.showsOnFirstPage = true
        #expect(footer(furniture, page: 0, of: 3) == "5 of 7")
        #expect(footer(furniture, page: 2, of: 3) == "7 of 7",
                "{pages} is the last printed number, so 'of' stays coherent")
    }

    // MARK: Roman numerals

    @Test(arguments: [(1, "I"), (4, "IV"), (9, "IX"), (14, "XIV"), (40, "XL"),
                      (90, "XC"), (400, "CD"), (900, "CM"), (1990, "MCMXC"),
                      (2024, "MMXXIV"), (3999, "MMMCMXCIX")])
    func convertsRomanNumerals(_ value: Int, _ expected: String) {
        #expect(PDFPageFurniture.roman(value) == expected)
    }

    @Test func romanLowerAndUpperDiffer() {
        var furniture = PDFPageFurniture(slots: [.footerCenter: "{page}"],
                                         numbering: .romanLower)
        furniture.showsOnFirstPage = true
        #expect(footer(furniture, page: 3) == "iv")
        furniture.numbering = .romanUpper
        #expect(footer(furniture, page: 3) == "IV")
    }

    @Test(arguments: [0, -1, 4000, 100_000])
    func undefinedRomanValuesFallBackToArabic(_ value: Int) {
        #expect(PDFPageFurniture.roman(value) == nil)
        var furniture = PDFPageFurniture(slots: [.footerCenter: "{page}"],
                                         numbering: .romanUpper)
        furniture.startAt = value
        furniture.showsOnFirstPage = true
        #expect(footer(furniture, page: 0) == String(value),
                "Better a plain number than a blank corner")
    }

    // MARK: Slots

    @Test func everySlotResolvesIndependently() {
        var furniture = PDFPageFurniture(slots: [
            .headerLeft: "L", .headerCenter: "C", .headerRight: "R",
            .footerLeft: "l", .footerCenter: "c", .footerRight: "r"
        ])
        furniture.showsOnFirstPage = true
        for slot in PDFPageFurniture.Slot.allCases {
            #expect(furniture.text(for: slot, pageIndex: 0, pageCount: 1) != nil)
        }
    }

    @Test func headerAndFooterSlotsAreClassifiedCorrectly() {
        #expect(PDFPageFurniture.Slot.allCases.filter(\.isHeader).count == 3)
        #expect(PDFPageFurniture.Slot.headerLeft.isHeader)
        #expect(!PDFPageFurniture.Slot.footerRight.isHeader)
    }

    @Test func standardIsACenteredFooterNumberSuppressedOnPageOne() {
        let furniture = PDFPageFurniture.standard
        #expect(furniture.slots[.footerCenter] == "{page}")
        #expect(!furniture.showsOnFirstPage)
        #expect(furniture.text(for: .footerCenter, pageIndex: 0, pageCount: 3) == nil)
        #expect(furniture.text(for: .footerCenter, pageIndex: 1, pageCount: 3) == "2")
    }

    /// The slot's raw value is what a host persists a chosen position as, so
    /// it has to stay stable even though nothing parses it from a document any
    /// more.
    @Test func slotRawValuesRoundTrip() {
        for slot in PDFPageFurniture.Slot.allCases {
            #expect(PDFPageFurniture.Slot(rawValue: slot.rawValue) == slot)
        }
        #expect(PDFPageFurniture.Slot(rawValue: "footerCenter") == .footerCenter)
    }
}
