//
//  VerseAttributes.swift
//  MarkdownScribe
//
//  The `{key=value key2="value with spaces"}` attribute list.
//

/// A verse block's parsed attribute list.
///
/// Order matters for emission: registered keys come ahead of vendor keys
/// regardless of source order, so `ordered` returns registered keys first (in
/// registry order) and everything else after, in source order. Unrecognized
/// keys are carried through rather than dropped — every attribute stays
/// available to a consumer, and a renderer ignores, rather than rejects, keys
/// it doesn't know.
struct VerseAttributes {

    /// The registered keys, in emission order.
    static let registeredKeys = ["tabstops", "wrap"]

    static let empty = VerseAttributes(pairs: [])

    /// Key–value pairs in source order, keys lowercased, duplicates already
    /// resolved (last occurrence wins).
    private let pairs: [(key: String, value: String)]

    init(pairs: [(key: String, value: String)]) {
        self.pairs = pairs
    }

    var isEmpty: Bool { pairs.isEmpty }

    subscript(key: String) -> String? {
        pairs.last { $0.key == key.lowercased() }?.value
    }

    /// Pairs in emission order: registered keys first, then the rest.
    var ordered: [(key: String, value: String)] {
        let registered = Self.registeredKeys.compactMap { key in
            self[key].map { (key: key, value: $0) }
        }
        let others = pairs.filter { !Self.registeredKeys.contains($0.key) }
        return registered + others
    }

    /// Parses an attribute list. `text` starts at the opening brace.
    ///
    /// A malformed list never invalidates the fence: parsing recovers
    /// by skipping what it can't read and appending a diagnostic, and the block
    /// is still a verse block.
    static func parse(_ text: Substring, diagnostics: inout [String]) -> VerseAttributes {
        guard text.first == "{" else {
            diagnostics.append("Verse attribute list must be enclosed in braces; ignoring \"\(text)\".")
            return .empty
        }
        guard let closing = text.lastIndex(of: "}") else {
            diagnostics.append("Verse attribute list is missing its closing brace; ignoring \"\(text)\".")
            return .empty
        }
        let trailing = text[text.index(after: closing)...]
        if !trailing.allSatisfy({ $0 == " " || $0 == "\t" }) {
            diagnostics.append("Ignoring text after the verse attribute list: \"\(trailing)\".")
        }

        var pairs: [(key: String, value: String)] = []
        var index = text.index(after: text.startIndex)
        let end = closing

        while index < end {
            // Skip separators.
            guard text[index] != " ", text[index] != "\t" else {
                index = text.index(after: index)
                continue
            }
            // Key: ASCII letters, digits, hyphen.
            let keyStart = index
            while index < end, text[index].isASCIILetterDigitOrHyphen {
                index = text.index(after: index)
            }
            let key = text[keyStart..<index].lowercased()
            guard !key.isEmpty, index < end, text[index] == "=" else {
                // Not a `key=value` pair. Consume to the next separator so one
                // bad token can't stall the scan, and note it.
                let badStart = keyStart
                while index < end, text[index] != " ", text[index] != "\t" {
                    index = text.index(after: index)
                }
                let token = text[badStart..<index]
                if !token.isEmpty {
                    diagnostics.append("Ignoring unparseable verse attribute \"\(token)\".")
                }
                continue
            }
            index = text.index(after: index)  // past '='

            let value: String
            if index < end, text[index] == "\"" {
                index = text.index(after: index)
                var accumulated = ""
                var terminated = false
                while index < end {
                    let character = text[index]
                    if character == "\\" {
                        // `\"` is a literal quote, `\\` a literal backslash;
                        // any other escape keeps both characters.
                        let next = text.index(after: index)
                        if next < end, text[next] == "\"" || text[next] == "\\" {
                            accumulated.append(text[next])
                            index = text.index(after: next)
                            continue
                        }
                        accumulated.append(character)
                        index = next
                        continue
                    }
                    if character == "\"" {
                        index = text.index(after: index)
                        terminated = true
                        break
                    }
                    accumulated.append(character)
                    index = text.index(after: index)
                }
                if !terminated {
                    diagnostics.append("Verse attribute \"\(key)\" has an unterminated quoted value.")
                }
                value = accumulated
            } else {
                // Bare value: no whitespace, no braces, no quotes.
                let valueStart = index
                while index < end, text[index] != " ", text[index] != "\t",
                      text[index] != "\"", text[index] != "{" {
                    index = text.index(after: index)
                }
                value = String(text[valueStart..<index])
            }

            // Last occurrence wins: drop any earlier same-key pair, and
            // append so the winner also carries the later source position.
            pairs.removeAll { $0.key == key }
            pairs.append((key: key, value: value))
        }

        return VerseAttributes(pairs: pairs)
    }
}

private extension Character {
    var isASCIILetterDigitOrHyphen: Bool {
        isASCII && (isLetter || isNumber || self == "-")
    }
}
