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

// Re-export the math library on the same reasoning: `MathNode` is the source of
// truth for a piece of notation exactly as `Document` is for prose, and a
// consumer rendering both should need one import, not two. This is also what
// keeps `HTMLEscaping` — which moved down into `MathScribe`, the only place
// both libraries can reach it — visible under its own name from here.
//
// `MathScribe` stays separately importable for a consumer that wants the
// notation model without a Markdown parser, or on a platform with no web view
// to render into.
@_exported import MathScribe

/// Parses Markdown source into a swift-markdown `Document`.
///
/// A thin convenience over `Document(parsing:options:)` that threads parse
/// options through one place. The underlying parser always enables the
/// GitHub-flavored tables, strikethrough and task-list extensions, but not
/// GFM's extended autolinks: a bare URL stays plain text, and only `<…>`
/// autolinks and `[text](url)` links become links. Pass
/// `.parseBlockDirectives` to also recognize `@directive { … }` blocks.
public func parse(_ text: String, options: ParseOptions = .init()) -> Document {
    Document(parsing: text, options: options)
}
