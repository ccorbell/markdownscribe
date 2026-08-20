//
//  VerseFence.swift
//  MarkdownScribe
//
//  Fence recognition for the `:::verse` block directive (spec §3.1–§3.2).
//

/// An opening `:::verse` fence: the length of its colon run (which a closing
/// fence must match or exceed) and its attribute list.
struct VerseOpeningFence {
    /// Number of colons in the run. Three or more.
    let colonCount: Int
    /// Attributes parsed from the `{…}` list, in emission order.
    let attributes: VerseAttributes
}

/// Recognition of verse fence lines. Every function here takes a line that has
/// **already had its container prefix stripped** (`VerseExtractor` does that),
/// so "column zero" means column zero of what these see.
enum VerseFence {

    /// The info word, matched case-insensitively (§3.1).
    static let infoWord = "verse"

    /// Recognizes an opening fence: three or more colons, immediately followed
    /// by `verse` (no intervening whitespace), optionally then whitespace plus
    /// an attribute list, optionally then trailing whitespace — and nothing
    /// else.
    ///
    /// The line MUST begin at column zero: an indented fence is not a fence
    /// (§3.1, Example 14). Leading whitespace is therefore rejected outright
    /// rather than trimmed.
    static func opening(_ line: Substring,
                        diagnostics: inout [String]) -> VerseOpeningFence? {
        var index = line.startIndex
        var colons = 0
        while index < line.endIndex, line[index] == ":" {
            colons += 1
            index = line.index(after: index)
        }
        guard colons >= 3 else { return nil }

        // The info word must abut the final colon — `::: verse` is not a fence.
        let remainder = line[index...]
        guard remainder.count >= infoWord.count else { return nil }
        let wordEnd = remainder.index(remainder.startIndex, offsetBy: infoWord.count)
        guard remainder[remainder.startIndex..<wordEnd].lowercased() == infoWord else {
            return nil
        }

        // What follows must be nothing, or whitespace (then optionally an
        // attribute list). `:::verses` is a different info word, not a fence.
        var tail = remainder[wordEnd...]
        guard let first = tail.first else {
            return VerseOpeningFence(colonCount: colons, attributes: .empty)
        }
        guard first == " " || first == "\t" else { return nil }
        tail = tail.drop { $0 == " " || $0 == "\t" }
        if tail.isEmpty {
            return VerseOpeningFence(colonCount: colons, attributes: .empty)
        }

        let attributes = VerseAttributes.parse(tail, diagnostics: &diagnostics)
        return VerseOpeningFence(colonCount: colons, attributes: attributes)
    }

    /// Recognizes a closing fence for an opening run of `colonCount` colons:
    /// a column-zero run of at least that many colons, then only whitespace
    /// (§3.2).
    static func isClosing(_ line: Substring, forOpeningRun colonCount: Int) -> Bool {
        var index = line.startIndex
        var colons = 0
        while index < line.endIndex, line[index] == ":" {
            colons += 1
            index = line.index(after: index)
        }
        guard colons >= colonCount else { return false }
        return line[index...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// True when a line opens or closes a CommonMark fenced code block, and the
    /// fence character/run length if so. The extractor uses this to skip over
    /// code blocks — otherwise a `:::verse` line *shown as a code sample* would
    /// be extracted as real verse (the spec document itself would trip this).
    ///
    /// Unlike verse fences, code fences may be indented up to three spaces, so
    /// leading whitespace is tolerated here.
    static func codeFence(_ line: Substring) -> (character: Character, count: Int)? {
        let indent = line.prefix { $0 == " " }
        guard indent.count <= 3 else { return nil }
        let rest = line[indent.endIndex...]
        guard let marker = rest.first, marker == "`" || marker == "~" else { return nil }
        let run = rest.prefix { $0 == marker }
        guard run.count >= 3 else { return nil }
        // An info string on a backtick fence may not itself contain a backtick.
        if marker == "`", rest[run.endIndex...].contains("`") { return nil }
        return (marker, run.count)
    }

    /// True when `line` closes a code fence opened with `character` × `count`:
    /// a run of at least that many of the same character, then only whitespace.
    static func closesCodeFence(_ line: Substring,
                                character: Character, count: Int) -> Bool {
        let indent = line.prefix { $0 == " " }
        guard indent.count <= 3 else { return false }
        let rest = line[indent.endIndex...]
        let run = rest.prefix { $0 == character }
        guard run.count >= count else { return false }
        return rest[run.endIndex...].allSatisfy { $0 == " " || $0 == "\t" }
    }
}
