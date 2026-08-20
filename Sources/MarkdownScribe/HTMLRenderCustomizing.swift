//
//  HTMLRenderCustomizing.swift
//  MarkdownScribe
//

import Markdown

/// Per-node rendering overrides — the reason to own the emitter. Every method
/// returns `String?` where `nil` means "fall back to the default emitter", so
/// a consumer overrides exactly the nodes it cares about without subclassing
/// or forking.
///
/// Returned strings are emitted verbatim: an implementation is responsible for
/// escaping its own text and attribute content (see `HTMLEscaping`).
/// Implementations should be stateless (or internally synchronized) — a
/// renderer may be used from any thread and rendering must stay
/// side-effect-free.
public protocol HTMLRenderCustomizing {

    /// General per-node override, consulted for every node in the tree.
    /// `defaultHTML` lazily produces the default rendering, so a customizer
    /// can decorate rather than replace (e.g. wrap the default in a `<div>`).
    func html(for markup: Markup, default defaultHTML: () -> String) -> String?

    /// First-class hook for block directives (`@Something { … }`) — the
    /// natural home for literary constructs (scene breaks, POV/annotation
    /// markers, editorial comment blocks, draft-only notes). Consulted before
    /// the general hook. The default emitter renders directives as an
    /// invisible HTML comment.
    func html(for directive: BlockDirective) -> String?

    /// Pre-render scan of a `Text` run — the seam for future custom inline
    /// syntax (e.g. `$…$` math → MathML). Receives the raw, unescaped text;
    /// a non-`nil` result is emitted verbatim as HTML in place of the run
    /// (so escape any literal text yourself). `nil` = default entity-escaped
    /// emission.
    func transformInline(_ text: String) -> String?
}

public extension HTMLRenderCustomizing {
    func html(for markup: Markup, default defaultHTML: () -> String) -> String? { nil }
    func html(for directive: BlockDirective) -> String? { nil }
    func transformInline(_ text: String) -> String? { nil }
}
