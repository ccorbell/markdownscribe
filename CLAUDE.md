# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A SwiftPM package with three products: `MarkdownScribe`, a UI-agnostic static
library that converts Markdown to HTML and paginated PDF; `MathScribe`, the math
object model and MathML codec it renders mathematics with; and `mdscribe`, a CLI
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
swift test                        # whole suite: ~370 tests, ~2s, headless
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
  → source pre-passes: MathExtractor, VerseExtractor, DefinitionListExtractor
                       (each leaves a sentinel)
  → parse(_:options:)  — swift-markdown, once, never re-parsed
  → Emitter (the MarkupVisitor inside HTMLRenderer.swift) → body fragment
  → SourceSentinel.splicing: definition-list, then verse, then math HTML swapped back in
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

- **Extraction order: math, then verse, then definition lists.** A `$$` interior
  is opaque source that may contain anything, so extracting it first is what
  stops the two later passes reading `:` lines or `:::` runs inside an
  expression. Verse then removes its content entirely, so the definition-list
  scan can never misread a `:` line inside verse, or a `:::` fence as a term.
- **Splice order is the reverse of what you would guess: math splices *last*.**
  Extraction order decides what each pass may see; splice order decides where a
  sentinel can still be found. A `$$` block written inside verse or a definition
  leaves its sentinel in that construct's content, which only exists in the
  fragment once that construct has been spliced in.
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

### Math

Two libraries, two jobs. `MathScribe` owns notation: `MathNode` is the source of
truth, `MathMLSerializer` and `MathMLParser` are inverses over it, and round-trip
tests across `MathSamples` hold them to that. Adding a construct touches four
places in lockstep — a `MathNode` case, a serializer branch, a parser branch, and
usually a `MathSamples` entry. The parser throws `unsupportedElement` rather than
degrading, deliberately, to surface coverage gaps.

`MarkdownScribe` owns the document side. `$$` display math is a source pre-pass
like the others; what sits between the delimiters is a `MathDialect`, so the
delimiter convention and the notation inside it stay separable (`MathMLDialect`
validates and normalizes through the object model; `PassthroughMathDialect` does
not; a consumer can bring LaTeX). A dialect failure is never fatal: the source is
emitted as literal text carrying `MathHTML.errorClass`, because losing an
expression to a typo is worse than showing it unset, and in a live preview every
expression is briefly malformed while it is being typed.

**The construct exists because of a parser fact, not for looks.** `<math>` is not
on CommonMark's HTML-block tag list, so raw MathML on its own line parses as
*inline* HTML and lands inside a `<p>` — where it cannot be centred, take block
margins, or carry the `break-inside: avoid` the paginator reads.

**Known limit: `inlineMath` does not work with a markup dialect.** It is
recognized on a `Text` run, exactly as `highlightMarks` is, and the parser shreds
`$<mfrac>…</mfrac>$` into `Text "$"` + several `InlineHTML` nodes + `Text "$"` —
no single run ever holds the span. So it fires only for a dialect whose source is
plain text (LaTeX), never for the default MathML one. `InlineMathMarkupLimitTests`
pins this so it cannot regress into a surprise; `mdscribe` leaves the option off.
Moving it to a source pre-pass would fix it, at the cost of having to track code
spans by hand — which the emitter-level version gets for free, since the parser
has already made a code span its own node.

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
  (non-CommonMark); the CLI turns all three **on**, matching Bel Writer. It
  leaves `inlineMath` off — see the known limit above, and note that a lone `$`
  is a currency symbol far more often than a delimiter.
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
