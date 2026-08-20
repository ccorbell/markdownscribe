//
//  DocumentOutline.swift
//  MarkdownScribe
//

import Markdown

/// The document's heading structure as a nested tree — the model behind a
/// TOC or navigator. Built from the same `Document` the renderer consumes.
///
/// Slugs are generated in document order with the same strategy and
/// deduplication as `HTMLRenderer`, so an outline built with the strategy the
/// renderer was configured with (and `headingAnchors` on) produces links that
/// resolve against the rendered `id`s.
public struct DocumentOutline: Sendable, Equatable {

    public struct Entry: Sendable, Equatable {
        /// Heading level, 1–6.
        public let level: Int
        /// The heading's plain text.
        public let text: String
        /// The heading's anchor slug (matches the rendered `id`).
        public let slug: String
        /// Headings nested under this one (higher level, until the next
        /// heading at this level or above).
        public let children: [Entry]

        public init(level: Int, text: String, slug: String, children: [Entry] = []) {
            self.level = level
            self.text = text
            self.slug = slug
            self.children = children
        }
    }

    /// Top-level entries (each with its nested children).
    public let entries: [Entry]

    public init(from document: Document,
                slugStrategy: HTMLRenderOptions.SlugStrategy = .standard) {
        var collector = HeadingCollector()
        collector.visit(document)

        var slugs = SlugGenerator(strategy: slugStrategy)
        let flat = collector.headings.map { heading in
            (level: heading.level, text: heading.text, slug: slugs.slug(for: heading.text))
        }

        var index = 0
        entries = Self.nest(flat, from: &index, minimumLevel: 1)
    }

    /// Consumes flat headings into a tree: an entry's children are the
    /// following headings of strictly greater level.
    private static func nest(_ flat: [(level: Int, text: String, slug: String)],
                             from index: inout Int,
                             minimumLevel: Int) -> [Entry] {
        var entries: [Entry] = []
        while index < flat.count, flat[index].level >= minimumLevel {
            let heading = flat[index]
            index += 1
            let children = nest(flat, from: &index, minimumLevel: heading.level + 1)
            entries.append(Entry(level: heading.level,
                                 text: heading.text,
                                 slug: heading.slug,
                                 children: children))
        }
        return entries
    }
}

private struct HeadingCollector: MarkupWalker {
    var headings: [(level: Int, text: String)] = []

    mutating func visitHeading(_ heading: Heading) {
        headings.append((level: heading.level, text: PlainText.extract(from: heading)))
    }
}
