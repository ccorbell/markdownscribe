//
//  PDFPageSetupTests.swift
//  MarkdownScribe
//

import Foundation
import Testing
@testable import MarkdownScribe

@Suite("PDF page CSS generation")
struct PDFPageCSSTests {

    @Test func defaultsAreUSLetterWithOneInchMargins() {
        #expect(PDFPageSetup().pageCSS() == "@page { size: 612pt 792pt; margin: 72pt; }")
    }

    @Test func a4UsesItsOwnDimensions() {
        let setup = PDFPageSetup(pageSize: .a4)
        #expect(setup.pageCSS() == "@page { size: 595pt 842pt; margin: 72pt; }")
    }

    @Test func customSizeAndMarginPassThrough() {
        let setup = PDFPageSetup(pageSize: .custom(widthPt: 400, heightPt: 650),
                                 margins: .uniform(pt: 36))
        #expect(setup.pageCSS() == "@page { size: 400pt 650pt; margin: 36pt; }")
    }

    @Test func fractionalValuesKeepTheirDecimals() {
        let setup = PDFPageSetup(pageSize: .custom(widthPt: 306.5, heightPt: 396),
                                 margins: .uniform(pt: 54.5))
        #expect(setup.pageCSS() == "@page { size: 306.5pt 396pt; margin: 54.5pt; }")
    }

    @Test func sizeExposesPointDimensions() {
        #expect(PDFPageSetup.PageSize.usLetter.widthPt == 612)
        #expect(PDFPageSetup.PageSize.usLetter.heightPt == 792)
        #expect(PDFPageSetup.PageSize.a4.widthPt == 595)
        #expect(PDFPageSetup.PageSize.a4.heightPt == 842)
        #expect(PDFPageSetup.PageSize.custom(widthPt: 10, heightPt: 20).widthPt == 10)
        #expect(PDFPageSetup.PageSize.custom(widthPt: 10, heightPt: 20).heightPt == 20)
    }

    /// Every named size is stated portrait — taller than it is wide. A pair
    /// transposed at the source would otherwise only show up as landscape
    /// output nobody asked for.
    @Test("Named sizes are portrait",
          arguments: [PDFPageSetup.PageSize.a3, .a4, .a5, .b5,
                      .usLetter, .usLetterHalf, .usLegal, .tabloid])
    func namedSizesArePortrait(_ size: PDFPageSetup.PageSize) {
        #expect(size.heightPt > size.widthPt)
    }

    @Test func landscapeTransposesThePage() {
        let setup = PDFPageSetup(pageSize: .a4, orientation: .landscape)
        #expect(setup.widthPt == 842)
        #expect(setup.heightPt == 595)
        #expect(setup.pageSize.widthPt == 595, "The size itself stays portrait")
    }

    @Test func landscapeReachesTheContentBoxAndThePageCSS() {
        let setup = PDFPageSetup(pageSize: .usLetter, margins: .uniform(pt: 72),
                                 orientation: .landscape)
        #expect(setup.contentWidthPt == 792 - 144)
        #expect(setup.contentHeightPt == 612 - 144)
        #expect(setup.pageCSS() == "@page { size: 792pt 612pt; margin: 72pt; }")
    }

    @Test func portraitIsTheDefault() {
        #expect(PDFPageSetup().orientation == .portrait)
        #expect(PDFPageSetup().widthPt == 612)
    }
}

/// `parsePageSize` / `parseOrientation` exist for *commands* — `mdscribe`'s
/// flags. Page geometry never comes from a document.
@Suite("PDF page size parsing")
struct PDFPageSizeParsingTests {

    @Test(arguments: ["a4", "A4", " a4 "])
    func a4Spellings(_ raw: String) {
        #expect(PDFPageSetup.parsePageSize(raw) == .a4)
    }

    @Test(arguments: ["letter", "Letter", "us-letter", "US Letter", "usletter", "us_letter"])
    func letterSpellings(_ raw: String) {
        #expect(PDFPageSetup.parsePageSize(raw) == .usLetter)
    }

    @Test("Every offered size has a name",
          arguments: [("a3", PDFPageSetup.PageSize.a3), ("a5", .a5), ("b5", .b5),
                      ("legal", .usLegal), ("us-legal", .usLegal),
                      ("tabloid", .tabloid), ("ledger", .tabloid),
                      ("half-letter", .usLetterHalf), ("us-letter-half", .usLetterHalf)])
    func namedSizes(_ raw: String, _ expected: PDFPageSetup.PageSize) {
        #expect(PDFPageSetup.parsePageSize(raw) == expected)
    }

    @Test(arguments: ["foolscap", "", "  ", "a9"])
    func unknownNamesAreRejected(_ raw: String) {
        #expect(PDFPageSetup.parsePageSize(raw) == nil)
    }

    @Test(arguments: ["portrait", "Portrait", " LANDSCAPE "])
    func orientationsParse(_ raw: String) {
        #expect(PDFPageSetup.parseOrientation(raw) != nil)
    }

    @Test func unknownOrientationIsRejected() {
        #expect(PDFPageSetup.parseOrientation("sideways") == nil)
    }

    @Test("Lengths parse in inches, points, and bare numbers",
          arguments: [("1in", 72.0), ("2in", 144.0), ("0.5in", 36.0), ("1.5 in", 108.0),
                      ("72pt", 72.0), ("36 pt", 36.0), ("54", 54.0), ("0", 0.0),
                      ("1IN", 72.0)])
    func lengthParsing(_ raw: String, _ expected: Double) {
        #expect(PDFPageSetup.parseLength(raw) == expected)
    }

    @Test("Unparseable lengths are rejected rather than guessed",
          arguments: ["three furlongs", "", "in", "-1in", "abc pt", "1em"])
    func badLengthsAreRejected(_ raw: String) {
        #expect(PDFPageSetup.parseLength(raw) == nil)
    }
}

@Suite("PDF document info")
struct PDFDocumentInfoTests {

    @Test func readsTheFourFieldsFromFrontmatter() {
        let info = PDFDocumentInfo(frontmatterFields: [
            "title": "T", "author": "A", "subject": "S", "keywords": "k1, k2", "other": "x"
        ])
        #expect(info == PDFDocumentInfo(title: "T", author: "A", subject: "S", keywords: "k1, k2"))
    }

    @Test func blankAndMissingFieldsAreAbsent() {
        let info = PDFDocumentInfo(frontmatterFields: ["title": "T", "author": "   "])
        #expect(info.author == nil)
        #expect(info.subject == nil)
        #expect(info.title == "T")
    }

    @Test func metaTagsCoverEverythingButTitleAndEscapeValues() {
        let info = PDFDocumentInfo(title: "T", author: #"A "quoted" & <angled>"#,
                                   subject: "S", keywords: "k")
        let tags = info.metaTags()
        #expect(!tags.contains("name=\"title\""), "Title rides in the <title> element")
        #expect(tags.contains(#"<meta name="author" content="A &quot;quoted&quot; &amp; &lt;angled&gt;">"#))
        #expect(tags.contains(#"<meta name="subject" content="S">"#))
        #expect(tags.contains(#"<meta name="keywords" content="k">"#))
    }

    @Test func emptyInfoEmitsNoTags() {
        #expect(PDFDocumentInfo().metaTags().isEmpty)
    }
}
