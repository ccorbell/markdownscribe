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

/// One attribute the parser saw and ``MathNode`` has no place to keep.
///
/// Reported rather than thrown: erroring would break documents that render correctly
/// today, and every one of these is a fidelity loss rather than a failure. A caller
/// that cares — a batch converter, a linter — can surface them; a live preview can
/// ignore them.
public struct MathMLUnmodelledAttribute: Sendable, Equatable {
    /// The element the attribute was written on, e.g. `mo`.
    public let element: String
    /// The attribute name, e.g. `stretchy`.
    public let name: String
    /// The attribute value as written.
    public let value: String

    public init(element: String, name: String, value: String) {
        self.element = element
        self.name = name
        self.value = value
    }

    /// A one-line diagnostic, e.g. `<mo stretchy="false">`.
    public var description: String {
        "<\(element) \(name)=\"\(value)\">"
    }
}

/// A parse together with what it could not keep.
public struct MathMLParse: Sendable, Equatable {
    /// The parsed expression.
    public let node: MathNode
    /// Attributes dropped on the way in, in document order. Empty for the markup
    /// ``MathMLSerializer`` itself produces.
    public let unmodelledAttributes: [MathMLUnmodelledAttribute]

    public init(node: MathNode, unmodelledAttributes: [MathMLUnmodelledAttribute] = []) {
        self.node = node
        self.unmodelledAttributes = unmodelledAttributes
    }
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
///
/// **Attributes outside the model are dropped, but never silently.** ``MathNode`` keeps
/// only the few attributes that carry meaning (`linethickness`, `width`, `columnalign`);
/// everything else an author wrote is reported through
/// ``parseReportingAttributes(_:)``. This matters because a dialect built on this parser
/// *rewrites* what it is given: `<mo stretchy="false">|</mo>` comes back out as
/// `<mo>|</mo>` and renders stretched. A consumer needing byte-exact author markup
/// wants a passthrough path instead.
public enum MathMLParser {

    /// Parses `mathML` into a ``MathNode``, discarding attribute diagnostics.
    ///
    /// - Throws: ``MathMLParseError`` for malformed XML, an empty document, an
    ///   unsupported element, or an element with the wrong child count.
    public static func parse(_ mathML: String) throws -> MathNode {
        try parseReportingAttributes(mathML).node
    }

    /// Parses `mathML`, keeping a record of every attribute the model could not carry.
    ///
    /// - Throws: ``MathMLParseError``, exactly as ``parse(_:)`` does. An unmodelled
    ///   attribute is *not* an error — it appears in
    ///   ``MathMLParse/unmodelledAttributes``.
    public static func parseReportingAttributes(_ mathML: String) throws -> MathMLParse {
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
        return MathMLParse(node: root, unmodelledAttributes: builder.unmodelled)
    }
}

/// One in-progress element while parsing. A reference type so that completed child
/// nodes can be appended to the parent frame still sitting on the stack.
private final class Frame {
    let name: String
    let attributes: [String: String]
    var text = ""
    var children: [MathNode] = []

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }
}

/// `XMLParser` delegate that folds the element stream into a ``MathNode`` tree.
private final class Builder: NSObject, XMLParserDelegate {
    private var stack: [Frame] = []
    private(set) var root: MathNode?
    private(set) var error: Error?
    private(set) var unmodelled: [MathMLUnmodelledAttribute] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        stack.append(Frame(name: elementName, attributes: attributeDict))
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

    /// Constructs the ``MathNode`` for a completed element from its tag, text,
    /// attributes, and already-built children.
    private func makeNode(from frame: Frame) throws -> MathNode {
        switch frame.name {
        case "math":
            // The document wrapper: `xmlns` and `display` are structure, not content —
            // the display style comes from the delimiter that matched, not from the
            // markup — so neither is reported as a loss.
            report(frame, modelled: ["xmlns", "display"])
            if frame.children.count == 1 { return frame.children[0] }
            return .row(frame.children)
        case "mn":
            report(frame)
            return .number(frame.text)
        case "mi":
            report(frame)
            return .identifier(frame.text)
        case "mo":
            report(frame)
            return .op(frame.text)
        case "mtext":
            report(frame)
            return .text(frame.text)
        case "mspace":
            report(frame, modelled: ["width"])
            guard let width = frame.attributes["width"].flatMap(MathLength.parse) else {
                // No width, or one in a form the model cannot hold. A space of no
                // stated width is MathML's own default of zero, and an unreadable
                // one has already been reported.
                if let raw = frame.attributes["width"] {
                    unmodelled.append(
                        MathMLUnmodelledAttribute(element: "mspace", name: "width", value: raw))
                }
                return .space(width: MathLength(0))
            }
            return .space(width: width)
        case "mrow":
            report(frame)
            return .row(frame.children)
        case "mfrac":
            report(frame, modelled: ["linethickness"])
            try require(frame, 2)
            // Only `0` is modelled; any other thickness is a presentational choice
            // the model does not carry, so it is reported and the rule stays on.
            var barred = true
            if let thickness = frame.attributes["linethickness"] {
                if Self.isZeroThickness(thickness) {
                    barred = false
                } else {
                    unmodelled.append(MathMLUnmodelledAttribute(
                        element: "mfrac", name: "linethickness", value: thickness))
                }
            }
            return .fraction(numerator: frame.children[0],
                             denominator: frame.children[1],
                             barred: barred)
        case "msqrt":
            report(frame)
            // An implicit row of multiple children is wrapped; a lone child passes through.
            if frame.children.count == 1 { return .sqrt(frame.children[0]) }
            return .sqrt(.row(frame.children))
        case "mroot":
            report(frame)
            try require(frame, 2)
            return .root(radicand: frame.children[0], index: frame.children[1])
        case "msup":
            report(frame)
            try require(frame, 2)
            return .superscript(base: frame.children[0], exponent: frame.children[1])
        case "msub":
            report(frame)
            try require(frame, 2)
            return .subscripted(base: frame.children[0], sub: frame.children[1])
        case "msubsup":
            report(frame)
            try require(frame, 3)
            return .subSuperscript(base: frame.children[0],
                                   sub: frame.children[1],
                                   sup: frame.children[2])
        case "munder":
            report(frame)
            try require(frame, 2)
            return .under(base: frame.children[0], under: frame.children[1])
        case "mover":
            report(frame)
            try require(frame, 2)
            return .over(base: frame.children[0], over: frame.children[1])
        case "munderover":
            report(frame)
            try require(frame, 3)
            return .underOver(base: frame.children[0], under: frame.children[1], over: frame.children[2])
        case "mtd":
            report(frame)
            // One cell, one node: a multi-part cell becomes a row, which is exactly
            // what the serializer emits and what keeps the cell division recoverable.
            if frame.children.count == 1 { return frame.children[0] }
            return .row(frame.children)
        case "mtr":
            report(frame)
            // Always a row, even for a single cell — `mtable` below reads the cell
            // division straight back out of it, so the shape has to be uniform.
            return .row(frame.children)
        case "mtable":
            report(frame, modelled: ["columnalign"])
            var alignment: [MathColumnAlignment] = []
            if let raw = frame.attributes["columnalign"] {
                let columns = raw.split(whereSeparator: \.isWhitespace)
                    .map { MathColumnAlignment(rawValue: String($0)) }
                if columns.allSatisfy({ $0 != nil }), !columns.isEmpty {
                    alignment = columns.compactMap { $0 }
                } else {
                    // A keyword outside the model (`decimalpoint`, say). Report it and
                    // fall back to the default rather than aligning some other way.
                    unmodelled.append(MathMLUnmodelledAttribute(
                        element: "mtable", name: "columnalign", value: raw))
                }
            }
            let rows: [[MathNode]] = frame.children.map { child in
                if case let .row(cells) = child { return cells }
                // A stray non-`mtr` child; treat it as a one-cell row rather than
                // dropping content.
                return [child]
            }
            return .table(rows: rows, alignment: alignment)
        default:
            throw MathMLParseError.unsupportedElement(frame.name)
        }
    }

    /// Records every attribute on `frame` that is not in `modelled`.
    ///
    /// Called from each branch rather than centrally so that "which attributes does
    /// this element actually model" is stated next to the code that reads them, and
    /// a new attribute cannot be added without deciding the question.
    private func report(_ frame: Frame, modelled: Set<String> = []) {
        guard !frame.attributes.isEmpty else { return }
        // `XMLParser` hands back a dictionary, so sort for a deterministic order.
        for name in frame.attributes.keys.sorted() where !modelled.contains(name) {
            unmodelled.append(MathMLUnmodelledAttribute(
                element: frame.name, name: name, value: frame.attributes[name] ?? ""))
        }
    }

    /// Whether a `linethickness` value means "no rule". Accepts a bare `0` and a
    /// zero in any unit, which is how the attribute is written in the wild.
    private static func isZeroThickness(_ value: String) -> Bool {
        MathLength.parse(value).map { $0.value == 0 } ?? false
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
