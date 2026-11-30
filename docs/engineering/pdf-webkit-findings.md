# PDF Export Phase 1 — WebKit Spike Findings

**Date:** 2026-07-20
**Environment:** macOS 26.4.1 (build 25E253), Apple Silicon.
Rendered via `mdscribe sample.md -o out.pdf` → `WebKitPDFRenderer` →
`WKWebView.createPDF(configuration:)`.
**Spec:** `development_notes/pdf-export-phase1-spike-spec.md`

The headline: **`createPDF` does not paginate on its own** — it is a
full-content snapshot API, not a print API, and it ignores `@page` entirely.
But `WKPDFConfiguration.rect` *does* give exact page geometry, and driving it
from measured line positions produces correct multi-page output. §1–§7 record
what WebKit does unaided; **§8 is where the phase landed**, and supersedes the
pessimistic conclusion the first pass of this document reached.

---

## 1. Does WebKit honor `@page { size }`?

**No.** The `@page` rule has no observable effect on `createPDF` output.

A 6-chapter document (`page-size: letter`, `page-margin: 1in`) produced:

```
pageCount: 1
page 1 mediaBox = (0, 0, 612, 2876)
```

One page, 612pt wide and **2876pt tall** — the entire document height in a
single continuous page. Height is content-driven; there is no page break
anywhere.

The 612pt width is *not* evidence that `@page { size }` was honored. It comes
from the `WKWebView` frame width, which `WebKitPDFRenderer` sets from
`PDFPageSetup.pageSize.widthPt`. The `page-size: a4` run confirms this:

```
page 1 mediaBox = (0, 0, 595, 3416)
```

595pt wide because the *frame* was 595pt; taller (3416pt) because the narrower
column reflows to more lines. If `@page` were driving anything, height would
have been 842.

**Consequence:** width is controllable today (via the frame), height is not
controllable at all, and true pagination is unavailable through this API.

## 2. Does WebKit honor `@page { margin }`?

**No.** With `page-margin: 1in` (72pt), the page-1 text bounding box was:

```
page1 text bounds: (8.0, 16.0, 594.98, 2833.5)
```

An 8pt left inset — that is the UA default `body { margin: 8px }`, not our
72pt. The `page-margin: 2in` run showed the same 8pt inset. The margin
component of `@page` is ignored along with the size.

**Consequence:** margins have to come from ordinary CSS (`body`/`@media print`
padding) rather than `@page` for as long as this API is the renderer.

## 3. Does anything resembling page numbers or margin-box content appear?

**No** — as expected, and now confirmed. With a single unpaginated page there
are no page boundaries for furniture to attach to, and no CSS margin-box
(`@top-center`, `@bottom-right`, …) content appears. `counter(page)` has
nothing to count.

This confirms the Phase 2 premise: **page numbers must be drawn in a
post-processing pass** (PDFKit), or come from a genuinely paginating renderer.

## 4. Are `author` / `subject` / `keywords` metas carried into the PDF info dict?

**No — and neither is `<title>`.** The complete document attributes:

```
Producer:     macOS Version 26.4.1 (Build 25E253) Quartz PDFContext
CreationDate: 2026-07-20 19:16:05 +0000
ModDate:      2026-07-20 19:16:05 +0000
```

No Title, Author, Subject, or Keywords. Grepping the PDF for the frontmatter
values (`C. Corbell`, `The Spike Document`) finds nothing. The `<meta>` tags are
injected into the head correctly (unit-tested), but WebKit's PDF context drops
all of them, including the `<title>` mapping the spec expected to survive.

**Consequence:** nothing usable comes through the HTML. The `<meta>` injection
in `WebKitPDFRenderer` is inert; it is retained only because it costs nothing
and a future renderer may honor it.

### Resolved: set at assembly time, no PDFKit (implemented)

The original conclusion here — "populating the info dict properly becomes a
Phase 2 PDFKit task" — was **wrong**, and is corrected. `CGPDFContext` accepts
an auxiliary-info dictionary with exactly the keys needed
(`kCGPDFContextTitle` / `Author` / `Subject` / `Keywords`, plus `Creator`).
Since `PDFAssembler` already opens the output context, this is a handful of
lines and no new dependency. Verified on the §1 sample:

```
Title:    The Spike Document
Author:   C. Corbell
Subject:  WebKit PDF pagination behavior
Keywords: pdf, webkit, markdown, spike
Creator:  MarkdownScribe
Producer: macOS Version 26.4.1 … Quartz PDFContext
```

Absent fields are omitted rather than written blank. Title precedence follows
the HTML path: frontmatter `title` beats the filename stem.

## 5. Do relative-path images resolve with `baseURL` set?

**No.** This reproduces the known `loadHTMLString` sandbox constraint already
documented for the Preview surface.

Controlled comparison, with `baseURL` set to the input file's directory and a
100×100 `figure.png` sitting beside the Markdown:

| Source                            | Image XObject in PDF |
| --------------------------------- | -------------------- |
| `![fig](figure.png)` (relative)    | 32×32 — broken-image placeholder |
| `![missing](nope.png)`             | none — alt text only |
| `![fig](data:image/png;base64,…)`  | **100×100 — the real image** |

The 32×32 object in the relative case is WebKit's broken-image icon, not the
figure. `loadHTMLString` gives the web content process a null origin with no
local file read access, and `baseURL` does not change that.

**Consequence:** the `baseURL` plumbing is in place and harmless, but images
will need the same treatment the Preview pipeline already uses — **inline them
as `data:` URIs** before rendering — or a switch to `loadFileURL(_:allowingReadAccessTo:)`.
This is a real gap for any document with figures.

## 6. Is the text selectable / vector?

**Yes.** Fonts are embedded as subsets and text extracts cleanly:

```
/BaseFont /AAAAAB+Times-Bold
/BaseFont /AAAAAC+Times-Roman
/BaseFont /AAAAAD+Times-Italic
/BaseFont /AAAAAE+Courier
```

`PDFPage.string` returns the full prose. Nothing is rasterized. This is the one
unambiguously good result — the output quality is right, only the page model is
wrong.

## 7. Threading friction

Resolved, with one non-obvious consequence.

WebKit is main-actor-bound and async; the export seam is synchronous. Two waits,
picked by caller thread:

- **Off the main thread** (a GUI app): dispatch to the main queue, block the
  caller on a `DispatchSemaphore`. Requires a running main run loop — always
  true in an app.
- **On the main thread** (a CLI): blocking would deadlock. Schedule the work,
  then **spin the main run loop in place** (`RunLoop.current.run(mode:before:)`)
  until the result lands.

The CLI case is the load-bearing one and it is not merely a deadlock dodge:
`mdscribe` has no running main run loop, so **spinning is what gives WebKit a
run loop to make progress on at all**. Moving the work to a background thread
would leave nothing servicing WebKit and hang. `MDScribeCommand.run()` therefore
deliberately stays on the main thread.

Also required: a settle delay (~50ms) after `didFinish` before calling
`createPDF`. Snapshotting immediately on navigation completion can catch layout
before web fonts settle.

## 8. `WKPDFConfiguration.rect` — the lever Phase 1 did not pull

**Added after initial findings, in response to review.** The first pass of this
document under-reported this: Phase 1 constructs a `WKPDFConfiguration()` but
leaves `rect` at its default, so in practice we were emitting CSS and hoping.

The SDK header (`WebKit/WKPDFConfiguration.h`) is the authority, and the class
is tiny — exactly two properties:

```objc
// If the rect is set to the null rect, the bounds of the currently
// displayed web page will be used. The initial value is the null rect.
@property (nonatomic) CGRect rect NS_REFINED_FOR_SWIFT;
@property (nonatomic) BOOL allowTransparentBackground;  // macOS 14+ / iOS 17+
```

There is **no** page-size, pagination, or margin control. `rect` is the only
geometry lever WebKit offers, and the default null rect is precisely what
produced the single 2876pt page in §1.

**Setting it works.** Driving `rect` as a sliding page-height window over the
document produced exact letter pages with sequential content:

```
content height: 2876pt  =>  4 letter pages
slice0.pdf: pages=1  mediaBox=(0,0,612,792)  "Chapter One This is a paragraph…"
slice1.pdf: pages=1  mediaBox=(0,0,612,792)  "Lorem ipsum dolor sit amet…"
slice2.pdf: pages=1  mediaBox=(0,0,612,792)  "labore et dolore magna aliqua…"
```

### …but fixed-interval slicing cuts through glyphs

Tested with numbered single-line paragraphs at a 25pt line height, so that
792pt (31.68 lines) falls **mid-line** rather than on a line boundary:

| | extracted text |
| --- | --- |
| slice 0, tail | `… LINE-030 LINE-031 LINE-032` |
| slice 1, head | `N 03 LINE-033 LINE-034 …` |

`LINE-032` is bisected horizontally: its top half ends page 1, its bottom half
opens page 2 (extracting as the garbage `N 03`). The line is both **cut** and
**duplicated**.

A control run at a 24pt line height — where 792pt is an exact multiple —
sliced perfectly (lines 1–33, then 34–66). That is a rigged case, not a
general result; real prose with mixed heading, body, and list metrics will
straddle boundaries constantly.

**Consequence:** `rect` gives us correct *page geometry* for free, but not
correct *page breaks*. Those have to be chosen so no line box straddles a
boundary.

### Resolved: measured break offsets (implemented)

On review this was pulled into the phase rather than deferred, and it works.
The pipeline is now measure → paginate → slice → assemble:

1. **Measure** (`PDFPaginator.measurementScript`): JavaScript walks the loaded
   document and reports total height plus candidate break offsets. Per-*line*
   resolution is the point — `Range.getClientRects()` over each text node
   returns one rect per rendered line, which is the granularity a break must
   respect; an element bounding box would only tell us where paragraphs end.
   Replaced elements (`img`, `svg`, `canvas`, …) and `tr` / `pre` / `blockquote`
   are measured whole, since only their trailing edge is a legal break.
2. **Paginate** (`PDFPaginator.paginate`): greedily takes the lowest candidate
   that still fits the page's content height. Where no candidate fits — content
   taller than a page, e.g. an oversized image — it cuts at the budget rather
   than looping or dropping content. Capped at 2000 pages, deliberately: a
   runaway paginator is exactly the failure seen from the print path (§9), and
   erroring beats silently writing a multi-gigabyte file.
3. **Slice**: one `createPDF` per page with `rect` set to that window.
4. **Assemble** (`PDFAssembler`, `CGPDFContext` — *not* PDFKit): draws each
   slice onto a full-size page inside the margin box. This is what makes every
   page uniformly `pageSize` even though slices are content-height, and what
   imposes margins, since `@page` cannot.

Two supporting details matter. The web view lays out at **content width**
(page minus horizontal margins), so CSS never needs to know about margins; and
the injected style resets `html, body { margin: 0 }` so the UA's default 8px
body margin doesn't inset the text a second time.

**Verification.** A 159-uniquely-numbered-line document, checked token by token
across the emitted pages:

```
pages: 9, tokens: 159
DUPLICATED across pages: (none)
MISSING entirely: []
garbled (unexpected tokens): []
```

Re-run through a template forcing `font: 16px/25px` — the exact configuration
that bisected `LINE-032` into `N 03` under naive slicing, since 648pt of
content height is 25.92 lines and every boundary lands mid-line:

```
pages: 7, tokens: 159
DUPLICATED across pages: (none)
MISSING entirely: []
garbled (unexpected tokens): []
```

End-to-end, the §1 sample document now renders as 6 US Letter pages with text
bounds beginning at exactly x=72 (the 1in margin) and a correctly short final
page, instead of one 2876pt page.

## 9. Open question: the print path (not resolved)

The obvious Phase 2 candidate is `WKWebView.printOperation(with:)` with an
`NSPrintInfo`, which historically *does* honor CSS paged media. Two bounded
attempts were made and **both ran away**, emitting pages without terminating —
one produced a 2.7 GB file before being killed, another 220 MB in 25 seconds.
Likely causes not yet distinguished: the web view has no host window, the
`jobSavingURL` was rejected (`CFURLGetFSRef was passed a URL which has no
scheme`), or pagination interacting badly with an unparented view's frame.

This was time-boxed and abandoned rather than chased. **It is the first thing
Phase 2 should investigate properly**, because it determines the whole shape of
the feature — see below.

## 10. The CSS-pixel / PDF-point scale (resolved — `pageZoom`)

**Date:** 2026-08-07. Found from a report that a 9pt export "looks nothing like
9pt": it measured **12pt**, and an 11pt default measured **14.67pt**. Exactly
96/72 in every case.

Three facts, each measured against a `WKWebView` with a 468 × 648pt frame:

| | zoom 1.0 | zoom 0.75 |
|---|---|---|
| Layout viewport | 468 × 648 CSS px | **624 × 864 CSS px** |
| 200 × 100 CSS px block → ink | 200 × 100 pt | **150 × 75 pt** |
| `rect` unit | view points | view points |
| Output mediaBox | = `rect` verbatim | = `rect` verbatim |

So the model is: **`WKPDFConfiguration.rect` is in view points, `createPDF`
emits one PDF point per view point, and `pageZoom` is the CSS-px-to-view-point
ratio.** Note `rect` is *not* in CSS pixels — that was the plausible-looking
wrong guess, and it is what the mediaBox column disproves.

At the default zoom of 1, a CSS pixel therefore *is* a PDF point. But CSS
defines `1pt = 96/72 px`, so every CSS `pt` arrived on paper 4/3 too large —
body text, the stylesheet's own `0.5pt` rules, and any `--template` length
alike. Images went the other way in effect: sized at 1px = 1pt, they printed
4/3 larger than the same HTML in a browser. Meanwhile page furniture, drawn
with CoreText straight into the `CGPDFContext`, was always in true points — so
running heads were 4/3 *small* relative to the body they were sized against.

**Fix:** `webView.pageZoom = 72/96`. One CSS point becomes one PDF point, `1px`
becomes the 1/96in CSS says it is, and page geometry is untouched — the frame
is in view points, so a 468pt column is still 6.5in of paper and simply holds
624 CSS px of layout instead of 468.

The one consequence to carry: **the measurement script reports CSS pixels**
while the paginator, the page budget and `rect` are all in view points. The
conversion happens once, where the measurement is ingested
(`paginateAndRender`), so `PDFPaginator` keeps working in points and its
`blankSpaceWeight` calibration stays meaningful.

Guarded by the `PDF physical scale` suite, which measures *ink* rather than
markup — the bug was invisible to every text- and page-count-based test,
because relative sizing stayed self-consistent throughout.

---

## What this means for Phase 2

The spike's working assumption was "WebKit paginates, we add page numbers with
PDFKit." Half of that was wrong: `createPDF` produces one long page, so nothing
paginates for free. But pagination turned out to be reachable without PDFKit,
so the assumption's *conclusion* survives — Phase 2 is still a drawing pass
over real pages.

The route question is **settled**: `WKPDFConfiguration.rect` slicing with
measured break offsets is implemented and verified (§8). The print path (§9)
no longer needs investigating — it was only ever interesting as a way to get
pagination, and we have pagination.

**PDFKit may never be needed at all.** Both jobs it was reserved for turn out
to be CoreGraphics work: the info dictionary is auxiliary info (§4, done), and
page numbers are text drawn into the same context that already composes pages.

What remains for Phase 2 is narrower than expected:

- **Default print typography.** The built-in wrapper ships no CSS, so body text
  renders at the UA default 16px — noticeably large for print, where 10–12pt is
  conventional. *Author-reported, 2026-07-20.* Deliberately deferred: fold it in
  next time the style injection in `WebKitPDFRenderer.injectingIntoHead` or the
  default wrapper is touched, rather than as a one-off.
- **Page numbers / running heads** — now genuinely possible, because real pages
  exist to number. Drawn during assembly, with CoreText.
- **Image resolution** (§5) — inline as `data:` URIs; shared with Preview, so
  likely a common helper.
- **Break quality** — the paginator breaks between lines, but has no
  widow/orphan control, no keep-with-next for headings, and no awareness of
  `break-inside: avoid`. A heading can still land alone at a page bottom. This
  is the main quality gap.
- **Async API** and richer page-setup keys (mirrored margins, numbering
  vocabulary), as originally planned.

Independently of which route wins, one item is already known work:

- **Images must be inlined as `data:` URIs** (§5) — shared with the existing
  Preview pipeline, so this is likely a common helper rather than PDF-specific.

(An earlier draft of this document also listed "document info requires PDFKit".
That was wrong: `CGPDFContext` accepts an auxiliary-info dictionary, so
document info shipped in Phase 1 with no PDFKit. Corrected in §4.)

## What Phase 1 delivers

- **Real multi-page PDF output** at the configured page size and margins, with
  breaks that fall between lines rather than through them (§8).
- `PDFPageSetup` is the single source of truth. `contentWidthPt` /
  `contentHeightPt` drive the layout and the paginator; the derived `@page` CSS
  is still injected last in the head, though WebKit ignores it.
- `.md → .pdf` runs end-to-end through the existing `OutputFormat` seam;
  `--template` works; frontmatter `page-size` / `page-margin` parse leniently
  with warnings, not errors.
- The synchronous-wrapper threading problem is solved and documented (§7).
- No PDFKit anywhere in the product path — assembly is `CGPDFContext`.

- **Document info** is populated (§4), via `CGPDFContext` auxiliary info.

Known gaps carried forward into Phase 2: no images (§5), no page numbers, no
default typography, and no widow/orphan or keep-with-next control.


---

## 11. MathML in the break measurement (measured, resolved)

Added when MathScribe merged in. Three facts, all probed against WebKit by
loading MathML and running the measurement script's own predicates over every
element of a nested fraction.

**`tagName` is not uppercase for foreign elements.** The DOM uppercases
`tagName` only for elements in the HTML namespace. MathML and SVG report their
local name as authored — `math`, `svg` — so a table keyed on `IMG`/`PRE`/`SVG`
can never match either of them. The `SVG: 1` entry in `ATOMIC` had therefore
been dead since it was written. The lookup is now normalized through `tag(el)`.

Its symptom was not what you would guess. An SVG's children are not block
leaves, so no break was offered *through* one either way; what was missing was
the break *after* it. Falling past the atomic branch, an `svg` computes
`display: inline`, fails `isBlock`, and is skipped entirely — a lone
illustration contributed no candidate at all.

**Every MathML token element is a block leaf.** Measured computed styles inside
`<math display="block">`:

| Element | computed `display` | `isBlock` | `isLeafBlock` |
|---|---|---|---|
| `math` | `block` | yes | no |
| `mfrac`, `mrow` | `block` | yes | no |
| `mi`, `mo`, `mn` | `block` | yes | **yes** |

So without a rule, each token element offers a break at its own bottom edge. A
4-deep nested fraction produced **71 candidates strictly inside its own bounding
box** — horizontal cuts through numerators. Whether one was taken depended on
scoring, so the failure was intermittent rather than constant.

**Marking `math` atomic is not sufficient.** The walk is
`document.body.querySelectorAll('*')` — a flat, document-order list — so the
`continue` in the atomic branch skips only that element; its descendants are
still visited on later iterations. Suppressing the subtree needs an explicit
`suppressing` reference, which document order makes safe: a node's descendants
immediately follow it.

That suppression is deliberately narrow (`ATOMIC_SUBTREE = { MATH, SVG }`) and
not applied to every atomic element. A `table` is atomic, but the gaps between
its rows are offered as break points on purpose; only foreign-namespace content,
whose interior elements are layout primitives rather than content blocks, hides
its inside entirely.

**Consequence for tall expressions.** An expression offers no interior break by
design, so one taller than the text block falls to `paginate`'s existing hard-cut
path and is cut at the page budget. This is the same treatment an over-tall image
or table row gets, and the same reasoning: at that page size the content is
genuinely unpaginatable, and a cut loses less than dropping it.

---

## 12. Link annotations (measured, resolved)

Probed on macOS 26.6 by loading a page with a table of contents (`href="#slug"`
links to heading `id`s) and one external link, calling `createPDF` over a
single rect, and reading the result back.

**WebKit does annotate its slices.** Each `createPDF` page carries a `/Annots`
array with one `/Link` per rendered line of every `<a href>`, borderless, rects
in slice coordinates:

- **External links are complete:** `/A << /S /URI /URI (https://…) >>`.
- **Same-document links are broken:** `/Dest n 0 R`, where object `n` is never
  written. This held even with a 1400pt rect containing both the TOC and every
  target heading, so it is not a cross-slice problem — WebKit simply does not
  emit the destinations. No `/Names` or `/Dests` tree is written either.

**None of it reaches the output anyway.** `PDFAssembler` places each slice with
`CGContext.drawPDFPage`, which draws the page's content stream and nothing
else; annotations belong to the page dictionary, not the content. The exported
PDF of the probe document had zero annotations. (A viewer that turns URL-shaped
text into links — Preview does — can make a bare URL look live regardless. That
comes from the viewer and cannot be controlled from the file.)

**Resolution: measure links like breaks, write them with `CGPDFContext`.**
`PDFLinks.measurementScript` runs after pagination and reports each link's line
boxes (`getClientRects()` on the anchor element) and each fragment target's
top-left. `PDFLinks.layout` maps them into the chosen pages' slice coordinates,
and the assembler writes them with `setURL(_:for:)`, `addDestination(_:at:)`
and `setDestination(_:for:)`. Two facts about those calls, probed:

- **A destination may be named before it is added.** A link on page 1 into page
  2 is written before page 2 exists; Quartz resolves names when the document
  closes.
- **Names do not survive as names.** Quartz writes each internal link as an
  explicit `/Dest [page /XYZ left top 0]` and emits no name tree, so a
  `file.pdf#nameddest=slug` URL will not find a heading. Zoom 0 keeps the
  reader's zoom.

Rects and points are read in the page's default user space, so the calls are
made with the graphics state restored rather than inside the slice's translate.

---

**Phase 2 supersedes the gaps above.** See `pdf-engine-notes.md` for what
changed and what is still open.
