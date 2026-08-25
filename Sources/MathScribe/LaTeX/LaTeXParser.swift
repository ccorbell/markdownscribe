//
//  LaTeXParser.swift
//  MathScribe
//

// `trimmingCharacters(in:)` on environment names only.
import Foundation

/// Parses LaTeX math source into a ``MathNode`` tree.
///
/// The counterpart to ``MathMLParser`` on the input side: both produce the same object
/// model, so everything downstream — serialization, pagination, a structured editor —
/// is written once. Recursive descent over ``LaTeXLexer``'s tokens, no dependencies,
/// no regular expressions.
///
/// **Display style is an input, not a later styling decision.** `\sum_{i=1}^{n}` sets
/// its limits above and below the operator in display style and beside it inline —
/// `<munderover>` against `<msubsup>`, two different elements. The parser therefore
/// takes the ``MathDisplay`` it is building for; a caller that gets this wrong
/// produces valid MathML that is set wrongly.
///
/// **Scope is deliberately bounded.** ``LaTeXSymbols`` covers the symbol commands;
/// the structural commands are the ones handled here. Font-variant commands
/// (`\mathbb`, `\mathcal`), `\newcommand`, colour, equation numbering and the
/// alignment environments are out, because each needs either a macro expander or an
/// attribute ``MathNode`` does not carry. `PassthroughMathDialect` remains the way to
/// render anything this will not.
public enum LaTeXParser {

    /// Parses `source` into an expression.
    ///
    /// - Parameters:
    ///   - source: LaTeX math-mode source, without delimiters.
    ///   - display: the style being built for. Affects limit placement on `\sum`,
    ///     `\lim` and the other movable-limit operators, and nothing else.
    /// - Throws: ``LaTeXParseError``, carrying the offset of the offending token.
    public static func parse(_ source: String, display: MathDisplay = .block) throws -> MathNode {
        let characters = Array(source)
        var parser = Parser(characters: characters,
                            tokens: LaTeXLexer.tokenize(characters),
                            display: display)
        let node = try parser.parseSequence(stopping: [])
        try parser.expectEndOfInput()
        guard case let .row(children) = node, children.isEmpty else { return node }
        throw LaTeXParseError(.emptyExpression, offset: 0)
    }
}

// MARK: - Parser

/// Recursive-descent state: the token stream, a cursor, and the display style that
/// decides limit placement.
private struct Parser {

    /// What ends the sequence currently being parsed. A sequence never consumes its
    /// own terminator — the caller that established it does, which is what keeps
    /// `\left … \right` and the environments able to check what actually closed them.
    struct Terminators: OptionSet {
        let rawValue: Int
        /// `}`
        static let groupClose = Terminators(rawValue: 1 << 0)
        /// `]`, for an optional argument such as `\sqrt[3]`.
        static let bracketClose = Terminators(rawValue: 1 << 1)
        /// `&` or `\\`, inside an environment.
        static let alignment = Terminators(rawValue: 1 << 2)
        /// `\right`
        static let right = Terminators(rawValue: 1 << 3)
        /// `\end`
        static let environmentEnd = Terminators(rawValue: 1 << 4)
    }

    let characters: [Character]
    let tokens: [LaTeXToken]
    let display: MathDisplay
    var index = 0

    init(characters: [Character], tokens: [LaTeXToken], display: MathDisplay) {
        self.characters = characters
        self.tokens = tokens
        self.display = display
    }

    // MARK: Cursor

    var current: LaTeXToken? { index < tokens.count ? tokens[index] : nil }

    /// Offset to blame when the source has run out: the end of the source.
    var endOffset: Int { characters.count }

    var currentOffset: Int { current?.offset ?? endOffset }

    mutating func advance() { index += 1 }

    mutating func expectEndOfInput() throws {
        if let token = current {
            throw LaTeXParseError(.unexpectedToken(describe(token)), offset: token.offset)
        }
    }

    // MARK: Sequences

    /// Parses a run of atoms up to (but not consuming) one of `stopping`.
    ///
    /// Collapses to the single node when there is exactly one, so `{x}` is an
    /// identifier rather than a row wrapping one — fewer `<mrow>`s in the output, and
    /// grouping braces leave no trace, which is what LaTeX means by them.
    mutating func parseSequence(stopping: Terminators) throws -> MathNode {
        var nodes: [MathNode] = []

        while let token = current {
            if try isTerminator(token, stopping: stopping) { break }
            nodes.append(try parseAtomWithScripts())
        }

        if current == nil, !stopping.isEmpty {
            throw LaTeXParseError(.unexpectedEnd(expected: expectation(for: stopping)),
                                  offset: endOffset)
        }
        return nodes.count == 1 ? nodes[0] : .row(nodes)
    }

    /// Whether `token` ends the current sequence. A closer that is *not* in `stopping`
    /// is an error rather than an atom: a stray `}` or a `\right` with no `\left` has
    /// to be reported, not silently rendered as a brace.
    private func isTerminator(_ token: LaTeXToken, stopping: Terminators) throws -> Bool {
        switch token.kind {
        case .groupClose:
            if stopping.contains(.groupClose) { return true }
            throw LaTeXParseError(.unmatchedGroupClose, offset: token.offset)
        case .other("]"):
            return stopping.contains(.bracketClose)
        case .alignmentTab:
            if stopping.contains(.alignment) { return true }
            throw LaTeXParseError(.unexpectedToken("&"), offset: token.offset)
        case .controlSequence("\\"):
            if stopping.contains(.alignment) { return true }
            throw LaTeXParseError(.unexpectedToken("\\\\"), offset: token.offset)
        case .controlSequence("right"):
            if stopping.contains(.right) { return true }
            throw LaTeXParseError(.unexpectedToken("\\right"), offset: token.offset)
        case .controlSequence("end"):
            if stopping.contains(.environmentEnd) { return true }
            throw LaTeXParseError(.unexpectedToken("\\end"), offset: token.offset)
        default:
            return false
        }
    }

    private func expectation(for stopping: Terminators) -> String {
        if stopping.contains(.groupClose) { return "}" }
        if stopping.contains(.bracketClose) { return "]" }
        if stopping.contains(.environmentEnd) { return "\\end" }
        if stopping.contains(.right) { return "\\right" }
        if stopping.contains(.alignment) { return "\\end" }
        return "the end of the expression"
    }

    // MARK: Atoms and scripts

    /// One atom together with any `^` / `_` attached to it.
    mutating func parseAtomWithScripts() throws -> MathNode {
        let atom = try parseAtom(greedyNumber: true)
        var sub: MathNode?
        var sup: MathNode?

        while let token = current {
            switch token.kind {
            case .subscriptMarker:
                guard sub == nil else {
                    throw LaTeXParseError(.doubleScript("subscript"), offset: token.offset)
                }
                advance()
                sub = try parseScriptArgument(marker: "_")
            case .superscriptMarker:
                guard sup == nil else {
                    throw LaTeXParseError(.doubleScript("superscript"), offset: token.offset)
                }
                advance()
                sup = try parseScriptArgument(marker: "^")
            default:
                return combine(atom, sub: sub, sup: sup)
            }
        }
        return combine(atom, sub: sub, sup: sup)
    }

    /// The single atom a `^` or `_` takes. Not greedy over digits, and it takes no
    /// scripts of its own: `x^12` is `x¹` then `2`, and `x^y^z` is an error in LaTeX
    /// too — braces are how a script gets a script.
    private mutating func parseScriptArgument(marker: String) throws -> MathNode {
        guard current != nil else {
            throw LaTeXParseError(.unexpectedEnd(expected: "a script after \(marker)"),
                                  offset: endOffset)
        }
        return try parseAtom(greedyNumber: false).node
    }

    /// Attaches the scripts, choosing stacked or side-set placement.
    private func combine(_ atom: Atom, sub: MathNode?, sup: MathNode?) -> MathNode {
        // The whole reason `display` is threaded through the parse.
        let stacked = atom.movesLimits && display == .block
        switch (sub, sup) {
        case (nil, nil):
            return atom.node
        case let (sub?, nil):
            return stacked
                ? .under(base: atom.node, under: sub)
                : .subscripted(base: atom.node, sub: sub)
        case let (nil, sup?):
            return stacked
                ? .over(base: atom.node, over: sup)
                : .superscript(base: atom.node, exponent: sup)
        case let (sub?, sup?):
            return stacked
                ? .underOver(base: atom.node, under: sub, over: sup)
                : .subSuperscript(base: atom.node, sub: sub, sup: sup)
        }
    }

    /// A node plus the one property scripts need from the thing they attach to.
    struct Atom {
        let node: MathNode
        var movesLimits = false
    }

    mutating func parseAtom(greedyNumber: Bool) throws -> Atom {
        guard let token = current else {
            throw LaTeXParseError(.unexpectedEnd(expected: "an expression"), offset: endOffset)
        }

        switch token.kind {
        case .groupOpen:
            advance()
            let content = try parseSequence(stopping: .groupClose)
            try consumeGroupClose()
            return Atom(node: content)

        case .groupClose:
            throw LaTeXParseError(.unmatchedGroupClose, offset: token.offset)

        case .digit:
            return Atom(node: .number(parseNumber(greedy: greedyNumber)))

        case let .letter(character):
            advance()
            return Atom(node: .identifier(String(character)))

        case let .other(character):
            advance()
            return Atom(node: .op(String(character)))

        case .superscriptMarker:
            throw LaTeXParseError(.unexpectedToken("^"), offset: token.offset)
        case .subscriptMarker:
            throw LaTeXParseError(.unexpectedToken("_"), offset: token.offset)
        case .alignmentTab:
            throw LaTeXParseError(.unexpectedToken("&"), offset: token.offset)

        case let .controlSequence(name):
            advance()
            return try parseCommand(name, at: token.offset)
        }
    }

    /// A digit run, optionally with an interior decimal point.
    ///
    /// The point has to be *followed* by a digit to join the number: in `x_1.` the
    /// period is punctuation ending a sentence, not part of the subscript.
    private mutating func parseNumber(greedy: Bool) -> String {
        guard case let .digit(first) = current?.kind else { return "" }
        advance()
        var digits = String(first)
        guard greedy else { return digits }

        while let token = current {
            if case let .digit(digit) = token.kind {
                digits.append(digit)
                advance()
            } else if case .other(".") = token.kind,
                      index + 1 < tokens.count,
                      case .digit = tokens[index + 1].kind {
                digits.append(".")
                advance()
            } else {
                break
            }
        }
        return digits
    }

    private mutating func consumeGroupClose() throws {
        guard case .groupClose = current?.kind else {
            throw LaTeXParseError(.unexpectedEnd(expected: "}"), offset: currentOffset)
        }
        advance()
    }

    // MARK: Commands

    mutating func parseCommand(_ name: String, at offset: Int) throws -> Atom {
        switch name {
        case "frac":
            let numerator = try parseArgument(for: name)
            let denominator = try parseArgument(for: name)
            return Atom(node: .fraction(numerator: numerator, denominator: denominator))

        case "binom":
            // A fraction with no rule, fenced. The parentheses are siblings inside the
            // row rather than a wrapper, so MathML stretches them to the stack.
            let top = try parseArgument(for: name)
            let bottom = try parseArgument(for: name)
            return Atom(node: .row([
                .op("("),
                .fraction(numerator: top, denominator: bottom, barred: false),
                .op(")"),
            ]))

        case "sqrt":
            if let degree = try parseOptionalArgument() {
                let radicand = try parseArgument(for: name)
                return Atom(node: .root(radicand: radicand, index: degree))
            }
            return Atom(node: .sqrt(try parseArgument(for: name)))

        case "text", "textrm", "mbox":
            // Raw source, not tokens: the whole point of `\text` is that what is
            // inside it is prose, where a `_` is an underscore and a space is a space.
            return Atom(node: .text(try parseRawBracedArgument(for: name)))

        case "left":
            return Atom(node: try parseFenced())

        case "begin":
            return Atom(node: try parseEnvironment(at: offset))

        default:
            if let width = Self.spacing[name] {
                return Atom(node: .space(width: width))
            }
            if let accent = Self.overAccents[name] {
                return Atom(node: .over(base: try parseArgument(for: name),
                                        over: .op(accent)))
            }
            if let accent = Self.underAccents[name] {
                return Atom(node: .under(base: try parseArgument(for: name),
                                         under: .op(accent)))
            }
            if let literal = Self.escapedLiterals[name] {
                return Atom(node: .op(literal))
            }
            if let symbol = LaTeXSymbols[name] {
                let node: MathNode = symbol.role == .identifier
                    ? .identifier(symbol.output)
                    : .op(symbol.output)
                return Atom(node: node, movesLimits: symbol.movesLimits)
            }
            throw LaTeXParseError(.unknownCommand(name), offset: offset)
        }
    }

    /// One mandatory argument: a braced group, or the single next atom.
    ///
    /// LaTeX's own rule, and the reason `\frac12` is one half: an argument is one
    /// *token*, and braces are how you make several tokens into one.
    private mutating func parseArgument(for command: String) throws -> MathNode {
        guard current != nil else {
            throw LaTeXParseError(.missingArgument(command: command), offset: endOffset)
        }
        return try parseAtom(greedyNumber: false).node
    }

    /// A `[…]` optional argument, if one is present.
    private mutating func parseOptionalArgument() throws -> MathNode? {
        guard case .other("[") = current?.kind else { return nil }
        advance()
        let content = try parseSequence(stopping: .bracketClose)
        guard case .other("]") = current?.kind else {
            throw LaTeXParseError(.unexpectedEnd(expected: "]"), offset: currentOffset)
        }
        advance()
        return content
    }

    /// The raw characters between a matching `{` and `}`, tokens ignored.
    private mutating func parseRawBracedArgument(for command: String) throws -> String {
        guard case .groupOpen = current?.kind, let open = current else {
            throw LaTeXParseError(.missingArgument(command: command), offset: currentOffset)
        }
        advance()

        var depth = 1
        while let token = current {
            switch token.kind {
            case .groupOpen:
                depth += 1
            case .groupClose:
                depth -= 1
                if depth == 0 {
                    advance()
                    // Between the braces, exclusive of both.
                    return String(characters[(open.offset + 1)..<token.offset])
                }
            default:
                break
            }
            advance()
        }
        throw LaTeXParseError(.unexpectedEnd(expected: "}"), offset: endOffset)
    }

    // MARK: \left … \right

    private mutating func parseFenced() throws -> MathNode {
        let open = try parseDelimiter(after: "\\left")
        let content = try parseSequence(stopping: .right)

        guard case .controlSequence("right") = current?.kind else {
            throw LaTeXParseError(.unexpectedEnd(expected: "\\right"), offset: currentOffset)
        }
        advance()
        let close = try parseDelimiter(after: "\\right")

        // Spliced, not nested. A stretchy `<mo>` sizes itself against its *siblings*
        // in the enclosing `<mrow>`, so wrapping the content in a row of its own would
        // leave the fences at text height around a tall expression.
        var parts: [MathNode] = []
        if let open { parts.append(.op(open)) }
        if case let .row(children) = content {
            parts.append(contentsOf: children)
        } else {
            parts.append(content)
        }
        if let close { parts.append(.op(close)) }
        return .row(parts)
    }

    /// The delimiter after `\left` or `\right`. `nil` for `.`, LaTeX's invisible
    /// fence, which is how a one-sided construct is written.
    private mutating func parseDelimiter(after command: String) throws -> String? {
        guard let token = current else {
            throw LaTeXParseError(.unexpectedEnd(expected: "a delimiter after \(command)"),
                                  offset: endOffset)
        }
        advance()

        switch token.kind {
        case .other("."):
            return nil
        case let .other(character) where Self.plainDelimiters.contains(character):
            return String(character)
        case let .controlSequence(name):
            if let delimiter = Self.commandDelimiters[name] { return delimiter }
            if let symbol = LaTeXSymbols[name], symbol.role == .op { return symbol.output }
            throw LaTeXParseError(.invalidDelimiter("\\" + name), offset: token.offset)
        default:
            throw LaTeXParseError(.invalidDelimiter(describe(token)), offset: token.offset)
        }
    }

    // MARK: Environments

    private mutating func parseEnvironment(at offset: Int) throws -> MathNode {
        let name = try parseRawBracedArgument(for: "begin")
            .trimmingCharacters(in: .whitespaces)
        guard let fences = Self.matrixEnvironments[name] else {
            throw LaTeXParseError(.unknownEnvironment(name), offset: offset)
        }

        var rows: [[MathNode]] = []
        var row: [MathNode] = []

        while true {
            row.append(try parseSequence(stopping: [.alignment, .environmentEnd]))

            guard let token = current else {
                throw LaTeXParseError(.unexpectedEnd(expected: "\\end{\(name)}"), offset: endOffset)
            }
            switch token.kind {
            case .alignmentTab:
                advance()
            case .controlSequence("\\"):
                advance()
                rows.append(row)
                row = []
            case .controlSequence("end"):
                advance()
                rows.append(row)
                let closing = try parseRawBracedArgument(for: "end")
                    .trimmingCharacters(in: .whitespaces)
                guard closing == name else {
                    throw LaTeXParseError(.mismatchedEnvironment(began: name, ended: closing),
                                          offset: token.offset)
                }
                return Self.fenced(table(from: rows), in: fences)
            default:
                throw LaTeXParseError(.unexpectedToken(describe(token)), offset: token.offset)
            }
        }
    }

    /// Drops the empty row a trailing `\\` leaves behind, which LaTeX also ignores.
    private func table(from rows: [[MathNode]]) -> MathNode {
        var rows = rows
        if let last = rows.last, last.count == 1, case .row(let cells) = last[0], cells.isEmpty {
            rows.removeLast()
        }
        return .table(rows: rows)
    }

    private static func fenced(_ table: MathNode, in fences: (String, String)?) -> MathNode {
        guard let (open, close) = fences else { return table }
        return .row([.op(open), table, .op(close)])
    }

    // MARK: Tables of the structural commands

    /// LaTeX's fixed-width spaces.
    static let spacing: [String: MathLength] = [
        ",": .thin, "thinspace": .thin,
        ":": .medium, ">": .medium, "medspace": .medium,
        ";": .thick, "thickspace": .thick,
        "!": .negativeThin, "negthinspace": .negativeThin,
        " ": MathLength(0.3333),
        "enspace": MathLength(0.5),
        "quad": .quad, "qquad": .qquad,
    ]

    /// Accents set above their base, via `<mover>`.
    static let overAccents: [String: String] = [
        "hat": "^", "widehat": "^",
        "tilde": "~", "widetilde": "~",
        "bar": "\u{AF}", "overline": "\u{203E}",
        "vec": "\u{2192}",
        "dot": "\u{2D9}", "ddot": "\u{A8}",
        "check": "\u{2C7}", "breve": "\u{2D8}",
        "acute": "\u{B4}", "grave": "\u{60}",
        "mathring": "\u{2DA}",
        "overbrace": "\u{23DE}",
    ]

    /// Accents set below their base, via `<munder>`.
    static let underAccents: [String: String] = [
        "underline": "\u{5F}",
        "underbrace": "\u{23DF}",
    ]

    /// Backslash-escaped characters that are literal in math mode.
    static let escapedLiterals: [String: String] = [
        "{": "{", "}": "}", "|": "‖",
        "%": "%", "&": "&", "#": "#", "_": "_", "$": "$",
    ]

    /// Characters that may follow `\left` / `\right` as themselves.
    static let plainDelimiters: Set<Character> = ["(", ")", "[", "]", "|", "/", "<", ">"]

    /// Control words that name a delimiter.
    static let commandDelimiters: [String: String] = [
        "{": "{", "}": "}", "|": "‖",
        "langle": "⟨", "rangle": "⟩",
        "lceil": "⌈", "rceil": "⌉",
        "lfloor": "⌊", "rfloor": "⌋",
        "uparrow": "↑", "downarrow": "↓",
        "Uparrow": "⇑", "Downarrow": "⇓",
        "backslash": "\\",
    ]

    /// The matrix environments and the fences they wrap their table in. `matrix`
    /// itself takes none. Centred columns are MathML's default, so none of these
    /// needs a `columnalign` — which is what puts them inside the floor.
    static let matrixEnvironments: [String: (String, String)?] = [
        "matrix": nil,
        "pmatrix": ("(", ")"),
        "bmatrix": ("[", "]"),
        "Bmatrix": ("{", "}"),
        "vmatrix": ("|", "|"),
        "Vmatrix": ("‖", "‖"),
    ]

    // MARK: Diagnostics

    func describe(_ token: LaTeXToken) -> String {
        switch token.kind {
        case let .controlSequence(name): return "\\" + name
        case .groupOpen: return "{"
        case .groupClose: return "}"
        case .superscriptMarker: return "^"
        case .subscriptMarker: return "_"
        case .alignmentTab: return "&"
        case let .digit(character): return String(character)
        case let .letter(character): return String(character)
        case let .other(character): return String(character)
        }
    }
}
