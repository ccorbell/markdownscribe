//
//  MathMLSerializer.swift
//  MathScribe
//

/// Serializes a ``MathNode`` tree into presentation MathML.
///
/// This is the canonical text serialization of the object model. It emits MathML Core
/// presentation elements, which native WebKit engraves directly. ``MathMLParser`` is
/// its inverse, and round-trip tests over ``MathSamples`` hold the two to that.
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
        case let .row(children):
            return "<mrow>\(children.map(mathML(for:)).joined())</mrow>"
        case let .fraction(numerator, denominator):
            return "<mfrac>\(mathML(for: numerator))\(mathML(for: denominator))</mfrac>"
        case let .sqrt(radicand):
            return "<msqrt>\(mathML(for: radicand))</msqrt>"
        case let .root(radicand, index):
            return "<mroot>\(mathML(for: radicand))\(mathML(for: index))</mroot>"
        case let .superscript(base, exponent):
            return "<msup>\(mathML(for: base))\(mathML(for: exponent))</msup>"
        case let .subscripted(base, sub):
            return "<msub>\(mathML(for: base))\(mathML(for: sub))</msub>"
        case let .underOver(base, under, over):
            return "<munderover>\(mathML(for: base))\(mathML(for: under))\(mathML(for: over))</munderover>"
        }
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
