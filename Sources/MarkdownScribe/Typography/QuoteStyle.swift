//
//  QuoteStyle.swift
//  MarkdownScribe
//

import Foundation

/// The quotation marks a language sets for straight `"` and `'`.
///
/// The *primary* pair is what a straight double quote becomes and the
/// *secondary* pair what a quoted straight single quote becomes, following the
/// source character rather than nesting depth: an author who writes `'…'` inside
/// `"…"` gets the secondary pair inside the primary, and an author who writes
/// them the other way round gets that instead. The apostrophe is not part of a
/// style — it is U+2019 in every language.
public struct QuoteStyle: Sendable, Hashable {

    public var primaryOpen: Character
    public var primaryClose: Character
    public var secondaryOpen: Character
    public var secondaryClose: Character

    /// Set just inside the primary pair — French `« … »` takes a narrow no-break
    /// space (U+202F) — unless the author already put whitespace there, which is
    /// left exactly as typed. Never applied to the secondary pair.
    public var primaryInnerSpace: Character?

    public init(primaryOpen: Character, primaryClose: Character,
                secondaryOpen: Character, secondaryClose: Character,
                primaryInnerSpace: Character? = nil) {
        self.primaryOpen = primaryOpen
        self.primaryClose = primaryClose
        self.secondaryOpen = secondaryOpen
        self.secondaryClose = secondaryClose
        self.primaryInnerSpace = primaryInnerSpace
    }

    // MARK: - Languages

    /// “ ” and ‘ ’. Also the style for any language without its own entry.
    public static let english = QuoteStyle(primaryOpen: "\u{201C}", primaryClose: "\u{201D}",
                                           secondaryOpen: "\u{2018}", secondaryClose: "\u{2019}")

    /// « » with a narrow no-break space inside, and “ ”.
    public static let french = QuoteStyle(primaryOpen: "\u{00AB}", primaryClose: "\u{00BB}",
                                          secondaryOpen: "\u{201C}", secondaryClose: "\u{201D}",
                                          primaryInnerSpace: "\u{202F}")

    /// « » and “ ” with no inner spacing — Greek, Spanish, Italian, Portuguese.
    public static let guillemetsWithDoubleSecondary = QuoteStyle(
        primaryOpen: "\u{00AB}", primaryClose: "\u{00BB}",
        secondaryOpen: "\u{201C}", secondaryClose: "\u{201D}")

    /// „ “ and ‚ ‘ — German and Czech.
    public static let german = QuoteStyle(primaryOpen: "\u{201E}", primaryClose: "\u{201C}",
                                          secondaryOpen: "\u{201A}", secondaryClose: "\u{2018}")

    /// « » and ‹ › with no inner spacing.
    public static let swissGerman = QuoteStyle(primaryOpen: "\u{00AB}", primaryClose: "\u{00BB}",
                                               secondaryOpen: "\u{2039}", secondaryClose: "\u{203A}")

    /// « » and „ “.
    public static let russian = QuoteStyle(primaryOpen: "\u{00AB}", primaryClose: "\u{00BB}",
                                           secondaryOpen: "\u{201E}", secondaryClose: "\u{201C}")

    /// „ ” and « ».
    public static let polish = QuoteStyle(primaryOpen: "\u{201E}", primaryClose: "\u{201D}",
                                          secondaryOpen: "\u{00AB}", secondaryClose: "\u{00BB}")

    /// The style for a BCP 47 language tag such as `fr`, `fr-CA` or `de-CH`.
    ///
    /// Matching is on the primary language subtag, with a region override only
    /// where one is listed (`de-CH`). A missing, empty or unlisted tag gets
    /// `english`: the language is never guessed from anything but the tag a
    /// caller passes, and a document that declares nothing is set the way it
    /// always was.
    public static func forLanguage(_ tag: String?) -> QuoteStyle {
        guard let tag else { return .english }
        let subtags = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let language = subtags.first else { return .english }
        // The region is the first two-letter subtag after the language; a
        // four-letter script subtag (`sr-Latn-RS`) may sit between them.
        let region = subtags.dropFirst().first { $0.count == 2 && $0.allSatisfy(\.isLetter) }

        switch language {
        case "fr":
            return .french
        case "de":
            return region == "ch" ? .swissGerman : .german
        case "cs":
            return .german
        case "el", "es", "it", "pt":
            return .guillemetsWithDoubleSecondary
        case "ru":
            return .russian
        case "pl":
            return .polish
        default:
            // English, Dutch (which shares English's marks), and everything
            // without an entry.
            return .english
        }
    }
}

/// Whether rendered prose sets typographic punctuation.
public enum PunctuationStyle: Sendable, Hashable {

    /// Straight `"` and `'`, `--`, `---` and `...` reach the output exactly as
    /// typed.
    case asTyped

    /// Curly quotes in the given style, U+2019 apostrophes, en and em dashes,
    /// and ellipses. See `TypographicPunctuation` for exactly what converts.
    case typographic(QuoteStyle)
}
