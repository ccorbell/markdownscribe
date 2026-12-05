# MarkdownScribe

A UI-agnostic Swift library for parsing Markdown and converting it to other
formats — HTML and paginated PDF — plus **`mdscribe`**, a command-line tool
built on it.

It also renders **mathematics**: an object model for notation, MathML and LaTeX
codecs over it, and `$$` display-math blocks and `$…$` inline spans in Markdown
source.

It is built on [swift-markdown](https://github.com/swiftlang/swift-markdown),
which it re-exports: one `import MarkdownScribe` gives you the full document
AST alongside the renderers, and nothing in the package re-parses a document
you have already parsed. There are no UI-framework imports, so the library
suits an app, a server, or a script equally.

## Products

| Product | Kind | What it is |
|---|---|---|
| `MarkdownScribe` | static library | The parser, renderers and analysis utilities. |
| `MathScribe` | static library | The math object model, its MathML codec, and a LaTeX parser. |
| `mdscribe` | executable | A CLI converter over the library — see [its README](Sources/mdscribe/README.md). |

`MathScribe` depends on nothing — not swift-markdown, not WebKit, not a UI
framework — so a consumer that only needs mathematics can take it alone, on any
platform, including one with no web view to render into. `MarkdownScribe`
depends on it and re-exports it, so one `import MarkdownScribe` still reaches
everything.

The CLI ships in the same package as the library it converts with, so a change
to the output can be exercised against real files without an app in the way.
Depending on the library product does not build it.

## Requirements

Swift 6.1 · macOS 15+ / iOS 18+ / visionOS 2+. The PDF engine additionally
needs WebKit. `mdscribe` itself is developed and used on macOS.

## Installation

```swift
.package(url: "https://github.com/ccorbell/markdownscribe.git", from: "1.0.0")
```

```swift
.product(name: "MarkdownScribe", package: "MarkdownScribe")
```

## Using the library

Markdown in, a complete HTML document out:

```swift
import MarkdownScribe

let html = HTMLRenderer().render(markdown: source)
```

`renderFragment(markdown:)` returns body content only, for callers that own
their outer wrapper.

**Options** are conservative by default — close to CommonMark, apart from two
source conventions this package adds, which stay off until asked for:

```swift
var options = HTMLRenderOptions()
options.verseBlocks = true       // ::: verse fenced blocks
options.definitionLists = true   // PHP Markdown Extra-style term/: definition
options.mathBlocks = true        // $$ display math
options.inlineMath = true        // $…$ inline math
let renderer = HTMLRenderer(options: options)
```

**Typographic punctuation** is on by default, with English quotes: straight
quotes become curly, apostrophes become U+2019, and `--`, `---` and `...` become
en dash, em dash and ellipsis. Pass a document's language to set its own quotes,
or turn the whole thing off:

```swift
options.punctuation = .typographic(.forLanguage("fr-CA"))   // « … » with U+202F
options.punctuation = .asTyped                              // exactly as written
```

Only prose converts. Code, math, raw HTML, link destinations and autolinks
never do, and a backslash-escaped `\"` or `\'` stays straight. Quote styles
cover English, French, German (and Swiss German), Greek, Spanish, Italian,
Portuguese, Russian, Polish, Czech and Dutch; anything else gets English. For
text outside the body, such as a title in a running head,
`TypographicPunctuation.converting(_:quotes:)` and `PDFDocumentInfo.applying(_:)`
apply the same rules to a plain string.

**Mathematics** has two halves. `MathScribe` owns the notation: `MathNode` is an
editable object model, and every notation is a codec over it. `MathMLSerializer`
and `MathMLParser` are inverses, so MathML round-trips; `LaTeXParser` reads the
other direction into the same model.

```swift
let fromMathML = try MathMLParser.parse("<mfrac><mi>a</mi><mi>b</mi></mfrac>")
let fromLaTeX  = try LaTeXParser.parse("\\frac{a}{b}")
fromMathML == fromLaTeX                          // true — one model, two notations
let mathML = MathMLSerializer.mathMLDocument(for: fromLaTeX)
```

`MathNode` is a *semantic* model, not a DOM mirror: it carries the attributes
that change what an expression means — whether a fraction has a rule, how wide a
space is, how a table's columns align — and reports the rest as dropped rather
than losing them silently (`MathMLParser.parseReportingAttributes`).

The LaTeX command set is deliberately bounded: fractions, roots, scripts,
accents, `\text`, `\left…\right`, the matrix environments, the fixed-width
spaces, and a symbol table covering Greek, relations, operators, arrows and the
named functions. Font-variant commands, `\newcommand`, colour and the alignment
environments are out — `PassthroughMathDialect` is the way to render anything the
model will not carry.

`MarkdownScribe` owns the document side: `options.mathBlocks` recognizes a `$$`
fence and renders it as a block-level `<math>` element, and `options.inlineMath`
recognizes `$…$` spans in prose. The block construct earns its keep — `<math>` is
not on CommonMark's HTML-block tag list, so raw MathML on its own line parses as
*inline* HTML and lands inside a paragraph, where it can be neither centred nor
kept off a page break.

What goes between the delimiters is a `MathDialect`. The default,
`AutoMathDialect`, reads the source and picks: a leading `<` means MathML,
anything else means LaTeX, so a document can hold both with no flag.
`MathMLDialect` and `LaTeXMathDialect` pin one notation, `PassthroughMathDialect`
emits the source unchanged, and a consumer's own conformer can bring another
notation entirely.

Display style is a parse-time input, not a later styling choice: `\sum_{i=1}^{n}`
stacks its limits in a `$$` block and sets them beside the operator inline, which
is `<munderover>` against `<msubsup>` — two elements, not two stylings of one.

**Styling and wrappers** are a separate concern from rendering. `HTMLDocument`
is the outer wrapper — the built-in minimal one, or your own complete HTML file
as a template, with `${body}` and `${name}` substitution. `HTMLStyle` turns a
handful of user-facing choices into the CSS and `<link>` elements that go in
its head:

```swift
let style = HTMLStyle(bodyFont: .family("Georgia, serif"),
                      backgroundColor: "#fdfdfd")
let page = HTMLRenderer().render(markdown: source,
                                 in: HTMLDocument(language: "en").applying(style))
```

**PDF** takes the rendered HTML and paginates it:

```swift
let pdf = try WebKitPDFRenderer().renderPDF(
    html: page,
    pageSetup: PDFPageSetup(pageSize: .a4, margins: .uniform(pt: 72)))
```

**Analysis** utilities work off the parsed document:

```swift
let document = parse(source)
let outline = DocumentOutline(from: document)      // heading tree, anchor-compatible
let words = PlainText.wordCount(of: document)
let minutes = PlainText.readingTime(of: document)
```

## What it renders

- **CommonMark + GitHub-flavored** — tables, strikethrough, task lists
  (a bare URL stays plain text; `<…>` autolinks work) — with heading anchors, configurable soft-break and raw-HTML
  policies, and always-on escaping.
- **Front matter** — a leading `---` block of flat `key: value` pairs, stripped
  from the output and fed to `${name}` substitution. It carries *editorial
  metadata only* (`title`, `author`, `subject`, `keywords`): page setup and
  styling come from the caller, so one source converts the same way everywhere.
- **Typographic punctuation** in prose — quotes in the document language's
  style, apostrophes, dashes and ellipses — or punctuation exactly as typed.
- **Verse blocks** (`:::verse`), **definition lists**, and **math** — `$$`
  display blocks and `$…$` inline spans — all opt-in, all implemented as a
  source pre-pass and sentinel splice because the swift-markdown AST is closed
  to new node types. Inline math is a pre-pass for a second reason: the parser
  fragments a span holding markup or emphasis before any emitter could see it.
- **Images**, three ways: embed as `data:` URIs, preserve every `src` as
  written, or collect into a sidecar folder. Collection *plans* the copy rather
  than performing it, since only the host can acquire a sandbox scope.
- **PDF** with named page sizes, orientation, margins, running heads and page
  numbers. Mathematics is engraved by WebKit as vector text and treated as
  atomic by the paginator, so no page break falls through an expression.
- A **customization seam** (`HTMLRenderCustomizing`) of optional per-node hooks,
  including a first-class one for block directives; return `nil` from any of
  them to fall back to the default emitter.

Both default stylesheets ship as real `.css` resources, wrapped in
`@layer markdownscribe.base` so that a caller's own CSS wins without having to
know this package exists.

### About the PDF engine

`WKWebView.createPDF` is a *snapshot* API: it ignores `@page` and emits a single
page as tall as the whole document. Pagination is therefore this package's own
job — measure, paginate, slice, assemble — with break candidates scored by
penalty rather than taken greedily, and pages drawn with `CGPDFContext`. There
is no PDFKit in the generation path, so the engine runs with no windowing
session and emits exactly the geometry it computed.

Links stay live. External links become URI annotations, and a link to a
`#fragment` jumps to the element with that `id` — so a table of contents built
from heading anchors (`HTMLRenderOptions.headingAnchors`) works in the PDF as it
does in a browser. Links to local files are not written, since they would point
at the author's disk.

## Building and testing

```
swift build            # library + CLI
swift test             # the whole suite
swift run mdscribe …   # build and run the CLI
```

The test suite is fixture-based for rendering conformance (paired `.md`/`.html`
files), with further suites for options, customizing, escaping, analysis,
round-tripping, verse, definition lists, source formatting, images, HTML style
and PDF. The PDF suites include one that measures rendered *ink*, because a
uniform scaling error stays invisible to any test counting pages or characters.
