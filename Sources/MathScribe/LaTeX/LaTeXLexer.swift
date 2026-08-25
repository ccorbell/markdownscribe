//
//  LaTeXLexer.swift
//  MathScribe
//

/// One lexical unit of LaTeX math source.
///
/// Carries its offset because ``LaTeXParseError`` reports one, and because two
/// constructs — `\text{…}` and `\begin{…}` — need the *raw* characters of their
/// argument rather than the tokens it lexed into. Offsets are indices into the
/// `[Character]` array the lexer was handed, so the parser can slice straight back
/// into the source.
struct LaTeXToken: Equatable, Sendable {

    enum Kind: Equatable, Sendable {
        /// `\name` (a control word) or `\,` (a control symbol), without the backslash.
        case controlSequence(String)
        case groupOpen
        case groupClose
        case superscriptMarker
        case subscriptMarker
        /// `&`, the cell separator inside an environment.
        case alignmentTab
        /// One ASCII digit. Digits are lexed individually rather than in runs
        /// because LaTeX's argument rule is per-*token*: `\frac12` is one half, and
        /// `x^12` is `x¹` followed by a 2. The parser reassembles runs where a run
        /// is what's wanted.
        case digit(Character)
        case letter(Character)
        case other(Character)
    }

    let kind: Kind
    let offset: Int
}

/// Characters → tokens.
///
/// Whitespace is not significant in LaTeX math mode and is dropped, with one
/// consequence worth stating: a control *word* ends at the first non-letter and
/// swallows the whitespace that ended it, so `\alpha beta` is the symbol α followed
/// by four identifiers, not a command called `alphabeta`. That rule is the only
/// fiddly part of lexing LaTeX, and it is why `\alpha x` and `\alphax` are different
/// things.
enum LaTeXLexer {

    static func tokenize(_ characters: [Character]) -> [LaTeXToken] {
        var tokens: [LaTeXToken] = []
        var index = 0

        while index < characters.count {
            let start = index
            let character = characters[index]

            switch character {
            case "\\":
                index += 1
                guard index < characters.count else {
                    // A trailing backslash is not a control sequence; let the parser
                    // report it as the stray character it is.
                    tokens.append(LaTeXToken(kind: .other("\\"), offset: start))
                    continue
                }
                if characters[index].isLetter {
                    var name = ""
                    while index < characters.count, characters[index].isLetter {
                        name.append(characters[index])
                        index += 1
                    }
                    while index < characters.count, characters[index].isWhitespace {
                        index += 1
                    }
                    tokens.append(LaTeXToken(kind: .controlSequence(name), offset: start))
                } else {
                    // A control symbol is exactly one character, whitespace included:
                    // `\ ` is an interword space and must not be eaten as padding.
                    tokens.append(LaTeXToken(kind: .controlSequence(String(characters[index])),
                                             offset: start))
                    index += 1
                }

            case "{":
                tokens.append(LaTeXToken(kind: .groupOpen, offset: start))
                index += 1
            case "}":
                tokens.append(LaTeXToken(kind: .groupClose, offset: start))
                index += 1
            case "^":
                tokens.append(LaTeXToken(kind: .superscriptMarker, offset: start))
                index += 1
            case "_":
                tokens.append(LaTeXToken(kind: .subscriptMarker, offset: start))
                index += 1
            case "&":
                tokens.append(LaTeXToken(kind: .alignmentTab, offset: start))
                index += 1

            case "%":
                // A comment runs to the end of the line. `\%` never reaches here —
                // the backslash case consumed it as a control symbol.
                while index < characters.count, characters[index] != "\n" {
                    index += 1
                }

            default:
                if character.isWhitespace {
                    index += 1
                } else if character.isASCII, character.isNumber {
                    tokens.append(LaTeXToken(kind: .digit(character), offset: start))
                    index += 1
                } else if character.isLetter {
                    // Non-ASCII letters land here too, so an author who types α
                    // directly gets the same identifier as one who writes \alpha.
                    tokens.append(LaTeXToken(kind: .letter(character), offset: start))
                    index += 1
                } else {
                    tokens.append(LaTeXToken(kind: .other(character), offset: start))
                    index += 1
                }
            }
        }

        return tokens
    }
}
