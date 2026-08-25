import Testing
@testable import MathScribe

struct MathMLSerializerTests {

    @Test func leafElements() {
        #expect(MathMLSerializer.mathML(for: .number("2")) == "<mn>2</mn>")
        #expect(MathMLSerializer.mathML(for: .identifier("x")) == "<mi>x</mi>")
        #expect(MathMLSerializer.mathML(for: .op("+")) == "<mo>+</mo>")
    }

    @Test func xmlEscapingInTextContent() {
        #expect(MathMLSerializer.mathML(for: .op("<")) == "<mo>&lt;</mo>")
        #expect(MathMLSerializer.mathML(for: .op("&")) == "<mo>&amp;</mo>")
        #expect(MathMLSerializer.mathML(for: .identifier("a>b")) == "<mi>a&gt;b</mi>")
    }

    @Test func fraction() {
        #expect(
            MathMLSerializer.mathML(for: MathSamples.fraction)
                == "<mfrac><mi>a</mi><mi>b</mi></mfrac>"
        )
    }

    @Test func squareRootWithSuperscript() {
        #expect(
            MathMLSerializer.mathML(for: MathSamples.root)
                == "<msqrt><mrow><msup><mi>x</mi><mn>2</mn></msup><mo>+</mo><mn>1</mn></mrow></msqrt>"
        )
    }

    @Test func sumWithLimits() {
        #expect(
            MathMLSerializer.mathML(for: MathSamples.sumWithLimits)
                == "<mrow><munderover><mo>∑</mo><mrow><mi>i</mi><mo>=</mo><mn>1</mn></mrow><mi>n</mi></munderover><mi>i</mi></mrow>"
        )
    }

    @Test func documentWrapsFragmentWithNamespace() {
        let document = MathMLSerializer.mathMLDocument(for: .number("1"))
        #expect(
            document
                == "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\"><mn>1</mn></math>"
        )
    }

    @Test func documentInlineDisplay() {
        let document = MathMLSerializer.mathMLDocument(for: .number("1"), displayBlock: false)
        #expect(document.contains("display=\"inline\""))
    }
}
