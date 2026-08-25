//
//  MathMLSerializer.swift
//  MathScribe
//

/// Serializes a ``MathNode`` tree into presentation MathML.
///
/// This is the canonical text serialization of the object model. It emits MathML Core
/// presentation elements, which native WebKit engraves directly. ``MathMLParser`` is
/// its inverse, and round-trip tests over ``MathSamples`` hold the two to that.
///
/// Output is compact — no whitespace between elements — and deterministic: the same
/// tree always produces the same bytes. Attributes are emitted only when they differ
/// from MathML's own default, so the common shapes stay free of noise and a
/// round trip cannot accumulate redundant markup.
public enum MathMLSerializer {

    /// The MathML namespace URI, required on the root `<math>` element.
    public static let namespace = "http://www.w3.org/1998/Math/MathML"

    /// Serializes `node` to a presentation MathML fragment (no enclosing `<math>`).
    public static func mathML(for node: MathNode) -> String {
        switch node {
        case let .number(value):
            return "<mn>\(HTMLEscaping.text(value))</mn>"
        case let .identifier(name):
            return "<mi>\(HTMLEscaping.text(name))</mi>"
        case let .op(symbol):
            return "<mo>\(HTMLEscaping.text(symbol))</mo>"
        case let .text(content):
            return "<mtext>\(HTMLEscaping.text(content))</mtext>"
        case let .space(width):
            // Empty by definition, so the self-closing form is the honest one.
            return "<mspace width=\"\(HTMLEscaping.attribute(width.attributeValue))\"/>"
        case let .row(children):
            return "<mrow>\(children.map(mathML(for:)).joined())</mrow>"
        case let .fraction(numerator, denominator, barred):
            // `linethickness="0"` is the whole of what makes a binomial coefficient
            // look like one; a ruled fraction is the default and says nothing.
            let attributes = barred ? "" : " linethickness=\"0\""
            return "<mfrac\(attributes)>\(mathML(for: numerator))\(mathML(for: denominator))</mfrac>"
        case let .sqrt(radicand):
            return "<msqrt>\(mathML(for: radicand))</msqrt>"
        case let .root(radicand, index):
            return "<mroot>\(mathML(for: radicand))\(mathML(for: index))</mroot>"
        case let .superscript(base, exponent):
            return "<msup>\(mathML(for: base))\(mathML(for: exponent))</msup>"
        case let .subscripted(base, sub):
            return "<msub>\(mathML(for: base))\(mathML(for: sub))</msub>"
        case let .subSuperscript(base, sub, sup):
            return "<msubsup>\(mathML(for: base))\(mathML(for: sub))\(mathML(for: sup))</msubsup>"
        case let .under(base, under):
            return "<munder>\(mathML(for: base))\(mathML(for: under))</munder>"
        case let .over(base, over):
            return "<mover>\(mathML(for: base))\(mathML(for: over))</mover>"
        case let .underOver(base, under, over):
            return "<munderover>\(mathML(for: base))\(mathML(for: under))\(mathML(for: over))</munderover>"
        case let .table(rows, alignment):
            return table(rows: rows, alignment: alignment)
        }
    }

    /// `<mtable>` and its row/cell scaffolding.
    ///
    /// Every cell is serialized as one child of its `<mtd>`, so a multi-part cell
    /// arrives as an `<mrow>` — which is what lets ``MathMLParser`` recover the exact
    /// cell division on the way back rather than guessing where one cell ended.
    private static func table(rows: [[MathNode]], alignment: [MathColumnAlignment]) -> String {
        let attributes = alignment.isEmpty
            ? ""
            : " columnalign=\"\(alignment.map(\.rawValue).joined(separator: " "))\""
        var output = "<mtable\(attributes)>"
        for row in rows {
            output += "<mtr>"
            for cell in row {
                output += "<mtd>\(mathML(for: cell))</mtd>"
            }
            output += "</mtr>"
        }
        return output + "</mtable>"
    }

    /// Wraps `node`'s fragment in a complete, namespaced `<math>` element.
    ///
    /// - Parameters:
    ///   - node: The expression to serialize.
    ///   - displayBlock: When `true` (default) emits `display="block"` for
    ///     display-style layout; `false` yields inline style.
    public static func mathMLDocument(for node: MathNode, displayBlock: Bool = true) -> String {
        let display = displayBlock ? "block" : "inline"
        return "<math xmlns=\"\(namespace)\" display=\"\(display)\">\(mathML(for: node))</math>"
    }
}
