# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A SwiftPM package with three products: `MarkdownScribe`, a UI-agnostic static
library that converts Markdown to HTML and paginated PDF; `MathScribe`, the math
object model with its MathML codec and LaTeX parser; and `mdscribe`, a CLI
built on both. The Markdown code was extracted from the Bel Writer app, which is
the reference consumer; the math code came from the MathScribe prototype. Neither
library imports a UI framework, so both also suit a server or a script.

**`MathScribe` depends on nothing** — not swift-markdown, not WebKit, not
AppKit/UIKit. That is a constraint, not an accident: it is what lets a consumer
take the notation model alone, on any platform, including one with no web view
(Lexolotl's watchOS target is the live case). Nothing may be added to that target
that does not build everywhere. `MarkdownScribe` depends on it and re-exports it,
so one import still reaches both ASTs.

`HTMLEscaping` lives in `MathScribe` for that reason and no other: the MathML
serializer needs exactly the same escaping, and a dependency the other way is
impossible. It is re-exported, so it is still `HTMLEscaping` from either side.

Read `README.md` (library) and `Sources/mdscribe/README.md` (CLI) first — they
are current and cover the public surface and every flag.

## Commands

```
swift build                       # library + CLI (binary at .build/debug/mdscribe)
swift test                        # whole suite: ~557 tests, ~2s, headless
swift test --filter VerseTests    # one suite (matches suite or test names)
swift run mdscribe in.md -o out.pdf --page-size a5
```

Tests use **swift-testing**, not XCTest: `import Testing`, `@Suite` / `@Test`,
`#expect` / `#require`, `@testable import MarkdownScribe`. The WebKit PDF suites
run fine with no windowing session — nothing about the test suite needs a GUI.

## Pipeline

One conversion, end to end (`HTMLRenderer.render` → `renderBody`,
`Sources/MarkdownScribe/HTMLRenderer.swift:49`):

```
source
  → preprocess: Frontmatter.split, then ${name} substitution (VariableSubstitution)
  → source pre-passes: MathExtractor, InlineMathExtractor, VerseExtractor,
                       DefinitionListExtractor (each leaves a sentinel)
  → TypographicPunctuation.parse — swift-markdown, twice when punctuation is
                    typographic (see below), never again after that
  → Emitter (the MarkupVisitor inside HTMLRenderer.swift) → body fragment
  → SourceSentinel: definition-list, verse, display-math, then inline-math
                    HTML swapped back in
  → HTMLDocument.compose → complete HTML
  → WebKitPDFRenderer: measure (JS) → PDFPaginator → per-page slices → PDFAssembler → PDF
```

### Source pre-passes and sentinels

`:::verse` blocks and definition lists cannot be AST nodes: swift-markdown's
`Markup` types are structs over an opaque store with internal initializers, so
the AST is closed. Both are therefore lifted out of the *source* before parsing
and replaced by a `SourceSentinel` — a Private Use Area–delimited marker that
parses as ordinary paragraph text (raw HTML would be hostage to
`rawHTMLPolicy`). After rendering, the sentinel's line is swapped for the
construct's HTML, re-indented to match.

Invariants to preserve when touching this area:

- **Extraction order: display math, inline math, verse, definition lists.** A
  `$$` interior is opaque source that may contain anything, so extracting it
  first is what stops the later passes reading `:` lines or `:::` runs inside an
  expression. Inline math goes second, so a `$$` fence is never read as two `$`
  delimiters and a display block's interior is already gone. Verse then removes
  its content entirely, so the definition-list scan can never misread a `:` line
  inside verse, or a `:::` fence as a term.
- **Splice order is the reverse of what you would guess: math splices *last*.**
  Extraction order decides what each pass may see; splice order decides where a
  sentinel can still be found. A `$$` block or a `$…$` span written inside verse
  or a definition leaves its sentinel in that construct's content, which only
  exists in the fragment once that construct has been spliced in.
- **Inline math's sentinel sits inside a line, not alone on one**, so it splices
  through `SourceSentinel.replacingInline` rather than the line-based
  `splicing`. That is the only structural difference between it and the block
  constructs.
- Sentinels are stripped from the source **once**, in `renderBody`, before any
  pre-pass. **No pre-pass may sanitize its own input** — `VerseExtractor` used
  to, harmlessly while it ran first, and it silently destroyed math's sentinels
  the moment something ran before it. A pass that strips delimiters is a pass
  that cannot be reordered.
- Each pass replaces its lines *in place, preserving line count*, so source
  ranges elsewhere in the document stay valid.
- The same `Emitter` renders the document, verse lines, and definition content,
  so customizing hooks apply inside those constructs exactly as outside.

Adding another source-level construct means following the same shape: a
directory with `Extractor` / `HTML` / model files, a new tag in `SourceSentinel`,
and a splice call in `renderBody`.

### Typographic punctuation

`HTMLRenderOptions.punctuation` sets curly quotes in a language's style
(`QuoteStyle`), apostrophes, dashes and ellipses — or leaves everything as
typed. It lives in `Typography/`. Things that are easy to get wrong:

- **Why the document is parsed twice.** swift-markdown merges a backslash escape
  into the text around it, so after one parse `\"` and `"` are the same
  character. cmark's own smart option *does* know the difference, but it only
  sets English quotes and cannot tell an apostrophe from a closing single quote
  (both U+2019). So `TypographicPunctuation.parse` parses once with smart
  punctuation and once without, aligns each `Text` run with its twin, and
  re-decides only the curly characters that stand where the plain parse has a
  straight quote. Escapes and author-typed curly quotes are identical in both
  and stay put. Dashes and ellipses are taken from cmark as they are. If the two
  trees ever disagree in shape, the run is converted from plain text instead:
  deterministic, but without the escape hatch.
- **Every parse the emitter renders goes through `Emitter.parseProse`** — the
  body, verse lines, verse directive lines, and definition-list content. A new
  render path that calls `parse` directly silently loses the setting.
- **Never rebuild the tree with `MarkupRewriter`.** swift-markdown's tree is
  persistent: changing a node that still has a parent rebuilds every ancestor,
  and the rewriter does that per paragraph, so a 260,000-word document took
  seconds. `TextReplacer` detaches each node before rebuilding it. The
  `asTyped` path is a single parse, and typographic runs at about 2.5× that.
- **Pairing scope is the block**; a verse block is one scope across its lines
  (`Emitter.sharingQuoteScope`, via `VerseHTML.Renderers.quoteScope`), and image
  alt text is a scope of its own.
- Front matter has no Markdown in it, so `TypographicPunctuation.converting` and
  `PDFDocumentInfo.applying(_:)` convert every straight quote; there is no
  escape to honor.

### Math

Two libraries, two jobs. `MathScribe` owns notation: `MathNode` is the source of
truth, and every notation is a codec over it. `MathMLSerializer` and
`MathMLParser` are inverses; `LaTeXParser` reads the other direction into the
same model. Round-trip tests across `MathSamples` hold the MathML pair to that,
and `MathSamples` is meant to have one entry per construct — an unsampled
construct is an unproven one.

Adding a construct touches four places in lockstep: a `MathNode` case, a
serializer branch, a parser branch, and a `MathSamples` entry. The MathML parser
throws `unsupportedElement` rather than degrading, deliberately, to surface
coverage gaps.

**`MathNode` is a semantic model, not a DOM mirror.** It carries only the
attributes that change what an expression *means*: `barred:` on a fraction
(`linethickness="0"`, which is what makes a binomial), `MathLength` on a space,
and per-column `[MathColumnAlignment]` on a table. Everything else an author
writes is dropped — but **never silently**. `MathMLParser.parseReportingAttributes`
returns the losses, `MathMLDialect` surfaces them through the diagnostics-taking
`MathDialect` method, and `UnmodelledAttributeTests` pins that the canonical
markup the serializer emits loses nothing. This mattered enough to organise a
whole phase around: the parser used to bind `attributeDict` and never read it, so
`<mo stretchy="false">|</mo>` came back as `<mo>|</mo>` and rendered stretched,
and the node-to-node round-trip tests could not possibly catch it.

`PassthroughMathDialect` is the standing escape hatch for anything the model will
never carry. Reach for it rather than growing `MathNode` toward a DOM.

**The dialect types live in `MathScribe`, not `MarkdownScribe`.** Nothing about
`MathDisplay` or "source → MathML" is markdown-specific, and a consumer with no
Markdown parser wants a pluggable notation input just as much. `@_exported
import MathScribe` means every call site still reaches them unqualified.

**LaTeX scope is bounded on purpose.** `LaTeXSymbols` is the symbol table (Greek,
relations, operators, arrows, named functions); the structural commands live in
`LaTeXParser` because they take arguments. Out of scope by decision, not
oversight: `\mathbb`/`\mathcal` and friends (need `mathvariant`), `\newcommand`,
colour, `align`/`cases`, `\substack`, tags and numbering. A symbol table is the
part that expands without limit if nobody draws a line.

Three LaTeX facts worth not rediscovering:

- **Display style is a parse-time input.** `\sum_{i=1}^{n}` is `<munderover>` in
  a `$$` block and `<msubsup>` inline — two elements, not two stylings of one.
  `LaTeXParser.parse` therefore takes the `MathDisplay`, and `LaTeXMathDialect`
  must hand it to the *parser*, not just to the wrapper. Integrals are the
  exception that proves the rule: they are large operators that do *not* move
  limits, so `LaTeXSymbol` carries `movesLimits` separately from role.
- **Digits are lexed one at a time.** LaTeX's argument rule is per-token, so
  `\frac12` is one half and `x^12` is `x¹` then `2`. `parseSequence` reassembles
  runs where a run is wanted; `parseArgument` takes exactly one token.
- **`\left`/`\right` splice their fences as siblings, not around a nested row.**
  A stretchy `<mo>` sizes against its siblings in the enclosing `<mrow>`, so
  wrapping the content would leave the parentheses at text height.

`MarkdownScribe` owns the document side. Both `$$` display blocks and `$…$`
inline spans are source pre-passes; what sits between the delimiters is a
`MathDialect`, so the delimiter convention and the notation inside it stay
separable.

**The default dialect is `AutoMathDialect`**: a leading `<` means MathML,
anything else means LaTeX. Both are legitimately written inside `$$` here — raw
MathML is a documented path, and `$$` is a LaTeX convention — so dispatching lets
one document hold both with no flag. The discrimination is narrow and detectable:
no LaTeX expression begins with `<`.

A dialect failure is never fatal, but the two constructs answer it differently.
A **display block** stays visible carrying `MathHTML.errorClass`, because losing
an expression to a typo is worse than showing it unset, and in a live preview
every expression is briefly malformed while being typed. An **inline span** is
restored as the literal text the author typed: a flagged error box mid-sentence
reads worse than the `$x^$` that produced it.

**The block construct exists because of a parser fact, not for looks.** `<math>`
is not on CommonMark's HTML-block tag list, so raw MathML on its own line parses
as *inline* HTML and lands inside a `<p>` — where it cannot be centred, take
block margins, or carry the `break-inside: avoid` the paginator reads.

**Inline math was once an emitter-level transform and no longer is.** It matched
on a single `Text` run, exactly as `highlightMarks` does, so it only ever saw
spans the parser happened to leave intact — and the parser shreds
`$<mfrac>…</mfrac>$` into several nodes and splits `$a*b*c$` on the emphasis. It
therefore did nothing at all for a markup dialect. `InlineMathExtractor` runs
before the parser, which fixes every dialect at once. What that cost, and what to
keep in mind before touching it:

- **Code spans must be tracked by hand** (backtick runs), where the emitter
  version inherited the exemption from the parser for free.
- A candidate span **may not cross a code span**. Without that rule the opener in
  ``a price of $10, plus `$x$` in code`` reaches into the code span for its
  closer and swallows the prose between. Skipping backticks in the outer scan is
  not enough — `validClose` needs the rule too.
- Span rules are **Pandoc's**, and each clause earns its place: content non-empty,
  not beginning or ending with whitespace, and the closer not followed by a
  digit. The first two leave `$5 and $10` alone; only the third saves `$5-$8`.
- Being source-level, it does not apply to `renderFragment(_ document:)`.

### Rendering vs. wrapping vs. styling

Three separate concerns, deliberately:

- `HTMLRenderer` produces the **body fragment** (and, via `render(markdown:in:)`,
  a complete document).
- `HTMLDocument` is the **outer wrapper** — built-in minimal one, or a caller's
  complete HTML template with `${body}` / `${name}` substitution. The fragment is
  inserted last and never scanned for markers, so content can't act as a token.
- `HTMLStyle` / `PDFStyle` generate **CSS only** — no file reads, no network, no
  font resolution. Both wrap the shipped default stylesheet in
  `@layer markdownscribe.base`, so a caller's unlayered CSS wins regardless of
  source order.

The two default stylesheets are real `.css` resources reached through
`Bundle.module`; they are declared in `Package.swift` and tests assert both load,
so a packaging regression fails the suite instead of silently emitting unstyled
output.

### Customization seam

`HTMLRenderCustomizing` is a protocol of optional per-node hooks, each returning
`String?` where `nil` means "fall back to the default emitter" — so a consumer
overrides just what it cares about without subclassing. `html(for: BlockDirective)`
is first-class, for literary constructs. Returned strings are emitted verbatim;
the implementation owns its own escaping (`HTMLEscaping`).

The image strategies are built on this seam, not on special cases in the emitter:
`InlineImageCustomizer` (data: URIs) and `CollectingImageCustomizer`. Collection
**plans** the copy and never performs it — only the host has the sandbox scope —
so the CLI does the actual copying itself.

### PDF engine

`WKWebView.createPDF` is a *snapshot* API: it ignores `@page` and emits one page
as tall as the document. So pagination is this package's own job, and it is split
so that the interesting part is testable without WebKit:

- `WebKitPDFRenderer` evaluates a measurement script, gets legal break offsets
  each carrying a penalty, then slices via `WKPDFConfiguration.rect`.
- `PDFPaginator` is pure and synchronous: it scores break candidates by penalty
  (widow/orphan, inside-heading, after-heading …) against `blankSpaceWeight`
  rather than breaking greedily. **The penalty scale is shared with the JS
  measurement script — keep the two in step.**
- `PDFAssembler` draws the slices with `CGPDFContext`, deliberately not PDFKit,
  and sets the info dictionary (WebKit drops `<meta>` and even `<title>`).
- `PDFLinks` re-creates hyperlinks, because `drawPDFPage` copies a slice's
  content and none of its annotations (and WebKit's own internal-link
  destinations dangle anyway). A second script, run after pagination, reports
  link line boxes and `#fragment` targets; `PDFLinks.layout` maps them onto the
  chosen pages, and the assembler writes URI links and destinations (resolved to
  explicit page refs) with `CGPDFContext`. `file:`/`about:`/`javascript:`-style 
  links are dropped, and a fragment with no matching `id` gets no link. Link 
  measurement never fails an export — a script error yields a PDF without links.
- `cssPointScale = 72/96` is load-bearing: without it every export is 4/3 too
  large. The measurement script reports CSS pixels; page geometry stays in points.

Threading: the sync `renderPDF` blocks and is for callers with no async context
(`mdscribe`). Called on the main thread — a CLI, whose run loop is not running —
it *spins* the run loop rather than blocking, which is also what gives WebKit a
live run loop. The async form is what apps should use. Do not "simplify" either
path onto a background thread.

## Policies that are decisions, not accidents

- **Front matter carries editorial metadata only** (`title`, `author`, `subject`,
  `keywords`). Page setup and styling come from the caller/flags, so one source
  converts the same way everywhere. Do not add geometry or appearance keys.
- **The CLI never takes a format flag** — it is inferred from the `-o`
  extension (`OutputFormat.infer`). A new format adds a case, its extensions and
  an `export` implementation.
- **CLI precedence is flags > defaults**, with overrides kept as optionals in
  `ExportOverrides` so growing the set never changes an unflagged run.
- **A bad flag stops the run** (exit 64 for unparseable flags/extensions, 1 for
  I/O and template failures); **image problems are stderr warnings**, never fatal.
- Image default differs by format: HTML `preserve`, PDF always embeds (WebKit
  gives string-loaded content no file access).
- The library defaults `verseBlocks` / `definitionLists` / `mathBlocks` **off**
  (non-CommonMark); the CLI turns all three **on**, matching Bel Writer. Both
  leave `inlineMath` off, and now for one reason only — a lone `$` is a currency
  symbol far more often than a delimiter, so a manuscript full of prices should
  not need escaping to convert. `--inline-math` turns it on, and unlike before it
  now buys something real.
- `--math-dialect auto|latex|mathml|passthrough` selects the notation, defaulting
  to `auto`. It is a flag rather than an inference from the document, on the same
  principle as page setup: the same source converts the same way everywhere.
  `auto` is itself an inference, but a narrow and documented one.
- The library product is explicitly `.static`: with the automatic type, Xcode's
  build-for-testing switches it to a dynamic framework and consumers of the
  re-exported `Markdown` module fail to link.
- `@_exported import Markdown` means one `import MarkdownScribe` gives the full
  AST. Nothing here re-parses a document the consumer already parsed. The same
  goes for `@_exported import MathScribe` and the notation model.

## Testing conventions

- **Fixtures**: `Tests/MarkdownScribeTests/Fixtures/<name>.md` must render with
  default options to exactly `<name>.html`. Dropping in a new pair adds a case
  automatically — no registration.
- Verse and definition lists have conformance suites of paired source and
  expected HTML; those cases are the contract, and the rest of each suite covers
  the machinery.
- `SourceLineBreaks` (`wrap` / `unwrap`) is rendering-neutral by contract, and
  excludes frontmatter, verse, `$$` math and definition lists via a line mask
  that reuses `DefinitionListExtractor.lineMask`, `MathExtractor.lineMask` and
  `VerseFence` — so the mask cannot drift from the pre-passes. Keep it that way.
  Note `isHazardousLineStart` is deliberately *broader* than
  `MathExtractor.isFence`: wrapping asks whether a word could *become* block
  syntax at line start, extraction asks what a line already is. Do not
  consolidate those two — it has been tried, and the test suite catches it.
- The PDF suites include one that measures rendered **ink**, because a uniform
  scaling error is invisible to any test counting pages or characters.

## Notes

- The PDF sources cite `docs/engineering/pdf-webkit-findings.md` by section —
  the measured WebKit behavior the engine's design answers to. Read it before
  changing anything under `Sources/MarkdownScribe/PDF/`.
- Verse and definition lists were built from working specs that no longer exist.
  Their comments describe the behavior directly; do not reintroduce section or
  example references to an external document.
- Known gap: the CLI renders without `.parseBlockDirectives`, so `@directive`
  blocks come through as literal paragraphs. Closing it needs a directive
  customizer in `mdscribe` matching Bel Writer's.
- Known gap: `SourceLineBreaks.wrap` can move a `$…$` span across a line
  boundary, and `InlineMathExtractor` scans line by line, so a split span stops
  being recognized. The line mask protects `$$` blocks but cannot reach inside a
  line. `InlineMathLineBreakTests` records the behavior — a wrap/unwrap round
  trip is safe, rendering the wrapped intermediate is not. Fixing it means
  teaching `wrap` to treat a span as unbreakable.
