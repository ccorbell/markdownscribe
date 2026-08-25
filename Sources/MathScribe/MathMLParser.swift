//
//  MathMLParser.swift
//  MathScribe
//

import Foundation

/// Errors thrown while parsing presentation MathML into a ``MathNode`` tree.
public enum MathMLParseError: Error, Equatable, Sendable {
    /// The input was not well-formed XML. Carries the parser's position.
    case malformedXML(line: Int, column: Int)
    /// The input contained no element to parse.
    case emptyDocument
    /// An element this parser does not (yet) understand was encountered.
    case unsupportedElement(String)
    /// A layout element had the wrong number of children (e.g. `<mfrac>` needs 2).
    case wrongChildCount(element: String, expected: Int, found: Int)
}

/// Parses presentation MathML into a ``MathNode`` tree.
///
/// This is the inverse of ``MathMLSerializer``: it deserializes the canonical text form
/// back into the editable object model, enabling MathML *import* and round-trip
/// validation of the serializer. It accepts either a bare fragment (a single rooted
/// element such as `<mfrac>…</mfrac>`) or a full `<math>…</math>` document, which it
/// unwraps.
///
/// Built on the event-based `XMLParser` (`NSXMLParser`) rather than `XMLDocument`, since
/// the latter is unavailable on iOS and this package is multiplatform.
///
/// Scope mirrors the serializer's element set; unrecognized elements throw
/// ``MathMLParseError/unsupportedElement(_:)``, which is intentional — it surfaces
/// coverage gaps as the notation set grows. The parser targets the compact MathML the
/// serializer emits; significant whitespace inside leaf elements is preserved verbatim.
public enum MathMLParser {

    /// Parses `mathML` into a ``MathNode``.
    ///
    /// - Throws: ``MathMLParseError`` for malformed XML, an empty document, an
    ///   unsupported element, or an element with the wrong child count.
    public static func parse(_ mathML: String) throws -> MathNode {
        let parser = XMLParser(data: Data(mathML.utf8))
        let builder = Builder()
        parser.delegate = builder

        let ok = parser.parse()
        if let error = builder.error {
            throw error
        }
        guard ok else {
            throw MathMLParseError.malformedXML(line: parser.lineNumber, column: parser.columnNumber)
        }
        guard let root = builder.root else {
            throw MathMLParseError.emptyDocument
        }
        return root
    }
}

/// One in-progress element while parsing. A reference type so that completed child
/// nodes can be appended to the parent frame still sitting on the stack.
private final class Frame {
    let name: String
    var text = ""
    var children: [MathNode] = []

    init(name: String) {
        self.name = name
    }
}

/// `XMLParser` delegate that folds the element stream into a ``MathNode`` tree.
private final class Builder: NSObject, XMLParserDelegate {
    private var stack: [Frame] = []
    private(set) var root: MathNode?
    private(set) var error: Error?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        stack.append(Frame(name: elementName))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard let frame = stack.popLast() else { return }
        do {
            let node = try makeNode(from: frame)
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                root = node
            }
        } catch {
            self.error = error
            parser.abortParsing()
        }
    }

    /// Constructs the ``MathNode`` for a completed element from its tag, text, and
    /// already-built children.
    private func makeNode(from frame: Frame) throws -> MathNode {
        switch frame.name {
        case "math":
            // The document wrapper: unwrap to its content.
            if frame.children.count == 1 { return frame.children[0] }
            return .row(frame.children)
        case "mn":
            return .number(frame.text)
        case "mi":
            return .identifier(frame.text)
        case "mo":
            return .op(frame.text)
        case "mrow":
            return .row(frame.children)
        case "mfrac":
            try require(frame, 2)
            return .fraction(numerator: frame.children[0], denominator: frame.children[1])
        case "msqrt":
            // An implicit row of multiple children is wrapped; a lone child passes through.
            if frame.children.count == 1 { return .sqrt(frame.children[0]) }
            return .sqrt(.row(frame.children))
        case "mroot":
            try require(frame, 2)
            return .root(radicand: frame.children[0], index: frame.children[1])
        case "msup":
            try require(frame, 2)
            return .superscript(base: frame.children[0], exponent: frame.children[1])
        case "msub":
            try require(frame, 2)
            return .subscripted(base: frame.children[0], sub: frame.children[1])
        case "munderover":
            try require(frame, 3)
            return .underOver(base: frame.children[0], under: frame.children[1], over: frame.children[2])
        default:
            throw MathMLParseError.unsupportedElement(frame.name)
        }
    }

    private func require(_ frame: Frame, _ count: Int) throws {
        guard frame.children.count == count else {
            throw MathMLParseError.wrongChildCount(
                element: frame.name,
                expected: count,
                found: frame.children.count
            )
        }
    }
}
