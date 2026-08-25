# mdscribe

A command-line Markdown converter, and the `mdscribe` executable product of
the [`MarkdownScribe`](../MarkdownScribe/) package it is built on. It exists to
drive MarkdownScribe's export-format development independently of any app,
against arbitrary local files — which also makes it the cheapest way to
exercise a change to the output before touching any UI.

## Usage

```
mdscribe <input.md> -o <output.ext> [options]
```

The output format is inferred from the `-o` path's extension: `.html` / `.htm`
or `.pdf`. Never a flag.

Page setup and styling come from **flags and defaults only**. A document's front
matter carries editorial metadata — `title`, `author`, `subject`, `keywords`,
which reach the PDF's info dictionary and any `{title}`/`{author}` running head
— but it never decides how the page looks. The same source has to convert the
same way wherever it runs.

### HTML

Without flags, output is a self-contained document with readable default
typography, titled from the front matter's `title` field or the input filename.

| Flag | Effect |
|---|---|
| `--css <path-or-url>` | Link this stylesheet and generate nothing else. |
| `--no-default-style` | Omit the base stylesheet. |
| `--body-font`, `--code-font` | CSS `font-family` values, verbatim. |
| `--body-margin` | CSS `margin` for `<body>`, e.g. `0.5in` or `2rem auto`. |
| `--background`, `--text-color` | Any CSS color. |
| `--custom-css <file.css>` | Appended after the generated styles, so it wins. |

### PDF

| Flag | Effect |
|---|---|
| `--page-size` | a3, a4, a5, b5, letter, half-letter, legal, tabloid. |
| `--orientation` | portrait or landscape. |
| `--page-margin` | `1in`, `72pt`, or a bare number read as points. |
| `--font-size` | `11pt` or `12` (4–72pt). |
| `--page-numbers` / `--no-page-numbers` | Draw page numbers. |

### Math

| Flag | Effect |
|---|---|
| `--math-dialect` | `auto` (default), `latex`, `mathml`, or `passthrough`. |
| `--inline-math` | Also recognize `$…$` spans in prose. Off by default. |

### Images

`--images embed|preserve|collect`, with `--image-folder <name>` for `collect`.

- `embed` — base64 `data:` URIs, so the output is one self-contained file.
- `preserve` — every `src` left exactly as written. **The HTML default**, since
  output normally sits beside its images on disk.
- `collect` — copied into a folder beside the output file, `src` rewritten to
  match. Duplicate basenames from different directories are disambiguated.

PDF always embeds: WebKit gives string-loaded content no file access, so an
unembedded image simply isn't in the document.

### Templates

`--template` (pandoc-style) takes a complete HTML file (composition is
MarkdownScribe's `HTMLDocument`):

- The converted output replaces the template's `<body></body>` content — or, if
  the body contains a `${body}` marker, splices in exactly there (so wrapper
  markup like `<main>…</main>` survives).
- `${name}` variables — including the document's front-matter fields — are
  substituted throughout the rest of the template, e.g.
  `<meta name="author" content="${author}">`.
- Everything else (doctype, `<head>` CSS/meta/`<title>`, `<body>` attributes)
  passes through verbatim.

A template brings its own appearance, so the HTML styling flags above are
skipped when one is given.

### Errors

A bad *flag* fails with an explanation rather than falling back: the user is
right there, and silently ignoring what they asked for is worse than stopping.
Unknown or missing output extensions and unparseable flags exit 64; read/write
failures and invalid templates exit 1. Images that can't be found or copied are
warnings on stderr — one bad figure shouldn't cost the whole conversion.

## Building

From the package root (the directory holding `Package.swift`):

```
swift build            # debug build; binary at .build/debug/mdscribe
swift run mdscribe …   # build-and-run
swift test             # the whole package's tests, library and CLI
```

The tool lives in the same package as the library it converts with, so a change
to MarkdownScribe is picked up on the next build with no version dance. Library
consumers depend on the `MarkdownScribe` product alone and never build this.

## Source extensions

Verse blocks (`:::verse`), definition lists, and `$$` display math are all
**on**, matching Bel Writer. The library defaults them off, since none is
CommonMark.

`$$` fences hold either LaTeX or MathML: `--math-dialect` defaults to `auto`,
which reads the expression and picks — a leading `<` means MathML, anything else
means LaTeX. Pass `latex` or `mathml` to pin one, or `passthrough` to emit the
source unchecked. An expression the dialect rejects is left visible and marked
(`class="math-error"`) rather than dropped, so a typo costs you a rendering, not
a paragraph.

Inline `$…$` math is **off** unless you pass `--inline-math`. A lone `$` is a
currency symbol far more often than a delimiter, and the span rules — content
must not begin or end with whitespace, and the closing `$` must not be followed
by a digit — leave `$5 and $10` and `$5-$8` alone but cannot make prose entirely
safe.

## Known gaps

Rendering runs without `.parseBlockDirectives`, so `@scenebreak` and the
editorial directives come through as literal paragraphs rather than as the app
renders them. Closing this needs a directive customizer here matching Bel
Writer's `BelWriterDirectives`.

