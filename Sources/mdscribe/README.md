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

`$$` fences hold MathML, validated and normalized through MathScribe's object
model on the way out; markup the parser does not cover yet is left visible and
marked rather than dropped.

## Known gaps

Rendering runs without `.parseBlockDirectives`, so `@scenebreak` and the
editorial directives come through as literal paragraphs rather than as the app
renders them. Closing this needs a directive customizer here matching Bel
Writer's `BelWriterDirectives`.

Inline `$…$` math is off, and would do nothing if it were on: it is recognized
on a text run, and a span whose content is markup never survives parsing as one
run. See the library's CLAUDE.md.
