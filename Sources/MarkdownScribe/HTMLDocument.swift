//
//  HTMLDocument.swift
//  MarkdownScribe
//

import Foundation

/// The outer wrapper for a complete standalone HTML document — the partner to
/// `HTMLRenderer`, which produces the body fragment. One consistent mechanism
/// for every consumer: the built-in minimal wrapper (`init()`), or a custom
/// complete-HTML template (`init(template:)`).
///
/// Composition semantics (see `compose(body:variables:)`):
/// - The rendered fragment is inserted at the template's `${body}` marker if
///   its body content has one, otherwise it replaces the entire body content.
/// - `${name}` variables (including a document's frontmatter fields, via
///   `HTMLRenderer.render(markdown:in:)`) substitute throughout the wrapper —
///   so a template head can carry `<meta name="author" content="${author}">`.
///   Substitution is raw, exactly as in Markdown source; `body` is a reserved
///   name and is never substituted from the dictionary.
/// - `title` and `styles` are structured, escaping-safe insertion points for
///   the two most common needs.
/// - The fragment itself is inserted **last** and is never scanned for
///   variables or markers, so document content can't act as a template token.
public struct HTMLDocument: Sendable {

    /// A template that can't wrap a document (no `<body>` section).
    public struct TemplateError: Error, CustomStringConvertible {
        public let description: String
    }

    /// Replaces the content of the template's `<title>` element (inserting
    /// one before `</head>` if the template has none; skipped if it has no
    /// head). The value is HTML-escaped — unlike raw `${name}` substitution,
    /// this is safe for arbitrary strings. When nil, a `title` **variable**
    /// (e.g. a document's frontmatter field) fills the `<title>` — but only
    /// if the template's title element is empty: an authored template title
    /// (including one built from `${…}` substitution) always wins over the
    /// fallback.
    public var title: String?

    /// CSS texts, each emitted as its own `<style>` block injected before
    /// `</head>` (or, if the template has no head, right after the opening
    /// `<body>` tag).
    public var styles: [String]

    /// Complete `<link …>` elements injected into the head — an external
    /// stylesheet, a web-font service, a favicon.
    ///
    /// Emitted **before** `styles`, which is what makes an embedded `<style>`
    /// win over a linked sheet at equal specificity. Written through verbatim:
    /// a link is markup, not text, so the caller owns any escaping (`HTMLEscaping.attribute`
    /// for a URL that might carry `"` or `&`).
    public var headLinks: [String]

    /// Wrapper text before the fragment insertion point (through the opening
    /// `<body …>` tag, plus any body content preceding a `${body}` marker).
    private let prefix: String
    /// Wrapper text after the insertion point (from after the marker, or from
    /// `</body>`, through the end).
    private let suffix: String

    /// The built-in minimal wrapper: doctype, UTF-8 charset, an empty
    /// `<title>` (filled via `title` / frontmatter), unstyled.
    ///
    /// - Parameter language: a BCP-47 tag (`"en"`, `"fr-CA"`) emitted as
    ///   `<html lang="…">`. A document with no language declaration gets no
    ///   hyphenation, the wrong quotation marks, and guessed font fallback in
    ///   whatever renders it. Defaults to `nil`, which omits the attribute —
    ///   an absent `lang` is merely unhelpful, whereas a *wrong* one actively
    ///   misleads the renderer, so this is never guessed on the caller's behalf.
    public init(language: String? = nil) {
        let lang = language.map { " lang=\"\(HTMLEscaping.attribute($0))\"" } ?? ""
        try! self.init(template: """
        <!DOCTYPE html>
        <html\(lang)>
        <head>
        <meta charset="utf-8">
        <title></title>
        </head>
        <body>
        ${body}</body>
        </html>
        """)
    }

    /// A custom template: a complete HTML file. The opening `<body>` tag may
    /// carry attributes in any letter case; the closing tag is the last
    /// `</body>` (case-insensitive). Both must be present, in order — throws
    /// `TemplateError` otherwise. If the body content contains `${body}`, the
    /// fragment inserts there (surrounding body markup survives); otherwise
    /// the whole body content is replaced.
    public init(template: String, title: String? = nil, styles: [String] = [],
                headLinks: [String] = []) throws {
        guard let open = template.range(of: "<body\\b[^>]*>",
                                        options: [.regularExpression, .caseInsensitive]) else {
            throw TemplateError(description: "no <body> tag found")
        }
        guard let close = template.range(of: "</body>", options: [.caseInsensitive, .backwards]),
              close.lowerBound >= open.upperBound else {
            throw TemplateError(description: "no </body> tag found after <body>")
        }
        if let marker = template.range(of: "${body}", range: open.upperBound..<close.lowerBound) {
            prefix = String(template[..<marker.lowerBound])
            suffix = String(template[marker.upperBound...])
        } else {
            // Whole-body replacement: keep the fragment on its own line.
            prefix = String(template[..<open.upperBound]) + "\n"
            suffix = String(template[close.lowerBound...])
        }
        self.title = title
        self.styles = styles
        self.headLinks = headLinks
    }

    /// The complete document around `fragment`. Wrapper-only processing order:
    /// `${name}` substitution on prefix and suffix, then `title`, then
    /// `headLinks`, then `styles`; the fragment goes in last, untouched.
    public func compose(body fragment: String, variables: [String: String] = [:]) -> String {
        var wrapperVariables = variables
        wrapperVariables["body"] = nil  // Reserved: only the insertion marker.

        var head = VariableSubstitution.apply(wrapperVariables, to: prefix)
        let tail = VariableSubstitution.apply(wrapperVariables, to: suffix)
        if let title {
            head = Self.fillingTitle(HTMLEscaping.text(title), in: head, onlyIfEmpty: false)
        } else if let fallback = variables["title"] {
            head = Self.fillingTitle(HTMLEscaping.text(fallback), in: head, onlyIfEmpty: true)
        }
        // Links before styles, in one insertion: injecting them separately
        // would put the second group at the *same* insertion point as the
        // first on the head-less fallback path, silently reversing them.
        let block = headLinks.map { $0 + "\n" }.joined()
            + styles.map { "<style>\n\($0)\n</style>\n" }.joined()
        head = Self.injectingIntoHead(block, into: head)
        return head + fragment + tail
    }

    /// Replaces the first `<title>` element's content. With `onlyIfEmpty`
    /// (the variables-fallback path) an existing non-blank title is left
    /// alone, and no `<title>` is inserted; otherwise (explicit `title`) a
    /// missing `<title>` is inserted before `</head>`. No head → unchanged.
    private static func fillingTitle(_ escapedTitle: String, in html: String,
                                     onlyIfEmpty: Bool) -> String {
        if let open = html.range(of: "<title\\b[^>]*>",
                                 options: [.regularExpression, .caseInsensitive]),
           let close = html.range(of: "</title>", options: [.caseInsensitive],
                                  range: open.upperBound..<html.endIndex) {
            let existing = html[open.upperBound..<close.lowerBound]
            if onlyIfEmpty, !existing.allSatisfy(\.isWhitespace) {
                return html
            }
            return html.replacingCharacters(in: open.upperBound..<close.lowerBound,
                                            with: escapedTitle)
        }
        if !onlyIfEmpty, let headClose = html.range(of: "</head>", options: [.caseInsensitive]) {
            return html.replacingCharacters(in: headClose.lowerBound..<headClose.lowerBound,
                                            with: "<title>\(escapedTitle)</title>\n")
        }
        return html
    }

    /// Injects head markup before `</head>`, falling back to just after the
    /// opening `<body>` tag for head-less templates, and finally to appending.
    /// Called once, with links and styles already in cascade order.
    private static func injectingIntoHead(_ block: String, into html: String) -> String {
        guard !block.isEmpty else { return html }
        if let headClose = html.range(of: "</head>", options: [.caseInsensitive]) {
            return html.replacingCharacters(in: headClose.lowerBound..<headClose.lowerBound,
                                            with: block)
        }
        if let bodyOpen = html.range(of: "<body\\b[^>]*>",
                                     options: [.regularExpression, .caseInsensitive]) {
            return html.replacingCharacters(in: bodyOpen.upperBound..<bodyOpen.upperBound,
                                            with: "\n" + block)
        }
        return html + block
    }
}
