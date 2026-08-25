import Testing
@testable import MathScribe

struct MathMLParserTests {

    @Test func parsesLeafElements() throws {
        #expect(try MathMLParser.parse("<mn>2</mn>") == .number("2"))
        #expect(try MathMLParser.parse("<mi>x</mi>") == .identifier("x"))
        #expect(try MathMLParser.parse("<mo>+</mo>") == .op("+"))
    }

    @Test func decodesXMLEntitiesInTextContent() throws {
        #expect(try MathMLParser.parse("<mo>&lt;</mo>") == .op("<"))
        #expect(try MathMLParser.parse("<mo>&amp;</mo>") == .op("&"))
        #expect(try MathMLParser.parse("<mi>a&gt;b</mi>") == .identifier("a>b"))
    }

    @Test func unwrapsMathDocumentRoot() throws {
        let node = try MathMLParser.parse(
            "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\"><mn>1</mn></math>"
        )
        #expect(node == .number("1"))
    }

    // MARK: Round-trip

    @Test(arguments: MathSamples.all.map(\.node))
    func roundTripsFragment(_ node: MathNode) throws {
        let mathML = MathMLSerializer.mathML(for: node)
        #expect(try MathMLParser.parse(mathML) == node)
    }

    @Test(arguments: MathSamples.all.map(\.node))
    func roundTripsDocument(_ node: MathNode) throws {
        let document = MathMLSerializer.mathMLDocument(for: node)
        #expect(try MathMLParser.parse(document) == node)
    }

    // MARK: Errors

    /// `menclose` is presentational MathML the semantic model does not carry, and
    /// is not expected to — `PassthroughMathDialect` is the path for it. Throwing
    /// rather than degrading is what keeps coverage gaps visible.
    @Test func throwsOnUnsupportedElement() {
        #expect(throws: MathMLParseError.unsupportedElement("menclose")) {
            try MathMLParser.parse("<menclose notation=\"box\"><mi>x</mi></menclose>")
        }
    }

    @Test func reportsInnermostUnsupportedElementFirst() {
        // Parsing is bottom-up, so the deepest unsupported element surfaces first.
        #expect(throws: MathMLParseError.unsupportedElement("mstyle")) {
            try MathMLParser.parse("<menclose><mstyle><mi>x</mi></mstyle></menclose>")
        }
    }

    @Test func throwsOnWrongChildCount() {
        #expect(throws: MathMLParseError.wrongChildCount(element: "mfrac", expected: 2, found: 1)) {
            try MathMLParser.parse("<mfrac><mi>a</mi></mfrac>")
        }
    }

    @Test func throwsOnMalformedXML() {
        #expect(throws: MathMLParseError.self) {
            try MathMLParser.parse("<mfrac><mi>a</mi>")
        }
    }

    @Test func throwsOnEmptyInput() {
        #expect(throws: MathMLParseError.self) {
            try MathMLParser.parse("")
        }
    }
}
