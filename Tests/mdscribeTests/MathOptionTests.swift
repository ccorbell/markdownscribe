//
//  MathOptionTests.swift
//  mdscribe
//

import Foundation
import MarkdownScribe
import Testing
@testable import mdscribe

/// The error class as it reaches a stylesheet. Spelled out rather than reached
/// through `MathHTML`, which is internal to the library: what a CLI user styles is
/// the literal string.
private let errorClass = "math-error"

/// The rendered `<body>` only.
///
/// Matching the whole document would be meaningless here: the default stylesheet
/// ships rules for `.math-display` and `.math-error`, so a naive `contains` finds
/// them in the head whatever the body holds.
private func html(_ source: String, overrides: ExportOverrides = ExportOverrides()) throws -> String {
    let data = try OutputFormat.html.export(markdown: source,
                                            title: "t",
                                            overrides: overrides,
                                            onWarning: { _ in })
    let document = String(decoding: data, as: UTF8.self)
    guard let open = document.range(of: "<body>"),
          let close = document.range(of: "</body>") else { return document }
    return String(document[open.upperBound..<close.lowerBound])
}

@Suite("CLI math options")
struct MathOptionTests {

    private let laTeXBlock = "$$\n\\frac{a}{b}\n$$\n"
    private let mathMLBlock = "$$\n<mfrac><mi>a</mi><mi>b</mi></mfrac>\n$$\n"

    /// The whole point of the default: one document, either notation, no flag.
    @Test func autoIsTheDefaultAndTakesBothNotations() throws {
        #expect(try html(laTeXBlock).contains("<mfrac><mi>a</mi><mi>b</mi></mfrac>"))
        #expect(try html(mathMLBlock).contains("<mfrac><mi>a</mi><mi>b</mi></mfrac>"))
    }

    @Test func pinningTheDialectRejectsTheOtherNotation() throws {
        var overrides = ExportOverrides()
        overrides.mathDialect = .mathml
        let out = try html(laTeXBlock, overrides: overrides)
        #expect(out.contains(errorClass))
        #expect(out.contains("\\frac{a}{b}"), "the source stays visible")
    }

    @Test func passthroughChecksNothing() throws {
        var overrides = ExportOverrides()
        overrides.mathDialect = .passthrough
        let out = try html("$$\n<menclose><mi>x</mi></menclose>\n$$\n", overrides: overrides)
        #expect(out.contains("<menclose><mi>x</mi></menclose>"))
        #expect(!out.contains(errorClass))
    }

    @Test func everyChoiceProducesADialect() {
        for choice in ExportOverrides.MathDialectChoice.allCases {
            #expect(throws: Never.self) {
                try choice.dialect.mathML(for: "<mn>1</mn>", display: .block)
            }
        }
    }

    // MARK: Inline

    /// Off unless asked for: a manuscript full of prices should not need escaping.
    @Test func inlineMathIsOffByDefault() throws {
        #expect(!(try html("a $x$ b").contains("<math")))
    }

    @Test func inlineMathFlagTurnsItOn() throws {
        var overrides = ExportOverrides()
        overrides.inlineMath = true
        #expect(try html("a $x$ b", overrides: overrides).contains("display=\"inline\""))
    }

    /// An unflagged run must keep every default, which is what the optional in
    /// `ExportOverrides` is for.
    @Test func unflaggedRunKeepsTheDefaults() {
        let options = OutputFormat.renderOptions()
        #expect(options.mathBlocks)
        #expect(options.verseBlocks)
        #expect(options.definitionLists)
        #expect(!options.inlineMath)
    }
}
