//
//  PDFDocumentInfo.swift
//  MarkdownScribe
//

import Foundation

/// The four document-info fields Bel Writer cares about. Phase 1 carries them
/// into the HTML head (`<title>` plus `author` / `subject` / `keywords` metas)
/// and records empirically whether WebKit forwards them into the PDF's info
/// dictionary; populating that dictionary directly is a later, PDFKit-based
/// phase.
public struct PDFDocumentInfo: Sendable, Equatable {

    public var title: String?
    public var author: String?
    public var subject: String?
    public var keywords: String?

    public init(title: String? = nil,
                author: String? = nil,
                subject: String? = nil,
                keywords: String? = nil) {
        self.title = title
        self.author = author
        self.subject = subject
        self.keywords = keywords
    }

    /// Reads the four fields from the same flat frontmatter block the HTML
    /// path parses. Blank values are treated as absent.
    public init(frontmatterFields fields: [String: String]) {
        func field(_ key: String) -> String? {
            guard let value = fields[key]?.trimmingCharacters(in: .whitespaces),
                  !value.isEmpty else { return nil }
            return value
        }
        self.init(title: field("title"),
                  author: field("author"),
                  subject: field("subject"),
                  keywords: field("keywords"))
    }

    /// `<meta name="…" content="…">` lines for the three fields that have no
    /// structural HTML equivalent. `title` is intentionally omitted — the
    /// document's `<title>` element already carries it, and that is the one
    /// mapping WebKit is known to honor.
    func metaTags() -> String {
        [("author", author), ("subject", subject), ("keywords", keywords)]
            .compactMap { name, value in
                value.map { #"<meta name="\#(name)" content="\#(HTMLEscaping.attribute($0))">"# }
            }
            .joined(separator: "\n")
    }
}
