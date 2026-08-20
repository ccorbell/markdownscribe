//
//  Exports.swift
//  MarkdownScribe
//

// Re-export swift-markdown so `import MarkdownScribe` gives consumers the full
// AST (`Document`, the `Markup` hierarchy, `MarkupVisitor`/`MarkupWalker`,
// `MarkupFormatter`) without a second import. The `Document` a consumer parses
// once is the single source of truth for HTML emission and every analysis
// utility — nothing in this package re-parses.
@_exported import Markdown

/// Parses Markdown source into a swift-markdown `Document`.
///
/// A thin convenience over `Document(parsing:options:)` that threads parse
/// options through one place. GitHub-flavored extensions (tables,
/// strikethrough, task lists, autolinks) are always enabled by the underlying
/// parser; pass `.parseBlockDirectives` to also recognize `@directive { … }`
/// blocks.
public func parse(_ text: String, options: ParseOptions = .init()) -> Document {
    Document(parsing: text, options: options)
}
