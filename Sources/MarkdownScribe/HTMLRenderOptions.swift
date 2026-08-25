//
//  HTMLRenderOptions.swift
//  MarkdownScribe
//

import Foundation

/// Rendering options for `HTMLRenderer`. Defaults are the conservative,
/// CommonMark-ish choice, except the two Bel-flavored source conventions
/// (`highlightMarks`, `parsesFrontmatter`) which default **on**; consumers
/// override per taste.
public struct HTMLRenderOptions: Sendable {

    /// How a `SoftBreak` (a plain newline inside a paragraph) renders.
    public enum SoftBreak: Sendable {
        /// Collapse to a single space (CommonMark behavior).
        case space
        /// Emit a source newline — whitespace-equivalent in rendered HTML,
        /// but keeps the emitted markup line structure close to the source.
        case newline
        /// Emit `<br>`, making every source line break visible. Preserves
        /// verse lines without hard-break syntax, at the cost of hard-wrapped
        /// prose rendering with forced breaks.
        case lineBreak
    }

    /// Handling of raw `InlineHTML` / `HTMLBlock` nodes.
    public enum RawHTMLPolicy: Sendable {
        /// Emit verbatim. The default: documents are local and trusted, and
        /// this is what lets embedded HTML/MathML survive.
        case pass
        /// Emit the HTML source as escaped, visible text.
        case escape
        /// Drop the node entirely.
        case strip
    }

    /// How heading text becomes an `id` slug when `headingAnchors` is on.
    public enum SlugStrategy: Sendable {
        /// GitHub-style: lowercase; letters, digits, hyphens, and underscores
        /// kept; spaces become hyphens; everything else dropped. Duplicates
        /// within one document are deduplicated with `-1`, `-2`, … suffixes.
        case standard
        /// Consumer-supplied slug function (deduplication still applies).
        case custom(@Sendable (String) -> String)
    }

    /// Emit an `id` attribute on each heading, enabling in-document TOC links.
    public var headingAnchors: Bool

    /// Slug derivation for heading anchors. Must match what a consumer's
    /// `DocumentOutline` uses if outline links are to resolve.
    public var slugStrategy: SlugStrategy

    /// Soft-break rendering. Hard breaks (trailing double-space or backslash)
    /// always render `<br>` regardless.
    public var softBreak: SoftBreak

    /// Raw-HTML handling for `InlineHTML` and `HTMLBlock`.
    public var rawHTMLPolicy: RawHTMLPolicy

    /// Prefix for the `class` emitted on fenced code blocks with a language
    /// (`"language-"` → `class="language-swift"`). `nil` emits no class.
    public var codeLanguageClassPrefix: String?

    /// Render task-list items with a disabled `<input type="checkbox">`. When
    /// off, the literal `[ ]` / `[x]` marker is kept as text.
    public var taskListCheckboxes: Bool

    /// Render `==text==` as `<mark>text</mark>`. Matching is within a single
    /// text run: the span's content must start and end with non-whitespace and
    /// may not itself contain other Markdown inline markup (`==some **bold**
    /// text==` stays literal). Code spans/blocks are never affected. When off,
    /// the `==` markers are kept as text.
    public var highlightMarks: Bool

    /// In `render(markdown:)`, recognize a leading `---`-delimited
    /// `key: value` frontmatter block (see `Frontmatter`): its fields join the
    /// renderer's `variables` for `${name}` substitution, and the block is
    /// stripped from the rendered output. When off (or when rendering an
    /// already-parsed `Document`), frontmatter is ordinary Markdown — the
    /// delimiters typically render as a heading and an `<hr>`.
    public var parsesFrontmatter: Bool

    /// Indent nested block content by two spaces for human-readable output
    /// (debugging, fixtures). Off = compact cmark-like layout.
    public var prettyPrint: Bool

    /// Recognize `:::verse` fenced blocks, which preserve every line break,
    /// blank line, tab, and space exactly as written while still parsing
    /// CommonMark inline emphasis.
    ///
    /// Off by default: verse is a non-CommonMark extension, so a consumer opts
    /// in rather than discovering that `:::` in their documents has acquired a
    /// meaning. Applies only to the source-parsing render methods —
    /// `renderFragment(_ document:)` takes an already-parsed AST, by which
    /// point the whitespace verse exists to protect is already gone.
    public var verseBlocks: Bool

    /// Recognize PHP Markdown Extra-style definition lists: a term line
    /// followed by one or more `:`-marked definition lines, rendered as
    /// `<dl>`/`<dt>`/`<dd>`.
    ///
    /// The dialect is deliberately narrow. Colon markers only (no `~`); tight
    /// lists only, so a definition holds inline content and never blocks; and
    /// a term is a single line. A run must read `(term+ definition+)+` — a
    /// paragraph that trails off into terms with nothing defining them is
    /// prose, and renders as it always did.
    ///
    /// Off by default, on the same reasoning as `verseBlocks`: a consumer opts
    /// in rather than discovering that a colon-led line in their documents has
    /// acquired a meaning. Applies only to the source-parsing render methods —
    /// `renderFragment(_ document:)` takes an already-parsed AST, by which
    /// point the line structure this recognizes is gone.
    public var definitionLists: Bool

    /// Recognize `$$`-fenced display math: an opening `$$` alone on its line,
    /// the expression, and a closing `$$`, rendered as a block-level
    /// `<math display="block">` element.
    ///
    /// Worth having as a construct even though raw MathML already survives the
    /// renderer: `<math>` is not on CommonMark's HTML-block tag list, so an
    /// expression written directly into the source lands *inside a paragraph*,
    /// where it cannot be centred, cannot take block margins, and cannot carry
    /// the `break-inside: avoid` the PDF paginator reads. This makes it a real
    /// block.
    ///
    /// Off by default, on the same reasoning as `verseBlocks` and
    /// `definitionLists`. Applies only to the source-parsing render methods.
    public var mathBlocks: Bool

    /// Recognize `$…$` inline math within a line of prose.
    ///
    /// Separate from `mathBlocks` rather than folded into one `math` flag,
    /// because the two carry very different risk. A `$$` fence alone on its
    /// line is unambiguous; a lone `$` is a currency symbol far more often than
    /// it is a delimiter, so a consumer should be able to take display math
    /// without inline. The span rules are deliberately strict — content must
    /// not begin or end with whitespace, and an unparseable span stays literal
    /// — which leaves `$5 and $10` alone, but no rule makes prose entirely
    /// safe. Off by default.
    ///
    /// Unlike the block constructs this is *not* a source pre-pass: it happens
    /// in the emitter on a `Text` run, exactly as `highlightMarks` does, so it
    /// applies to already-parsed documents too.
    public var inlineMath: Bool

    /// What the text between math delimiters is written in, and how it becomes
    /// MathML. Consulted only when `mathBlocks` or `inlineMath` is on.
    ///
    /// The default validates and normalizes MathML through `MathScribe`'s
    /// object model. `PassthroughMathDialect` emits the source unchanged, and a
    /// consumer's own conformer can bring another notation entirely.
    public var mathDialect: any MathDialect

    public init(headingAnchors: Bool = false,
                slugStrategy: SlugStrategy = .standard,
                softBreak: SoftBreak = .space,
                rawHTMLPolicy: RawHTMLPolicy = .pass,
                codeLanguageClassPrefix: String? = "language-",
                taskListCheckboxes: Bool = true,
                highlightMarks: Bool = true,
                parsesFrontmatter: Bool = true,
                prettyPrint: Bool = false,
                verseBlocks: Bool = false,
                definitionLists: Bool = false,
                mathBlocks: Bool = false,
                inlineMath: Bool = false,
                mathDialect: any MathDialect = MathMLDialect()) {
        self.headingAnchors = headingAnchors
        self.slugStrategy = slugStrategy
        self.softBreak = softBreak
        self.rawHTMLPolicy = rawHTMLPolicy
        self.codeLanguageClassPrefix = codeLanguageClassPrefix
        self.taskListCheckboxes = taskListCheckboxes
        self.highlightMarks = highlightMarks
        self.parsesFrontmatter = parsesFrontmatter
        self.prettyPrint = prettyPrint
        self.verseBlocks = verseBlocks
        self.definitionLists = definitionLists
        self.mathBlocks = mathBlocks
        self.inlineMath = inlineMath
        self.mathDialect = mathDialect
    }
}

/// Turns heading text into unique-in-document slugs. One instance per render
/// pass (or outline build), so deduplication counts reset per document and the
/// renderer's `id`s and `DocumentOutline`'s slugs agree when built with the
/// same strategy over the same document.
struct SlugGenerator {
    let strategy: HTMLRenderOptions.SlugStrategy
    private var seenCounts: [String: Int] = [:]

    init(strategy: HTMLRenderOptions.SlugStrategy) {
        self.strategy = strategy
    }

    mutating func slug(for text: String) -> String {
        let base: String
        switch strategy {
        case .standard:
            base = Self.standardSlug(for: text)
        case let .custom(makeSlug):
            base = makeSlug(text)
        }
        let count = seenCounts[base, default: 0]
        seenCounts[base] = count + 1
        return count == 0 ? base : "\(base)-\(count)"
    }

    /// GitHub-style slug: lowercase, keep alphanumerics/hyphens/underscores,
    /// spaces to hyphens, drop the rest.
    static func standardSlug(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var output = ""
        output.unicodeScalars.reserveCapacity(trimmed.unicodeScalars.count)
        for scalar in trimmed.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                output.unicodeScalars.append(scalar)
            } else if scalar == " " {
                output.append("-")
            }
        }
        return output.isEmpty ? "section" : output
    }
}
