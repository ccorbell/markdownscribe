//
//  Frontmatter.swift
//  MarkdownScribe
//

import Foundation

/// A leading `---`-delimited `key: value` metadata block:
///
/// ```
/// ---
/// title: My Doc
/// author: C. Corbell
/// ---
/// ```
///
/// This is the flat subset of YAML frontmatter that Bel Writer inserts —
/// one `key: value` per line, values are plain strings (no nesting, lists,
/// or quoting semantics). `HTMLRenderer.render(markdown:)` uses `split` when
/// `options.parsesFrontmatter` is on: fields feed `${name}` variable
/// substitution and the block is stripped from output. Public so consumers
/// that parse the `Document` themselves can run the same preprocessing.
public struct Frontmatter: Sendable, Equatable {

    /// The block's `key: value` pairs. Keys and values are whitespace-trimmed;
    /// a value may contain further colons; duplicate keys keep the last value.
    public let fields: [String: String]

    public init(fields: [String: String]) {
        self.fields = fields
    }

    /// Splits a leading frontmatter block off `source`, returning the parsed
    /// fields and the remaining body. Returns `nil` — leaving the source to be
    /// treated as ordinary Markdown — unless the **first line** is exactly
    /// `---`, a closing `---` line follows, and every non-blank line between
    /// them contains a colon. Line endings may be `\n` or `\r\n`; delimiter
    /// lines may carry trailing whitespace only.
    public static func split(_ source: String) -> (frontmatter: Frontmatter, body: String)? {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first, isDelimiter(first) else { return nil }

        var fields: [String: String] = [:]
        for index in 1..<lines.count {
            let line = trimmingLineEnd(lines[index])
            if isDelimiter(line) {
                let body = lines[(index + 1)...].joined(separator: "\n")
                return (Frontmatter(fields: fields), body)
            }
            if line.allSatisfy(\.isWhitespace) { continue }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return nil }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields[key] = value
        }
        return nil  // Opening delimiter but no close: not frontmatter.
    }

    /// A line that is exactly `---` after dropping the trailing `\r` and
    /// trailing whitespace. Leading whitespace disqualifies.
    private static func isDelimiter(_ line: Substring) -> Bool {
        trimmingLineEnd(line) == "---"
    }

    private static func trimmingLineEnd(_ line: Substring) -> Substring {
        var trimmed = line
        while let last = trimmed.last, last == "\r" || last == " " || last == "\t" {
            trimmed = trimmed.dropLast()
        }
        return trimmed
    }
}
