//
//  DefinitionList.swift
//  MarkdownScribe
//
//  The extracted representation of a definition list.
//

/// A definition list lifted out of Markdown source: a run of groups, each one
/// or more terms followed by one or more definitions.
///
/// Terms and definitions hold **inline Markdown source**, not rendered HTML —
/// the renderer's own emitter turns them into HTML later, so emphasis, links,
/// images, and the customizing hooks work inside a definition exactly as they
/// do in a paragraph.
struct DefinitionList {

    /// One `dt`+ / `dd`+ run. HTML's `dl` is a flat sequence of `dt` and `dd`
    /// children, so groups are a modelling convenience — they are what makes
    /// "terms must come before their definitions" expressible.
    struct Group {
        /// Term source lines, in order. Never empty.
        let terms: [String]
        /// Definition source lines, in order. Never empty.
        let definitions: [String]
    }

    /// The list's groups, in source order. Never empty.
    let groups: [Group]
}

/// The result of the definition-list pre-pass.
struct DefinitionListExtraction {
    /// The source with each definition list replaced by a sentinel paragraph.
    let source: String
    /// Extracted lists, indexed by the number in their sentinel.
    let lists: [DefinitionList]

    var isEmpty: Bool { lists.isEmpty }
}
