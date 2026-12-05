//
//  TypographicPunctuation.swift
//  MarkdownScribe
//

import Foundation
import Markdown

/// Sets typographic punctuation in rendered prose: curly quotes in a language's
/// style, U+2019 apostrophes, `--` → en dash, `---` → em dash, `...` → ellipsis.
///
/// ## What converts, and what never does
///
/// Only `Text` content converts — paragraphs, headings, table cells, list items,
/// block quotes, link text and image alt text. Code spans and code blocks, raw
/// HTML, link destinations and titles, and anything a source pre-pass lifted out
/// (math, verse attributes) are never `Text`, so they come through as written. A
/// backslash-escaped `\"` or `\'` stays straight, which is the author's escape
/// hatch; so do `\-\-` and `\.\.\.`. Spacing is never touched, with one
/// exception: a style's `primaryInnerSpace`, which is inserted only where the
/// author left no whitespace of their own.
///
/// ## Why two parses
///
/// swift-markdown merges a backslash escape into the text around it, so once a
/// document is parsed, `\"` and `"` are the same character. cmark's own smart
/// punctuation *does* know the difference — it converts unescaped quotes,
/// dashes and ellipses and leaves escaped ones alone — but it only knows
/// English quotes, and it cannot tell an apostrophe from a closing single quote
/// (both are U+2019 in its output). So the document is parsed twice, with and
/// without cmark's smart option. The two trees have the same shape, and
/// aligning each `Text` run against its twin says exactly which curly character
/// came from an unescaped straight quote. Those are the only characters this
/// pass re-decides. Dashes and ellipses are taken from cmark as they are, and a
/// curly quote the author typed is never touched, because it is curly in both
/// parses.
///
/// If the trees ever disagree in shape, or a run fails to align, the run falls
/// back to converting its plain text directly. That keeps the output
/// deterministic and language-correct; it costs only the escape hatch, for that
/// run.
///
/// ## Pairing
///
/// Quotes pair within one block (a paragraph, heading, table cell…) across all
/// its inline markup, so `"*emphasis*"` pairs. A verse block is one scope
/// across all its lines. The rules are deterministic: an opening quote that is
/// never closed stays an opening quote, a closing quote with nothing to close
/// stays a closing quote, and no character is ever dropped.
///
/// A `'` is an apostrophe (always U+2019) between two word characters
/// (`I'm`), before a two-digit year (`'90s`), in `'n'` (`rock 'n' roll`), and
/// after a word when no single quote is open (`dogs'`). Known limits, accepted:
/// prime marks in measurements (`5'10"`) are set as quotes, and a
/// leading-apostrophe elision such as `'tis` is set as an opening quote.
public enum TypographicPunctuation {

    /// `text` with typographic punctuation, treating the whole string as prose:
    /// nothing in it is Markdown, so there are no escapes and every straight
    /// quote, `--`, `---` and `...` converts.
    ///
    /// For values that are set as visible text outside the document body —
    /// a title in a running head, PDF document properties.
    public static func converting(_ text: String, quotes: QuoteStyle = .english) -> String {
        var stream = Stream()
        stream.append(Stream.plainSlots(text), owner: 0)
        var state = PairingState()
        return stream.resolve(style: quotes, state: &state).first ?? ""
    }

    // MARK: - Documents

    /// Open-quote counts carried through a scope. A fresh value starts a scope;
    /// carrying one value across several parses joins them into one (the lines
    /// of a verse block).
    struct PairingState {
        var openDoubles = 0
        var openSingles = 0
    }

    /// Parses `source` with `punctuation` applied to its prose.
    ///
    /// - Parameter state: pairing state. When `carriesAcrossBlocks` is false
    ///   every block starts fresh, and `state` is left as the last block ended;
    ///   when true, every block continues from `state`.
    static func parse(_ source: String, options: ParseOptions,
                      punctuation: PunctuationStyle,
                      state: inout PairingState,
                      carriesAcrossBlocks: Bool = false) -> Document {
        let plain = Document(parsing: source, options: options.union(.disableSmartOpts))
        guard case let .typographic(style) = punctuation else { return plain }

        let smart = Document(parsing: source, options: options.subtracting(.disableSmartOpts))
        let plainTexts = TextCollector.strings(in: plain)
        let smartTexts = TextCollector.strings(in: smart)
        let shapesAgree = plainTexts.count == smartTexts.count

        var converter = DocumentConverter(style: style,
                                          carriesAcrossBlocks: carriesAcrossBlocks,
                                          slots: { index in
            guard shapesAgree,
                  let aligned = Stream.alignedSlots(plain: plainTexts[index],
                                                    smart: smartTexts[index])
            else { return Stream.plainSlots(plainTexts[index]) }
            return aligned
        })
        let converted = converter.convert(plain, state: &state)

        var rebuilder = TextReplacer(replacements: converted)
        return rebuilder.rebuild(plain) as? Document ?? plain
    }
}

// MARK: - Walking the document

/// Every `Text` string in depth-first order — the order `DocumentConverter`
/// numbers them in and `TextReplacer` consumes them in.
private struct TextCollector: MarkupWalker {
    var strings: [String] = []

    static func strings(in document: Document) -> [String] {
        var collector = TextCollector()
        collector.visit(document)
        return collector.strings
    }

    mutating func visitText(_ text: Text) {
        strings.append(text.string)
    }
}

/// Swaps each `Text` for its converted string, in depth-first order.
///
/// Deliberately not a `MarkupRewriter`. swift-markdown's tree is persistent, so
/// changing a node that still has a parent rebuilds every ancestor up to the
/// root — and the rewriter rebuilds each paragraph in place, copying the
/// document's whole child list once per paragraph. That made a novel-length
/// manuscript take seconds. Here each node is detached first, so it is a root
/// of its own and rebuilding it touches nothing above it; a subtree with no
/// changed text is reused whole.
private struct TextReplacer {
    let replacements: [String]
    private var index = 0

    init(replacements: [String]) {
        self.replacements = replacements
    }

    /// `markup` with its text replaced, or `nil` if nothing in it changed.
    mutating func rebuild(_ markup: Markup) -> Markup? {
        if let text = markup as? Text {
            defer { index += 1 }
            guard index < replacements.count, replacements[index] != text.string else { return nil }
            return Text(replacements[index])
        }
        guard markup.childCount > 0 else { return nil }

        var children: [Markup] = []
        children.reserveCapacity(markup.childCount)
        var changed = false
        for child in markup.children {
            if let rebuilt = rebuild(child) {
                children.append(rebuilt)
                changed = true
            } else {
                children.append(child.detachedFromParent)
            }
        }
        return changed ? markup.detachedFromParent.withUncheckedChildren(children) : nil
    }
}

/// Groups a document's `Text` runs into pairing scopes and resolves each one.
private struct DocumentConverter {
    let style: QuoteStyle
    let carriesAcrossBlocks: Bool
    let slots: (Int) -> [TypographicPunctuation.Slot]

    private var nextText = 0
    private var output: [Int: String] = [:]

    init(style: QuoteStyle, carriesAcrossBlocks: Bool,
         slots: @escaping (Int) -> [TypographicPunctuation.Slot]) {
        self.style = style
        self.carriesAcrossBlocks = carriesAcrossBlocks
        self.slots = slots
    }

    /// The converted string for every `Text` in `document`, in depth-first
    /// order.
    mutating func convert(_ document: Document,
                          state: inout TypographicPunctuation.PairingState) -> [String] {
        walkBlocks(document, state: &state)
        return (0..<nextText).map { output[$0] ?? "" }
    }

    /// A node holding inline content is one scope; anything else is a
    /// container of blocks to walk into.
    private mutating func walkBlocks(_ markup: Markup,
                                     state: inout TypographicPunctuation.PairingState) {
        if markup.children.contains(where: { $0 is InlineMarkup }) {
            var stream = Stream()
            for child in markup.children { appendInline(child, to: &stream) }
            if !carriesAcrossBlocks { state = .init() }
            resolve(stream, state: &state)
        } else {
            for child in markup.children { walkBlocks(child, state: &state) }
        }
    }

    private mutating func appendInline(_ markup: Markup, to stream: inout Stream) {
        switch markup {
        case is Text:
            stream.append(slots(nextText), owner: nextText)
            nextText += 1
        case is SoftBreak, is LineBreak:
            stream.appendSeparator()
        case is InlineCode, is InlineHTML, is SymbolLink:
            stream.appendOpaque()
        case let image as Image:
            // Alt text is its own scope — it is an attribute, not part of the
            // sentence around it — and the image is a word in that sentence.
            stream.appendOpaque()
            var alt = Stream()
            for child in image.children { appendInline(child, to: &alt) }
            var fresh = TypographicPunctuation.PairingState()
            resolve(alt, state: &fresh)
        default:
            // Emphasis, strong, strikethrough, links and anything else that
            // wraps inline content are transparent: quotes pair across them.
            for child in markup.children { appendInline(child, to: &stream) }
        }
    }

    private mutating func resolve(_ stream: Stream,
                                  state: inout TypographicPunctuation.PairingState) {
        for (owner, text) in stream.resolveByOwner(style: style, state: &state) {
            output[owner] = text
        }
    }
}

// MARK: - The stream

extension TypographicPunctuation {

    /// One position in a scope's stream.
    enum Slot: Equatable {
        /// A character that is set as it is.
        case literal(Unicode.Scalar)
        /// An unescaped straight `"` or `'`, to be decided.
        case straight(Unicode.Scalar)
    }
}

/// A pairing scope flattened into one sequence: the characters of its `Text`
/// runs, with line breaks as whitespace and code spans, raw HTML and images as
/// opaque word-like positions that emit nothing.
private struct Stream {

    typealias Slot = TypographicPunctuation.Slot

    private enum Position {
        case slot(Slot, owner: Int)
        case separator
        case opaque
    }

    private var positions: [Position] = []

    mutating func append(_ slots: [Slot], owner: Int) {
        positions.append(contentsOf: slots.map { .slot($0, owner: owner) })
        // A run that converts to nothing still needs an entry in the output.
        if slots.isEmpty { emptyOwners.append(owner) }
    }

    private var emptyOwners: [Int] = []

    mutating func appendSeparator() { positions.append(.separator) }
    mutating func appendOpaque() { positions.append(.opaque) }

    // MARK: Building slots

    /// Slots for plain prose: every straight quote is undecided, and dashes and
    /// ellipses are converted here by cmark's rules, so plain strings and parsed
    /// documents agree.
    static func plainSlots(_ text: String) -> [Slot] {
        let scalars = Array(text.unicodeScalars)
        var slots: [Slot] = []
        slots.reserveCapacity(scalars.count)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            switch scalar {
            case "\"", "'":
                slots.append(.straight(scalar))
                index += 1
            case "-", ".":
                var run = 0
                while index + run < scalars.count, scalars[index + run] == scalar { run += 1 }
                slots.append(contentsOf: (scalar == "-" ? dashes(run) : ellipses(run))
                    .map(Slot.literal))
                index += run
            default:
                slots.append(.literal(scalar))
                index += 1
            }
        }
        return slots
    }

    /// cmark's hyphen-run rule: all em dashes when the run divides by three,
    /// all en dashes when it divides by two, otherwise em dashes with one or two
    /// en dashes to finish. A single hyphen is a hyphen.
    private static func dashes(_ run: Int) -> [Unicode.Scalar] {
        guard run > 1 else { return ["-"] }
        let (em, en): (Int, Int)
        if run % 3 == 0 {
            (em, en) = (run / 3, 0)
        } else if run % 2 == 0 {
            (em, en) = (0, run / 2)
        } else if run % 3 == 2 {
            (em, en) = ((run - 2) / 3, 1)
        } else {
            (em, en) = ((run - 4) / 3, 2)
        }
        return Array(repeating: "\u{2014}", count: em) + Array(repeating: "\u{2013}", count: en)
    }

    /// Each run of three periods is an ellipsis; leftovers stay periods.
    private static func ellipses(_ run: Int) -> [Unicode.Scalar] {
        Array(repeating: "\u{2026}", count: run / 3) + Array(repeating: ".", count: run % 3)
    }

    /// Slots for a `Text` run, from its text without smart punctuation (`plain`)
    /// and with it (`smart`). Characters that differ are the ones cmark
    /// converted: a curly quote standing where `plain` has a straight one is an
    /// unescaped quote, and dashes and ellipses are taken from `smart` as they
    /// are. Everything else — escaped quotes, quotes the author typed curly —
    /// is identical in both and stays literal. `nil` if the two do not align.
    static func alignedSlots(plain: String, smart: String) -> [Slot]? {
        let plainScalars = Array(plain.unicodeScalars)
        let smartScalars = Array(smart.unicodeScalars)
        var slots: [Slot] = []
        slots.reserveCapacity(smartScalars.count)
        var p = 0
        var s = 0

        func plainHas(_ scalar: Unicode.Scalar, count: Int) -> Bool {
            p + count <= plainScalars.count
                && plainScalars[p..<(p + count)].allSatisfy { $0 == scalar }
        }

        while p < plainScalars.count, s < smartScalars.count {
            let original = plainScalars[p]
            let converted = smartScalars[s]
            if original == converted {
                slots.append(.literal(converted))
                p += 1
            } else if original == "\"" || original == "'",
                      ["\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}"].contains(converted) {
                slots.append(.straight(original))
                p += 1
            } else if converted == "\u{2013}", plainHas("-", count: 2) {
                slots.append(.literal(converted))
                p += 2
            } else if converted == "\u{2014}", plainHas("-", count: 3) {
                slots.append(.literal(converted))
                p += 3
            } else if converted == "\u{2026}", plainHas(".", count: 3) {
                slots.append(.literal(converted))
                p += 3
            } else {
                return nil
            }
            s += 1
        }
        return p == plainScalars.count && s == smartScalars.count ? slots : nil
    }

    // MARK: Resolving

    /// The converted text of each owner in the stream.
    func resolveByOwner(style: QuoteStyle,
                        state: inout TypographicPunctuation.PairingState) -> [Int: String] {
        let emitted = emit(style: style, state: &state)
        var byOwner: [Int: String] = [:]
        for owner in emptyOwners { byOwner[owner] = "" }
        for (index, position) in positions.enumerated() {
            if case let .slot(_, owner) = position {
                byOwner[owner, default: ""] += emitted[index]
            }
        }
        return byOwner
    }

    /// For a stream with a single owner `0`: its converted text.
    func resolve(style: QuoteStyle,
                 state: inout TypographicPunctuation.PairingState) -> [String] {
        let byOwner = resolveByOwner(style: style, state: &state)
        return [byOwner[0] ?? ""]
    }

    /// How a neighbouring position reads to a quote deciding which way it faces.
    private enum Neighbor {
        case space
        /// An opening bracket, a dash, or an opening quote: a quote after one
        /// opens.
        case opener
        case punctuation
        case word
    }

    private static let openers: Set<Unicode.Scalar> = [
        "(", "[", "{", "\u{2013}", "\u{2014}",
        "\u{201C}", "\u{2018}", "\u{201E}", "\u{201A}", "\u{00AB}", "\u{2039}"
    ]

    private static func classify(_ scalar: Unicode.Scalar) -> Neighbor {
        if scalar.properties.isWhitespace { return .space }
        if openers.contains(scalar) { return .opener }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return .punctuation
        default:
            // Letters, digits, marks — and the Private Use Area delimiters of a
            // pre-pass sentinel, which stands where a word (an expression) was.
            return .word
        }
    }

    private enum Decision {
        case open
        case close
        case apostrophe
    }

    /// Decides every straight quote, left to right, and returns what each
    /// position emits.
    private func emit(style: QuoteStyle,
                      state: inout TypographicPunctuation.PairingState) -> [String] {
        var emitted = [String](repeating: "", count: positions.count)
        var decisions = [Decision?](repeating: nil, count: positions.count)
        var forcedApostrophes = Set<Int>()

        func slot(_ index: Int) -> Slot? {
            guard positions.indices.contains(index), case let .slot(slot, _) = positions[index]
            else { return nil }
            return slot
        }

        func isWhitespace(_ index: Int) -> Bool {
            guard positions.indices.contains(index) else { return false }
            switch positions[index] {
            case .separator: return true
            case .opaque: return false
            case let .slot(slot, _):
                if case let .literal(scalar) = slot { return scalar.properties.isWhitespace }
                return false
            }
        }

        func neighbor(_ index: Int) -> Neighbor {
            guard positions.indices.contains(index) else { return .space }
            switch positions[index] {
            case .separator: return .space
            case .opaque: return .word
            case let .slot(.literal(scalar), _): return Self.classify(scalar)
            case .slot(.straight, _):
                // Behind us, a decided quote: an opener reads like an opening
                // bracket. Ahead of us, undecided: punctuation.
                return decisions[index] == .open ? .opener : .punctuation
            }
        }

        func isDigit(_ index: Int) -> Bool {
            guard case let .literal(scalar)? = slot(index) else { return false }
            return ("0"..."9").contains(scalar)
        }

        func isLetterN(_ index: Int) -> Bool {
            guard case let .literal(scalar)? = slot(index) else { return false }
            return scalar == "n" || scalar == "N"
        }

        for index in positions.indices {
            guard let current = slot(index) else { continue }
            guard case let .straight(quote) = current else {
                if case let .literal(scalar) = current { emitted[index] = String(scalar) }
                continue
            }

            let before = neighbor(index - 1)
            let after = neighbor(index + 1)
            let canOpen = after != .space && (before == .space || before == .opener)
            let canClose = before != .space && before != .opener
                && (after == .space || after == .punctuation || after == .opener)

            let decision: Decision
            if quote == "\"" {
                if canOpen {
                    decision = .open
                } else if canClose {
                    decision = .close
                } else {
                    // Facing neither way (`a"b`, `," `): close an open quote if
                    // there is one, otherwise open.
                    decision = state.openDoubles > 0 ? .close : .open
                }
            } else if forcedApostrophes.contains(index) {
                decision = .apostrophe
            } else if before == .word && after == .word {
                decision = .apostrophe  // I'm, don't, rock'n'roll
            } else if (before == .space || before == .opener),
                      isDigit(index + 1), isDigit(index + 2), !isDigit(index + 3) {
                decision = .apostrophe  // '90s
            } else if (before == .space || before == .opener), isLetterN(index + 1),
                      slot(index + 2) == .straight("'"), neighbor(index + 3) != .word {
                decision = .apostrophe  // rock 'n' roll
                forcedApostrophes.insert(index + 2)
            } else if canOpen {
                decision = .open
            } else {
                // Closing, or facing neither way: it closes an open quote if
                // there is one, and is otherwise an apostrophe (dogs').
                decision = state.openSingles > 0 ? .close : .apostrophe
            }
            decisions[index] = decision

            switch (quote, decision) {
            case ("\"", .open):
                state.openDoubles += 1
                var mark = String(style.primaryOpen)
                if let space = style.primaryInnerSpace,
                   positions.indices.contains(index + 1), !isWhitespace(index + 1) {
                    mark.append(space)
                }
                emitted[index] = mark
            case ("\"", _):
                state.openDoubles = max(0, state.openDoubles - 1)
                var mark = ""
                if let space = style.primaryInnerSpace, index > 0, !isWhitespace(index - 1) {
                    mark.append(space)
                }
                mark.append(style.primaryClose)
                emitted[index] = mark
            case (_, .open):
                state.openSingles += 1
                emitted[index] = String(style.secondaryOpen)
            case (_, .close):
                state.openSingles = max(0, state.openSingles - 1)
                emitted[index] = String(style.secondaryClose)
            case (_, .apostrophe):
                emitted[index] = "\u{2019}"
            }
        }
        return emitted
    }
}
