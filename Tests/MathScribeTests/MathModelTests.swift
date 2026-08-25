import Testing
@testable import MathScribe

/// The elements added past the original ten, and the typed attributes that made
/// three of them reachable at all.
@Suite("Math model coverage")
struct MathModelTests {

    // MARK: Tier 1 — no attribute required

    @Test func textElement() {
        #expect(MathMLSerializer.mathML(for: .text("if")) == "<mtext>if</mtext>")
    }

    @Test func textKeepsItsSpacesWhereAnIdentifierWouldNot() throws {
        // `mtext` is prose: the spaces are content, and the parser must not trim
        // them or `\text{if } x` loses the gap it was written for.
        let node = try MathMLParser.parse("<mtext>if </mtext>")
        #expect(node == .text("if "))
    }

    @Test func subSuperscript() {
        #expect(
            MathMLSerializer.mathML(for: MathSamples.subSuperscript)
                == "<msubsup><mi>x</mi><mi>i</mi><mn>2</mn></msubsup>"
        )
    }

    @Test func under() {
        #expect(MathMLSerializer.mathML(for: MathSamples.limit).hasPrefix("<munder>"))
    }

    @Test func over() {
        #expect(MathMLSerializer.mathML(for: MathSamples.hat) == "<mover><mi>x</mi><mo>^</mo></mover>")
    }

    @Test func scriptElementsRequireExactChildCounts() {
        #expect(throws: MathMLParseError.wrongChildCount(element: "msubsup", expected: 3, found: 2)) {
            try MathMLParser.parse("<msubsup><mi>x</mi><mn>1</mn></msubsup>")
        }
        #expect(throws: MathMLParseError.wrongChildCount(element: "munder", expected: 2, found: 1)) {
            try MathMLParser.parse("<munder><mi>x</mi></munder>")
        }
    }

    // MARK: Tier 2 — fraction rule

    @Test func ruledFractionEmitsNoAttribute() {
        #expect(
            MathMLSerializer.mathML(for: MathSamples.fraction) == "<mfrac><mi>a</mi><mi>b</mi></mfrac>"
        )
    }

    @Test func unruledFractionIsWhatMakesABinomial() {
        #expect(
            MathMLSerializer.mathML(
                for: .fraction(numerator: .identifier("n"),
                               denominator: .identifier("k"),
                               barred: false))
                == "<mfrac linethickness=\"0\"><mi>n</mi><mi>k</mi></mfrac>"
        )
    }

    @Test func zeroThicknessIsReadBackInAnyUnit() throws {
        for written in ["0", "0em", "0px", "0.0em"] {
            let node = try MathMLParser.parse("<mfrac linethickness=\"\(written)\"><mi>n</mi><mi>k</mi></mfrac>")
            #expect(node == .fraction(numerator: .identifier("n"),
                                      denominator: .identifier("k"),
                                      barred: false),
                    "linethickness=\"\(written)\"")
        }
    }

    /// A thickness the model cannot carry keeps the rule *on* rather than guessing,
    /// and says so.
    @Test func otherThicknessesAreReportedNotGuessedAt() throws {
        let parsed = try MathMLParser.parseReportingAttributes(
            "<mfrac linethickness=\"3px\"><mi>n</mi><mi>k</mi></mfrac>")
        #expect(parsed.node == .fraction(numerator: .identifier("n"), denominator: .identifier("k")))
        #expect(parsed.unmodelledAttributes == [
            MathMLUnmodelledAttribute(element: "mfrac", name: "linethickness", value: "3px")
        ])
    }

    // MARK: Tier 2 — spacing

    @Test func spaceSerializesSelfClosingWithItsWidth() {
        #expect(MathMLSerializer.mathML(for: .space(width: .quad)) == "<mspace width=\"1em\"/>")
        #expect(MathMLSerializer.mathML(for: .space(width: .thin)) == "<mspace width=\"0.1667em\"/>")
        #expect(
            MathMLSerializer.mathML(for: .space(width: .negativeThin))
                == "<mspace width=\"-0.1667em\"/>"
        )
    }

    @Test func lengthFormattingIsStableAcrossWholeAndFractionalValues() {
        #expect(MathLength(1).attributeValue == "1em")
        #expect(MathLength(2).attributeValue == "2em")
        #expect(MathLength(0).attributeValue == "0em")
        #expect(MathLength(0.5).attributeValue == "0.5em")
        #expect(MathLength(-0.1667).attributeValue == "-0.1667em")
        #expect(MathLength(3, .px).attributeValue == "3px")
    }

    @Test func lengthParsesItsOwnOutput() {
        for length: MathLength in [.thin, .medium, .thick, .negativeThin, .quad, .qquad,
                                   MathLength(1.5, .ex), MathLength(12, .pt)] {
            #expect(MathLength.parse(length.attributeValue) == length,
                    "\(length.attributeValue)")
        }
    }

    @Test func lengthReadsRemWithoutMistakingItForEm() {
        #expect(MathLength.parse("2rem") == MathLength(2, .rem))
    }

    @Test func bareNumberIsReadAsEm() {
        #expect(MathLength.parse("1") == MathLength(1, .em))
    }

    @Test func lengthRejectsWhatItCannotCarry() {
        #expect(MathLength.parse("50%") == nil)
        #expect(MathLength.parse("thickmathspace") == nil)
        #expect(MathLength.parse("") == nil)
    }

    @Test func unreadableSpaceWidthIsReportedAndFallsBackToZero() throws {
        let parsed = try MathMLParser.parseReportingAttributes("<mspace width=\"thickmathspace\"/>")
        #expect(parsed.node == .space(width: MathLength(0)))
        #expect(parsed.unmodelledAttributes.count == 1)
        #expect(parsed.unmodelledAttributes.first?.name == "width")
    }

    // MARK: Tier 2 — tables

    @Test func matrixNeedsNoAlignmentAttribute() {
        #expect(
            MathMLSerializer.mathML(for: .table(rows: [[.identifier("a"), .identifier("b")]]))
                == "<mtable><mtr><mtd><mi>a</mi></mtd><mtd><mi>b</mi></mtd></mtr></mtable>"
        )
    }

    @Test func alignmentIsPerColumn() {
        #expect(
            MathMLSerializer.mathML(for: .table(rows: [[.identifier("x")]],
                                                alignment: [.right, .left]))
                == "<mtable columnalign=\"right left\"><mtr><mtd><mi>x</mi></mtd></mtr></mtable>"
        )
    }

    /// The cell division has to survive the round trip, including a cell holding
    /// several nodes — which is the case a naive `mtr` unpacking gets wrong.
    @Test func multiPartCellsStayOneCell() throws {
        let table = MathNode.table(rows: [
            [.row([.identifier("a"), .op("+"), .identifier("b")]), .identifier("c")],
            [.identifier("d")],
        ])
        #expect(try MathMLParser.parse(MathMLSerializer.mathML(for: table)) == table)
    }

    @Test func alignmentKeywordOutsideTheModelIsReportedAndIgnored() throws {
        let parsed = try MathMLParser.parseReportingAttributes(
            "<mtable columnalign=\"decimalpoint\"><mtr><mtd><mn>1</mn></mtd></mtr></mtable>")
        #expect(parsed.node == .table(rows: [[.number("1")]]))
        #expect(parsed.unmodelledAttributes.first?.name == "columnalign")
    }
}

/// The finding this phase was organised around: the parser used to bind the
/// attribute dictionary and never read it, so `MathMLDialect` silently rewrote
/// author markup. The loss is still real for anything outside the model — these
/// pin that it is at least *reported*.
@Suite("Unmodelled attribute reporting")
struct UnmodelledAttributeTests {

    @Test func canonicalMarkupLosesNothing() throws {
        for (title, node) in MathSamples.all {
            let parsed = try MathMLParser.parseReportingAttributes(
                MathMLSerializer.mathMLDocument(for: node))
            #expect(parsed.unmodelledAttributes.isEmpty, "\(title) round-trips clean")
        }
    }

    @Test func stretchyOverrideIsDroppedButReported() throws {
        let parsed = try MathMLParser.parseReportingAttributes("<mo stretchy=\"false\">|</mo>")
        #expect(parsed.node == .op("|"))
        #expect(parsed.unmodelledAttributes == [
            MathMLUnmodelledAttribute(element: "mo", name: "stretchy", value: "false")
        ])
    }

    @Test func theRewriteItselfIsWhatMakesThisMatter() throws {
        // Not a hypothetical: the same markup back out has lost the attribute.
        let out = try MathMLDialect().mathML(for: "<mo stretchy=\"false\">|</mo>", display: .inline)
        #expect(out.contains("<mo>|</mo>"))
        #expect(!out.contains("stretchy"))
    }

    @Test func passthroughIsTheAnswerToThat() throws {
        let out = try PassthroughMathDialect().mathML(for: "<mo stretchy=\"false\">|</mo>",
                                                      display: .inline)
        #expect(out.contains("stretchy=\"false\""))
    }

    @Test func mathRootAttributesAreStructureNotLoss() throws {
        let parsed = try MathMLParser.parseReportingAttributes(
            "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\"><mn>1</mn></math>")
        #expect(parsed.unmodelledAttributes.isEmpty)
    }

    @Test func severalAttributesReportInASortedOrder() throws {
        let parsed = try MathMLParser.parseReportingAttributes(
            "<mo lspace=\"0\" rspace=\"0\" stretchy=\"true\">+</mo>")
        #expect(parsed.unmodelledAttributes.map(\.name) == ["lspace", "rspace", "stretchy"])
    }

    @Test func theDialectSurfacesThemAsDiagnostics() throws {
        var diagnostics: [String] = []
        _ = try MathMLDialect().mathML(for: "<mo stretchy=\"false\">|</mo>",
                                       display: .inline,
                                       diagnostics: &diagnostics)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].contains("stretchy"))
    }

    @Test func aDialectWithNothingToReportSaysNothing() throws {
        var diagnostics: [String] = []
        _ = try PassthroughMathDialect().mathML(for: "<mo stretchy=\"false\">|</mo>",
                                                display: .inline,
                                                diagnostics: &diagnostics)
        #expect(diagnostics.isEmpty)
    }
}
