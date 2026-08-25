//
//  SourceSentinel.swift
//  MarkdownScribe
//
//  The shared mechanism behind every source pre-pass: a marker that survives
//  parsing as ordinary paragraph text, and the splice that swaps it back out
//  for rendered HTML.
//
//  Tags in use: MSMATH (display math), MSIMATH (inline math), MSVERSE (verse),
//  MSDEFS (definition lists).
//

/// Placeholders for constructs that are lifted out of Markdown source before
/// parsing and rendered separately (`$$` display math, `:::verse` blocks,
/// definition lists).
///
/// **Why a sentinel rather than raw HTML in the source:** injecting the
/// rendered markup directly would make the construct hostage to
/// `HTMLRenderOptions.rawHTMLPolicy` — `.escape` would display it as text and
/// `.strip` would delete it outright. A sentinel is ordinary text, so it
/// parses into whatever container the construct was written in and is
/// substituted after rendering, when the policy no longer applies.
///
/// The delimiter is a Private Use Area scalar, stripped from the source before
/// any pre-pass runs so document content can never forge one.
enum SourceSentinel {

    static let delimiter: Character = "\u{E000}"

    /// The source with every delimiter occurrence removed. Each pre-pass calls
    /// this on its input, so running one, both, or neither is equally safe.
    static func sanitized(_ source: String) -> String {
        source.contains(delimiter) ? source.filter { $0 != delimiter } : source
    }

    /// A sentinel for `tag`'s construct number `index`. The body is ASCII
    /// letters, a colon, and digits — none of which HTML-escape — so it
    /// reaches the fragment unchanged whatever the escaping path.
    static func make(tag: String, index: Int) -> String {
        "\(delimiter)\(tag):\(index)\(delimiter)"
    }

    // MARK: - Splice

    /// Replaces each of `tag`'s sentinel paragraphs in `fragment` with the
    /// correspondingly indexed entry of `rendered`.
    ///
    /// Line-based, because a pre-pass always leaves its sentinel alone in its
    /// own paragraph: the sentinel's line is exactly `<p>sentinel</p>`,
    /// optionally indented by pretty-printing. That whole line is replaced and
    /// the rendered HTML re-indented to match, so a construct inside a
    /// blockquote stays aligned with its siblings.
    static func splicing(_ fragment: String, tag: String, rendered: [String]) -> String {
        guard !rendered.isEmpty, fragment.contains(delimiter) else { return fragment }

        let marker = tag + ":"
        var output = ""
        var isFirstLine = true

        for line in fragment.split(separator: "\n", omittingEmptySubsequences: false) {
            if !isFirstLine { output += "\n" }
            isFirstLine = false

            guard line.contains(delimiter),
                  let index = index(in: line, marker: marker), index < rendered.count else {
                output += line
                continue
            }
            let indent = line.prefix { $0 == " " }
            output += indent.isEmpty
                ? trimmingFinalNewline(rendered[index])
                : indenting(trimmingFinalNewline(rendered[index]), by: String(indent))
        }
        return output
    }

    /// Replaces each of `tag`'s sentinels wherever they appear, rather than by the
    /// line they occupy.
    ///
    /// The counterpart to `splicing` for a construct that sits *inside* a line —
    /// inline math is the only one today. There is no indentation to match and no
    /// line to replace: the marker is swapped for its rendered HTML in place.
    ///
    /// A delimiter pair that is not this tag's is copied through, and scanning
    /// resumes just after its opener rather than after its closer: that closer may
    /// itself be the opener of the sentinel actually being looked for.
    static func replacingInline(_ fragment: String, tag: String, rendered: [String]) -> String {
        guard !rendered.isEmpty, fragment.contains(delimiter) else { return fragment }

        let marker = tag + ":"
        var output = ""
        var index = fragment.startIndex

        while let open = fragment[index...].firstIndex(of: delimiter) {
            let afterOpen = fragment.index(after: open)
            guard let close = fragment[afterOpen...].firstIndex(of: delimiter) else { break }

            let body = fragment[afterOpen..<close]
            guard body.hasPrefix(marker),
                  let number = Int(body.dropFirst(marker.count)), number < rendered.count else {
                output += fragment[index...open]
                index = afterOpen
                continue
            }
            output += fragment[index..<open]
            output += rendered[number]
            index = fragment.index(after: close)
        }

        output += fragment[index...]
        return output
    }

    /// Extracts the construct index from a line containing `⟨tag⟩:n`.
    private static func index(in line: Substring, marker: String) -> Int? {
        for part in line.split(separator: delimiter) where part.hasPrefix(marker) {
            return Int(part.dropFirst(marker.count))
        }
        return nil
    }

    private static func trimmingFinalNewline(_ html: String) -> String {
        html.hasSuffix("\n") ? String(html.dropLast()) : html
    }

    private static func indenting(_ html: String, by indent: String) -> String {
        html.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : indent + $0 }
            .joined(separator: "\n")
    }
}
