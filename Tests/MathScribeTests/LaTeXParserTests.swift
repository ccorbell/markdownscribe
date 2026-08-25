import Testing
@testable import MathScribe

/// Convenience: parse and serialize in one step, which is what a dialect does and
/// what most of these assertions care about.
private func mathML(_ source: String, _ display: MathDisplay = .block) throws -> String {
    MathMLSerializer.mathML(for: try LaTeXParser.parse(source, display: display))
}

@Suite("LaTeX lexer")
struct LaTeXLexerTests {

    private func kinds(_ source: String) -> [LaTeXToken.Kind] {
        LaTeXLexer.tokenize(Array(source)).map(\.kind)
    }

    /// The one genuinely fiddly rule in lexing LaTeX.
    @Test func controlWordEndsAtTheFirstNonLetter() {
        #expect(kinds("\\alpha x") == [.controlSequence("alpha"), .letter("x")])
        #expect(kinds("\\alphax") == [.controlSequence("alphax")])
        #expect(kinds("\\alpha2") == [.controlSequence("alpha"), .digit("2")])
    }

    @Test func controlWordSwallowsTheWhitespaceThatEndedIt() {
        // Otherwise `\quad x` would carry a phantom space token between the two.
        #expect(kinds("\\quad   x") == [.controlSequence("quad"), .letter("x")])
    }

    /// A control *symbol* is one character, and that character may be a space —
    /// `\ ` is an interword space, so the whitespace rule above must not apply.
    @Test func controlSymbolIsExactlyOneCharacter() {
        #expect(kinds("\\,") == [.controlSequence(",")])
        #expect(kinds("\\\\") == [.controlSequence("\\")])
        #expect(kinds("\\ x") == [.controlSequence(" "), .letter("x")])
    }

    @Test func digitsAreLexedIndividually() {
        // The parser reassembles runs; the lexer must not, or `\frac12` is unreachable.
        #expect(kinds("12") == [.digit("1"), .digit("2")])
    }

    @Test func whitespaceIsNotSignificant() {
        #expect(kinds("a  +\n b") == [.letter("a"), .other("+"), .letter("b")])
    }

    @Test func commentsRunToEndOfLine() {
        #expect(kinds("a % note\nb") == [.letter("a"), .letter("b")])
        #expect(kinds("a \\% b") == [.letter("a"), .controlSequence("%"), .letter("b")])
    }

    @Test func offsetsPointIntoTheSource() {
        let tokens = LaTeXLexer.tokenize(Array("x + \\alpha"))
        #expect(tokens.map(\.offset) == [0, 2, 4])
    }
}

@Suite("LaTeX structure")
struct LaTeXStructureTests {

    @Test func atoms() throws {
        #expect(try mathML("x") == "<mi>x</mi>")
        #expect(try mathML("7") == "<mn>7</mn>")
        #expect(try mathML("+") == "<mo>+</mo>")
    }

    @Test func digitRunsBecomeOneNumber() throws {
        #expect(try mathML("120") == "<mn>120</mn>")
        #expect(try mathML("3.14") == "<mn>3.14</mn>")
    }

    /// A trailing period is punctuation, not part of the number.
    @Test func decimalPointNeedsADigitAfterIt() throws {
        #expect(try mathML("1.") == "<mrow><mn>1</mn><mo>.</mo></mrow>")
    }

    @Test func groupsCollapseToTheirSingleChild() throws {
        // `{x}` is grouping, and grouping should leave no trace in the output.
        #expect(try mathML("{x}") == "<mi>x</mi>")
        #expect(try mathML("{x+1}") == "<mrow><mi>x</mi><mo>+</mo><mn>1</mn></mrow>")
    }

    @Test func fraction() throws {
        #expect(try mathML("\\frac{a}{b}") == "<mfrac><mi>a</mi><mi>b</mi></mfrac>")
    }

    /// LaTeX's argument rule is per-token, which is why digits are lexed one by one.
    @Test func unbracedArgumentsTakeExactlyOneToken() throws {
        #expect(try mathML("\\frac12") == "<mfrac><mn>1</mn><mn>2</mn></mfrac>")
        #expect(try mathML("x^12") == "<mrow><msup><mi>x</mi><mn>1</mn></msup><mn>2</mn></mrow>")
    }

    @Test func roots() throws {
        #expect(try mathML("\\sqrt{x}") == "<msqrt><mi>x</mi></msqrt>")
        #expect(try mathML("\\sqrt[3]{x}") == "<mroot><mi>x</mi><mn>3</mn></mroot>")
    }

    @Test func binomialIsAnUnruledFractionInFences() throws {
        #expect(
            try mathML("\\binom{n}{k}")
                == "<mrow><mo>(</mo><mfrac linethickness=\"0\"><mi>n</mi><mi>k</mi></mfrac><mo>)</mo></mrow>"
        )
    }

    @Test func accents() throws {
        #expect(try mathML("\\hat{x}") == "<mover><mi>x</mi><mo>^</mo></mover>")
        #expect(try mathML("\\vec{v}") == "<mover><mi>v</mi><mo>→</mo></mover>")
        #expect(try mathML("\\underline{x}") == "<munder><mi>x</mi><mo>_</mo></munder>")
    }

    @Test func spacingCommands() throws {
        #expect(try mathML("\\quad") == "<mspace width=\"1em\"/>")
        #expect(try mathML("\\,") == "<mspace width=\"0.1667em\"/>")
        #expect(try mathML("\\!") == "<mspace width=\"-0.1667em\"/>")
    }

    // MARK: \text

    @Test func textTakesRawSourceNotTokens() throws {
        // The trailing space is the whole reason people write `\text{if }`.
        #expect(try mathML("\\text{if }") == "<mtext>if </mtext>")
    }

    @Test func textIsNotParsedAsMath() throws {
        // `_` inside prose is an underscore, and `\alpha` is not a symbol here.
        #expect(try mathML("\\text{a_b}") == "<mtext>a_b</mtext>")
    }

    @Test func textEscapesItsContentOnTheWayOut() throws {
        #expect(try mathML("\\text{a < b}") == "<mtext>a &lt; b</mtext>")
    }

    // MARK: Fences

    @Test func leftRightProducesSiblingFences() throws {
        // Spliced rather than nested: a stretchy `<mo>` sizes against its siblings,
        // so an extra `<mrow>` around the content would leave the fences short.
        #expect(
            try mathML("\\left(\\frac{a}{b}\\right)")
                == "<mrow><mo>(</mo><mfrac><mi>a</mi><mi>b</mi></mfrac><mo>)</mo></mrow>"
        )
    }

    @Test func multiPartFencedContentStaysFlat() throws {
        #expect(
            try mathML("\\left|a+b\\right|")
                == "<mrow><mo>|</mo><mi>a</mi><mo>+</mo><mi>b</mi><mo>|</mo></mrow>"
        )
    }

    @Test func namedDelimiters() throws {
        #expect(try mathML("\\left\\langle x\\right\\rangle")
                    == "<mrow><mo>⟨</mo><mi>x</mi><mo>⟩</mo></mrow>")
    }

    /// `\left.` is LaTeX's invisible fence, for a one-sided construct.
    @Test func periodIsAnInvisibleFence() throws {
        #expect(try mathML("\\left.x\\right|") == "<mrow><mi>x</mi><mo>|</mo></mrow>")
    }

    // MARK: Environments

    @Test func matrixEnvironment() throws {
        #expect(
            try mathML("\\begin{matrix}a & b \\\\ c & d\\end{matrix}")
                == "<mtable><mtr><mtd><mi>a</mi></mtd><mtd><mi>b</mi></mtd></mtr>"
                 + "<mtr><mtd><mi>c</mi></mtd><mtd><mi>d</mi></mtd></mtr></mtable>"
        )
    }

    @Test func matrixVariantsBringTheirOwnFences() throws {
        #expect(try mathML("\\begin{pmatrix}a\\end{pmatrix}").hasPrefix("<mrow><mo>(</mo>"))
        #expect(try mathML("\\begin{bmatrix}a\\end{bmatrix}").hasPrefix("<mrow><mo>[</mo>"))
        #expect(try mathML("\\begin{vmatrix}a\\end{vmatrix}").hasPrefix("<mrow><mo>|</mo>"))
        #expect(try mathML("\\begin{Bmatrix}a\\end{Bmatrix}").hasPrefix("<mrow><mo>{</mo>"))
    }

    @Test func trailingRowSeparatorIsIgnored() throws {
        // LaTeX ignores it too; without this a stray `\\` adds an empty row.
        let with = try mathML("\\begin{matrix}a \\\\ b \\\\\\end{matrix}")
        let without = try mathML("\\begin{matrix}a \\\\ b\\end{matrix}")
        #expect(with == without)
    }

    @Test func cellsMayHoldSeveralNodes() throws {
        #expect(
            try mathML("\\begin{matrix}a+b\\end{matrix}")
                == "<mtable><mtr><mtd><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow></mtd></mtr></mtable>"
        )
    }
}

@Suite("LaTeX scripts and limits")
struct LaTeXScriptTests {

    @Test func simpleScripts() throws {
        #expect(try mathML("x^2") == "<msup><mi>x</mi><mn>2</mn></msup>")
        #expect(try mathML("x_i") == "<msub><mi>x</mi><mi>i</mi></msub>")
    }

    @Test func bothScriptsInEitherOrder() throws {
        let expected = "<msubsup><mi>x</mi><mi>i</mi><mn>2</mn></msubsup>"
        #expect(try mathML("x_i^2") == expected)
        #expect(try mathML("x^2_i") == expected, "order of the markers is not significant")
    }

    /// The reason `MathDisplay` is a parser input rather than a styling decision
    /// applied afterwards: these are two different elements.
    @Test func movableLimitsStackInDisplayAndSitBesideInline() throws {
        #expect(try mathML("\\sum_{i=1}^{n}", .block).hasPrefix("<munderover>"))
        #expect(try mathML("\\sum_{i=1}^{n}", .inline).hasPrefix("<msubsup>"))
        #expect(try mathML("\\lim_{x \\to 0}", .block).hasPrefix("<munder>"))
        #expect(try mathML("\\lim_{x \\to 0}", .inline).hasPrefix("<msub>"))
    }

    /// Integrals are the exception: LaTeX sets their limits at the side even in
    /// display style, so "large operator" and "moves limits" are not the same property.
    @Test func integralsKeepTheirLimitsAtTheSide() throws {
        #expect(try mathML("\\int_0^1", .block).hasPrefix("<msubsup>"))
    }

    @Test func ordinarySymbolsNeverStack() throws {
        #expect(try mathML("x_1^2", .block).hasPrefix("<msubsup>"))
    }

    /// `\log_2` takes its script at the side; `\max_x` stacks. Both are upright
    /// multi-character identifiers, so only the limits property tells them apart.
    @Test func functionsDifferFromLimitFunctions() throws {
        #expect(try mathML("\\log_2", .block) == "<msub><mi>log</mi><mn>2</mn></msub>")
        #expect(try mathML("\\max_x", .block) == "<munder><mi>max</mi><mi>x</mi></munder>")
    }

    @Test func scriptTakesOneAtomAndNoScriptsOfItsOwn() {
        #expect(throws: LaTeXParseError.self) { try LaTeXParser.parse("x^y^z") }
        #expect(throws: LaTeXParseError.self) { try LaTeXParser.parse("x_1_2") }
    }

    @Test func bracesAreHowAScriptGetsAScript() throws {
        #expect(try mathML("x^{y^z}") == "<msup><mi>x</mi><msup><mi>y</mi><mi>z</mi></msup></msup>")
    }
}

@Suite("LaTeX symbols")
struct LaTeXSymbolTests {

    @Test func greekLettersAreIdentifiers() throws {
        #expect(try mathML("\\alpha") == "<mi>α</mi>")
        #expect(try mathML("\\Omega") == "<mi>Ω</mi>")
    }

    @Test func relationsAndOperatorsAreOperators() throws {
        #expect(try mathML("\\le") == "<mo>≤</mo>")
        #expect(try mathML("\\times") == "<mo>×</mo>")
        #expect(try mathML("\\to") == "<mo>→</mo>")
    }

    /// Multi-character `<mi>` is set upright by MathML Core, which is exactly the
    /// convention for a function name — so no `mathvariant` attribute is needed.
    @Test func functionNamesAreUprightIdentifiers() throws {
        #expect(try mathML("\\sin") == "<mi>sin</mi>")
    }

    @Test func escapedLiteralsSurvive() throws {
        #expect(try mathML("\\{") == "<mo>{</mo>")
        #expect(try mathML("\\%") == "<mo>%</mo>")
    }

    @Test func directlyTypedNonASCIILettersAreIdentifiersToo() throws {
        // An author who types α rather than \alpha gets the same node.
        #expect(try mathML("α") == "<mi>α</mi>")
    }

    @Test func everySymbolInTheTableParses() throws {
        for name in LaTeXSymbols.table.keys {
            #expect(throws: Never.self, "\\\(name)") {
                try LaTeXParser.parse("\\" + name)
            }
        }
    }
}

@Suite("LaTeX errors")
struct LaTeXErrorTests {

    private func reason(_ source: String) -> LaTeXParseError.Reason? {
        do {
            _ = try LaTeXParser.parse(source)
            return nil
        } catch let error as LaTeXParseError {
            return error.reason
        } catch {
            return nil
        }
    }

    @Test func unknownCommand() {
        #expect(reason("\\foo") == .unknownCommand("foo"))
    }

    @Test func missingArgument() {
        #expect(reason("\\frac{a}") == .missingArgument(command: "frac"))
    }

    @Test func unmatchedBraces() {
        #expect(reason("x}") == .unmatchedGroupClose)
        #expect(reason("{x") == .unexpectedEnd(expected: "}"))
    }

    @Test func scriptWithNothingToAttachTo() {
        #expect(reason("^2") == .unexpectedToken("^"))
    }

    @Test func unclosedFence() {
        #expect(reason("\\left( x") == .unexpectedEnd(expected: "\\right"))
    }

    @Test func strayRight() {
        #expect(reason("x \\right)") == .unexpectedToken("\\right"))
    }

    @Test func unknownEnvironment() {
        #expect(reason("\\begin{align}x\\end{align}") == .unknownEnvironment("align"))
    }

    @Test func mismatchedEnvironment() {
        #expect(
            reason("\\begin{matrix}x\\end{pmatrix}")
                == .mismatchedEnvironment(began: "matrix", ended: "pmatrix")
        )
    }

    @Test func alignmentTabOutsideAnEnvironment() {
        #expect(reason("a & b") == .unexpectedToken("&"))
    }

    /// The offset is the point of the error type: it points at the source the author
    /// actually wrote, unlike an `XMLParser` position against generated markup.
    @Test func offsetPointsAtTheOffendingToken() throws {
        let error = try #require(
            { () -> LaTeXParseError? in
                do { _ = try LaTeXParser.parse("x + \\foo") ; return nil }
                catch let error as LaTeXParseError { return error }
                catch { return nil }
            }()
        )
        #expect(error.offset == 4)
        #expect(error.description.contains("\\foo"))
    }

    @Test func emptySourceIsAnError() {
        #expect(reason("") == .emptyExpression)
        #expect(reason("   ") == .emptyExpression)
    }
}

@Suite("LaTeX dialects")
struct LaTeXDialectTests {

    @Test func laTeXDialectWrapsAndSetsDisplay() throws {
        let out = try LaTeXMathDialect().mathML(for: "\\frac{a}{b}", display: .block)
        #expect(out.hasPrefix("<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\">"))
        #expect(out.contains("<mfrac>"))
    }

    /// The dialect must hand `display` to the *parser*, not merely to the wrapper.
    @Test func dialectThreadsDisplayIntoTheParse() throws {
        let block = try LaTeXMathDialect().mathML(for: "\\sum_i", display: .block)
        let inline = try LaTeXMathDialect().mathML(for: "\\sum_i", display: .inline)
        #expect(block.contains("<munder>"))
        #expect(inline.contains("<msub>"))
    }

    @Test func autoDialectRoutesOnALeadingAngleBracket() throws {
        let dialect = AutoMathDialect()
        #expect(try dialect.mathML(for: "<mi>x</mi>", display: .inline).contains("<mi>x</mi>"))
        #expect(try dialect.mathML(for: "\\alpha", display: .inline).contains("<mi>α</mi>"))
    }

    @Test func leadingWhitespaceDoesNotConfuseTheRouting() throws {
        #expect(AutoMathDialect.looksLikeMathML("\n  <math><mn>1</mn></math>"))
        #expect(!AutoMathDialect.looksLikeMathML("  \\frac{a}{b}"))
    }

    /// A relation is not a leading `<`: the expression starts with its left operand.
    @Test func aLessThanRelationStillReadsAsLaTeX() throws {
        #expect(!AutoMathDialect.looksLikeMathML("a < b"))
        #expect(try AutoMathDialect().mathML(for: "a < b", display: .inline).contains("&lt;"))
    }

    @Test func autoDialectPassesDiagnosticsThrough() throws {
        var diagnostics: [String] = []
        _ = try AutoMathDialect().mathML(for: "<mo stretchy=\"false\">|</mo>",
                                         display: .inline,
                                         diagnostics: &diagnostics)
        #expect(diagnostics.count == 1)
    }

    /// Both notations reach the same object model, so the same expression written
    /// either way produces byte-identical markup.
    @Test func theTwoNotationsMeetInTheSameModel() throws {
        let fromLaTeX = try LaTeXParser.parse("\\frac{a}{b}")
        let fromMathML = try MathMLParser.parse("<mfrac><mi>a</mi><mi>b</mi></mfrac>")
        #expect(fromLaTeX == fromMathML)
    }
}
