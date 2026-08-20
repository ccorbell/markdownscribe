# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A SwiftPM package with two products: `MarkdownScribe`, a UI-agnostic static
library that converts Markdown to HTML and paginated PDF, and `mdscribe`, a CLI
built on it. The code was extracted from the Bel Writer app, which is the
reference consumer; the library keeps no UI-framework imports so it also suits a
server or a script.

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
  → source pre-passes: VerseExtractor, then DefinitionListExtractor  (each leaves a sentinel)
  → parse(_:options:)  — swift-markdown, once, never re-parsed
  → Emitter (the MarkupVisitor inside HTMLRenderer.swift) → body fragment
  → SourceSentinel.splicing: verse / definition-list HTML swapped back in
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

- **Verse runs before definition lists.** Verse removes its content from the
  source entirely, so the definition-list scan can never misread a `:` line
  inside verse, or a `:::` fence as a term.
- Sentinels are stripped from the source **once**, in `renderBody`, before any
  pre-pass. A pre-pass must never sanitize a source an earlier pass wrote into.
- Verse replaces its lines *in place, preserving line count*, so source ranges
  elsewhere in the document stay valid.
- The same `Emitter` renders the document, verse lines, and definition content,
  so customizing hooks apply inside those constructs exactly as outside.

Adding another source-level construct means following the same shape: a
directory with `Extractor` / `HTML` / model files, a new tag in `SourceSentinel`,
and a splice call in `renderBody`.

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
- The library defaults `verseBlocks` / `definitionLists` **off** (non-CommonMark);
  the CLI turns both **on**, matching Bel Writer.
- The library product is explicitly `.static`: with the automatic type, Xcode's
  build-for-testing switches it to a dynamic framework and consumers of the
  re-exported `Markdown` module fail to link.
- `@_exported import Markdown` means one `import MarkdownScribe` gives the full
  AST. Nothing here re-parses a document the consumer already parsed.

## Testing conventions

- **Fixtures**: `Tests/MarkdownScribeTests/Fixtures/<name>.md` must render with
  default options to exactly `<name>.html`. Dropping in a new pair adds a case
  automatically — no registration.
- Verse and definition lists have conformance suites of paired source and
  expected HTML; those cases are the contract, and the rest of each suite covers
  the machinery.
- `SourceLineBreaks` (`wrap` / `unwrap`) is rendering-neutral by contract, and
  excludes frontmatter, verse, `$$` math and definition lists via a line mask
  that reuses `DefinitionListExtractor.lineMask` and `VerseFence` — so the mask
  cannot drift from the pre-passes. Keep it that way.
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
