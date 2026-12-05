//
//  HTMLRenderer.swift
//  MarkdownScribe
//

import Foundation
import Markdown

/// Renders Markdown to HTML: a **complete standalone document** by default
/// (`render(markdown:in:)`, wrapped by an `HTMLDocument`), or just the body
/// **fragment** via the `renderFragment` methods for consumers that own their
/// outer wrapper.
///
/// Rendering is value-typed, side-effect-free, and deterministic: the same
/// input and options always produce the same string. Every standard
/// swift-markdown node is covered (nothing silently drops), and any node's
/// rendering can be replaced via `HTMLRenderCustomizing`.
public struct HTMLRenderer {

    public var options: HTMLRenderOptions
    public var customizing: (any HTMLRenderCustomizing)?

    /// `${name}` substitution values for the markdown-source render methods —
    /// replaced in the **source before parsing** (see `VariableSubstitution`),
    /// and also substituted through the `HTMLDocument` wrapper in
    /// `render(markdown:in:)`. Merged with any frontmatter fields when
    /// `options.parsesFrontmatter` is on; on a key collision this dictionary
    /// wins over the document's frontmatter. `renderFragment(_:)` takes an
    /// already-parsed AST, so no substitution (or frontmatter handling)
    /// applies there.
    public var variables: [String: String]

    public init(options: HTMLRenderOptions = .init(),
                customizing: (any HTMLRenderCustomizing)? = nil,
                variables: [String: String] = [:]) {
        self.options = options
        self.customizing = customizing
        self.variables = variables
    }

    /// Parse + render to a complete standalone HTML document — the default
    /// output shape. The body fragment is composed into `document`
    /// (`HTMLDocument()`'s minimal wrapper unless a template is supplied),
    /// with the preprocessed variables (frontmatter fields merged under
    /// `variables`) also substituted through the wrapper. When
    /// `document.title` is nil, a frontmatter `title` field fills an *empty*
    /// `<title>` (see `HTMLDocument.title`). Pass `.parseBlockDirectives`
    /// when the source uses `@directive` blocks.
    public func render(markdown text: String,
                       in document: HTMLDocument = HTMLDocument(),
                       parseOptions: ParseOptions = .init()) -> String {
        let (source, substitutions) = preprocess(text)
        let fragment = renderBody(source, parseOptions: parseOptions)
        return document.compose(body: fragment, variables: substitutions)
    }

    /// AST → HTML **fragment** (body content only), for consumers that own
    /// their outer wrapper. Source preprocessing (frontmatter, `${name}`
    /// substitution) does not apply here — the document is already parsed.
    ///
    /// `options.verseBlocks` has no effect on this method: verse is a
    /// source-level construct, and by the time a `Document` exists the
    /// whitespace it protects has already been collapsed by the parser. Use a
    /// `markdown:`-taking method to render verse.
    public func renderFragment(_ document: Document) -> String {
        let emitter = Emitter(options: options, customizing: customizing)
        return emitter.html(for: document)
    }

    /// Parse + render to an HTML **fragment**, with source preprocessing:
    /// when `options.parsesFrontmatter` is on, a leading `Frontmatter` block
    /// is stripped and its fields join `variables`; then `${name}` references
    /// are substituted (`VariableSubstitution`); then the result is parsed
    /// and rendered. Pass `.parseBlockDirectives` when the source uses
    /// `@directive` blocks.
    public func renderFragment(markdown text: String, parseOptions: ParseOptions = .init()) -> String {
        let (source, _) = preprocess(text)
        return renderBody(source, parseOptions: parseOptions)
    }

    /// Preprocessed source → HTML fragment, running the enabled source
    /// pre-passes and splicing their output back in.
    ///
    /// Both extensions are source-level constructs that the parser cannot
    /// represent, so each is lifted out of the source before parsing and its
    /// rendered HTML substituted back into the fragment afterwards (see
    /// `SourceSentinel` for why it has to work that way).
    ///
    /// **The order is load-bearing.** Display math runs first: a `$$` interior
    /// is opaque source that may contain anything, so extracting it up front is
    /// what stops the two later passes from reading `:` lines or `:::` runs
    /// inside an expression. Verse runs next, taking its content out of the
    /// source entirely, so the definition-list scan never sees it — a `:` line
    /// inside a verse block cannot be read as a definition, and a `:::` fence
    /// cannot be read as a term. No two sentinels can nest either: each pass
    /// leaves blank lines around its sentinel, and a blank line ends the
    /// paragraph a definition list lives in.
    ///
    /// The same `Emitter` renders the document, the verse lines, and the
    /// definition-list content, so customizing hooks — image inlining, the
    /// inline-transform seam — apply inside both exactly as they do outside.
    private func renderBody(_ source: String, parseOptions: ParseOptions) -> String {
        // Forged sentinels are stripped **once**, here, for the whole pipeline.
        // A pre-pass must never sanitize a source an earlier pass has already
        // written sentinels into — it would delete their delimiters and leave
        // the marker text stranded in the output. Gated so a document with no
        // extensions enabled keeps its Private Use Area characters.
        var working = options.mathBlocks || options.inlineMath
            || options.verseBlocks || options.definitionLists
            ? SourceSentinel.sanitized(source)
            : source
        let math = options.mathBlocks ? MathExtractor.extract(working) : nil
        if let math { working = math.source }
        // Inline math runs immediately after the block form: a `$$` fence must never
        // be read as two inline delimiters, and a display block's interior is opaque
        // source that may hold a lone `$`.
        let inlineMath = options.inlineMath ? InlineMathExtractor.extract(working) : nil
        if let inlineMath { working = inlineMath.source }
        let verse = options.verseBlocks ? VerseExtractor.extract(working) : nil
        if let verse { working = verse.source }
        let definitions = options.definitionLists
            ? DefinitionListExtractor.extract(working, parseOptions: parseOptions)
            : nil
        if let definitions { working = definitions.source }

        let emitter = Emitter(options: options, customizing: customizing)
        var fragment = emitter.html(for: emitter.parseProse(working, parseOptions: parseOptions))

        if let definitions, !definitions.isEmpty {
            fragment = DefinitionListHTML.splicing(
                fragment,
                lists: definitions.lists,
                prettyPrint: options.prettyPrint,
                inline: { emitter.inlineHTML(forLine: $0, parseOptions: parseOptions) })
        }

        if let verse, !verse.isEmpty {
            // A directive line inside verse needs directive parsing on
            // even if the caller didn't ask for it document-wide — otherwise
            // the line would silently render as literal text.
            let directiveOptions = parseOptions.union(.parseBlockDirectives)
            let renderers = VerseHTML.Renderers(
                inline: { emitter.inlineHTML(forLine: $0, parseOptions: parseOptions) },
                directive: {
                    emitter.html(for: emitter.parseProse($0, parseOptions: directiveOptions))
                },
                quoteScope: { emitter.sharingQuoteScope($0) }
            )
            fragment = VerseHTML.splicing(fragment, blocks: verse.blocks, renderers: renderers)
        }

        // Math splices **last**, though it extracted first. Extraction order
        // decides what each pass is allowed to see; splice order decides where
        // a sentinel can still be found. A `$$` block written inside a verse
        // block or a definition leaves its sentinel in that construct's
        // content, which only exists in the fragment once that construct has
        // been spliced in — so math has to go after both, or the expression
        // would be dropped.
        if let math, !math.isEmpty {
            // Collected but not yet surfaced, exactly as verse's are: there is
            // no diagnostics channel out of a render, and inventing one is a
            // larger change than this. A malformed expression is still visible
            // in the output, carrying `MathHTML.errorClass`.
            var diagnostics: [String] = []
            fragment = MathHTML.splicing(fragment,
                                         blocks: math.blocks,
                                         dialect: options.mathDialect,
                                         diagnostics: &diagnostics)
        }

        // Inline math splices last, and after verse and definition lists for the same
        // reason display math does: a span written inside either construct leaves its
        // sentinel in that construct's content, which only exists in the fragment once
        // that construct has been spliced in.
        if let inlineMath, !inlineMath.isEmpty {
            var diagnostics: [String] = []
            fragment = MathHTML.splicingInline(fragment,
                                               spans: inlineMath.spans,
                                               dialect: options.mathDialect,
                                               diagnostics: &diagnostics)
        }

        return fragment
    }

    /// Shared source preprocessing: frontmatter split (per options) and
    /// `${name}` substitution. Returns the substituted source and the merged
    /// variable dictionary (frontmatter fields, overridden by caller-set
    /// `variables` on collision) for wrapper-level reuse.
    private func preprocess(_ text: String) -> (source: String, variables: [String: String]) {
        var source = text
        var substitutions = variables
        if options.parsesFrontmatter, let (frontmatter, body) = Frontmatter.split(source) {
            source = body
            substitutions = frontmatter.fields.merging(variables) { _, explicit in explicit }
        }
        return (VariableSubstitution.apply(substitutions, to: source), substitutions)
    }
}

/// The `MarkupVisitor` behind `HTMLRenderer`. A class so the customizing
/// dispatch can hand out a `defaultHTML` closure without mutating-capture
/// contortions; one fresh instance per `render` call keeps the per-pass state
/// (slug deduplication, table context) from leaking between renders.
private final class Emitter: MarkupVisitor {
    typealias Result = String

    private let options: HTMLRenderOptions
    private let customizing: (any HTMLRenderCustomizing)?
    private var slugs: SlugGenerator

    // Set by visitTable so cells know their column alignment and tag; tables
    // don't nest in Markdown, so plain properties suffice.
    private var tableAlignments: [Table.ColumnAlignment?] = []
    private var tableCellTag = "td"

    /// Quote-pairing state shared across separate parses — the lines of one
    /// verse block, which are parsed one at a time but read as one passage.
    /// `nil` outside such a scope, where every block pairs on its own.
    private var sharedQuotes: TypographicPunctuation.PairingState?

    init(options: HTMLRenderOptions, customizing: (any HTMLRenderCustomizing)?) {
        self.options = options
        self.customizing = customizing
        self.slugs = SlugGenerator(strategy: options.slugStrategy)
    }

    // MARK: - Parsing

    /// Parses prose for rendering, with `options.punctuation` applied. Every
    /// parse whose output this emitter renders goes through here, so the
    /// document, verse lines and definition-list content are set alike.
    func parseProse(_ source: String, parseOptions: ParseOptions) -> Document {
        var state = sharedQuotes ?? .init()
        let document = TypographicPunctuation.parse(source, options: parseOptions,
                                                    punctuation: options.punctuation,
                                                    state: &state,
                                                    carriesAcrossBlocks: sharedQuotes != nil)
        if sharedQuotes != nil { sharedQuotes = state }
        return document
    }

    /// Runs `body` with one quote-pairing scope spanning every parse inside it,
    /// so a quotation opened on one verse line can close on another. Nests: an
    /// inner scope leaves the outer one's state as it found it.
    func sharingQuoteScope(_ body: () -> String) -> String {
        let outer = sharedQuotes
        sharedQuotes = .init()
        defer { sharedQuotes = outer }
        return body()
    }

    // MARK: - Dispatch

    /// Renders any node, giving the customizer first refusal. All recursion
    /// funnels through here so overrides apply at every depth.
    func html(for markup: Markup) -> String {
        if let customizing {
            if let directive = markup as? BlockDirective,
               let overridden = customizing.html(for: directive) {
                return overridden
            }
            if let overridden = customizing.html(for: markup, default: { self.defaultHTML(for: markup) }) {
                return overridden
            }
        }
        return defaultHTML(for: markup)
    }

    private func defaultHTML(for markup: Markup) -> String {
        var visitor = self
        return markup.accept(&visitor)
    }

    /// Concatenated rendering of a node's children.
    private func content(of markup: Markup) -> String {
        markup.children.map { html(for: $0) }.joined()
    }

    /// One source line's content → inline HTML. Shared by verse lines and by
    /// definition-list terms and definitions.
    ///
    /// swift-markdown exposes no inline-only parser, so the line is parsed as a
    /// whole document and its single paragraph's *children* are emitted —
    /// dropping the `<p>` wrapper while keeping every customizing hook. Block
    /// syntax is neutralized first (it is inactive inside verse, and a
    /// definition's content needs the same treatment, since `:   - not a list`
    /// strips to a line that would otherwise parse as one), and
    /// leading/trailing whitespace was
    /// already split off by the extractor, so a paragraph is what we get for
    /// any ordinary line.
    ///
    /// The fallback covers the line that still isn't a paragraph — a raw HTML
    /// block such as a bare `<div>` — by emitting the line as escaped text.
    /// Predictable beats clever here: the alternative is lifted content
    /// silently restructuring the surrounding document.
    func inlineHTML(forLine core: String, parseOptions: ParseOptions) -> String {
        guard !core.isEmpty else { return "" }
        let line = VerseHTML.neutralizingBlockStart(core)
        let document = parseProse(line, parseOptions: parseOptions)
        guard document.childCount == 1,
              let paragraph = document.child(at: 0) as? Paragraph else {
            return HTMLEscaping.text(core)
        }
        return content(of: paragraph)
    }

    /// Pretty-print helper: indents each non-empty line of nested block
    /// content by two spaces. A no-op in compact mode.
    private func indented(_ html: String) -> String {
        guard options.prettyPrint else { return html }
        return html
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : "  \($0)" }
            .joined(separator: "\n")
    }

    // MARK: - Fallback

    /// Unhandled nodes (`CustomBlock`, `CustomInline`, Doxygen constructs, …)
    /// render their children so content never silently drops.
    func defaultVisit(_ markup: Markup) -> String {
        content(of: markup)
    }

    // MARK: - Blocks

    func visitDocument(_ document: Document) -> String {
        content(of: document)
    }

    func visitParagraph(_ paragraph: Paragraph) -> String {
        "<p>\(content(of: paragraph))</p>\n"
    }

    func visitHeading(_ heading: Heading) -> String {
        var attributes = ""
        if options.headingAnchors {
            let slug = slugs.slug(for: PlainText.extract(from: heading))
            attributes = " id=\"\(HTMLEscaping.attribute(slug))\""
        }
        return "<h\(heading.level)\(attributes)>\(content(of: heading))</h\(heading.level)>\n"
    }

    func visitBlockQuote(_ blockQuote: BlockQuote) -> String {
        "<blockquote>\n\(indented(content(of: blockQuote)))</blockquote>\n"
    }

    func visitCodeBlock(_ codeBlock: CodeBlock) -> String {
        var classAttribute = ""
        if let prefix = options.codeLanguageClassPrefix,
           let language = codeBlock.language?.trimmingCharacters(in: .whitespaces),
           !language.isEmpty {
            classAttribute = " class=\"\(HTMLEscaping.attribute(prefix + language))\""
        }
        var code = codeBlock.code
        if !code.hasSuffix("\n") {
            code += "\n"
        }
        return "<pre><code\(classAttribute)>\(HTMLEscaping.text(code))</code></pre>\n"
    }

    func visitThematicBreak(_ thematicBreak: ThematicBreak) -> String {
        "<hr>\n"
    }

    func visitUnorderedList(_ unorderedList: UnorderedList) -> String {
        "<ul>\n\(indented(content(of: unorderedList)))</ul>\n"
    }

    func visitOrderedList(_ orderedList: OrderedList) -> String {
        let start = orderedList.startIndex == 1 ? "" : " start=\"\(orderedList.startIndex)\""
        return "<ol\(start)>\n\(indented(content(of: orderedList)))</ol>\n"
    }

    func visitListItem(_ listItem: ListItem) -> String {
        var marker = ""
        if let checkbox = listItem.checkbox {
            if options.taskListCheckboxes {
                let checked = checkbox == .checked ? " checked" : ""
                marker = "<input type=\"checkbox\" disabled\(checked)> "
            } else {
                marker = checkbox == .checked ? "[x] " : "[ ] "
            }
        }
        return "<li>\(marker)\(itemContent(of: listItem))</li>\n"
    }

    /// List-item content with tight-list unwrapping. swift-markdown doesn't
    /// surface cmark's loose/tight flag, so: a lone paragraph — optionally
    /// followed only by nested lists — renders inline (tight); anything else
    /// renders as block content (loose).
    private func itemContent(of listItem: ListItem) -> String {
        let children = Array(listItem.children)
        if children.count == 1, let paragraph = children.first as? Paragraph {
            return content(of: paragraph)
        }
        if let paragraph = children.first as? Paragraph,
           !children.dropFirst().isEmpty,
           children.dropFirst().allSatisfy({ $0 is UnorderedList || $0 is OrderedList }) {
            let nestedLists = children.dropFirst().map { html(for: $0) }.joined()
            return "\(content(of: paragraph))\n\(indented(nestedLists))"
        }
        let blocks = children.map { html(for: $0) }.joined()
        return "\n\(indented(blocks))"
    }

    func visitHTMLBlock(_ html: HTMLBlock) -> String {
        var raw = html.rawHTML
        if !raw.hasSuffix("\n") {
            raw += "\n"
        }
        switch options.rawHTMLPolicy {
        case .pass: return raw
        case .escape: return HTMLEscaping.text(raw)
        case .strip: return ""
        }
    }

    func visitBlockDirective(_ blockDirective: BlockDirective) -> String {
        // The customizer had first refusal in `html(for:)`; the default is an
        // invisible comment. `--` is stripped so a hostile name can't break
        // out of the comment.
        let name = blockDirective.name.replacingOccurrences(of: "--", with: "")
        return "<!-- directive: \(name) -->\n"
    }

    // MARK: - Tables

    func visitTable(_ table: Table) -> String {
        tableAlignments = table.columnAlignments
        tableCellTag = "th"
        var inner = html(for: table.head)
        if table.body.childCount > 0 {
            tableCellTag = "td"
            inner += html(for: table.body)
        }
        return "<table>\n\(indented(inner))</table>\n"
    }

    func visitTableHead(_ tableHead: Table.Head) -> String {
        let cells = indented(content(of: tableHead))
        return "<thead>\n\(indented("<tr>\n\(cells)</tr>\n"))</thead>\n"
    }

    func visitTableBody(_ tableBody: Table.Body) -> String {
        "<tbody>\n\(indented(content(of: tableBody)))</tbody>\n"
    }

    func visitTableRow(_ tableRow: Table.Row) -> String {
        "<tr>\n\(indented(content(of: tableRow)))</tr>\n"
    }

    func visitTableCell(_ tableCell: Table.Cell) -> String {
        // Cells covered by another cell's span render nothing.
        guard tableCell.colspan > 0, tableCell.rowspan > 0 else { return "" }
        var attributes = ""
        let column = tableCell.indexInParent
        if column < tableAlignments.count, let alignment = tableAlignments[column] {
            let value: String
            switch alignment {
            case .left: value = "left"
            case .center: value = "center"
            case .right: value = "right"
            }
            attributes += " align=\"\(value)\""
        }
        if tableCell.colspan > 1 {
            attributes += " colspan=\"\(tableCell.colspan)\""
        }
        if tableCell.rowspan > 1 {
            attributes += " rowspan=\"\(tableCell.rowspan)\""
        }
        return "<\(tableCellTag)\(attributes)>\(content(of: tableCell))</\(tableCellTag)>\n"
    }

    // MARK: - Inlines

    func visitText(_ text: Text) -> String {
        if let customizing, let transformed = customizing.transformInline(text.string) {
            return transformed
        }
        // Inline math is *not* handled here. It used to be, on the same shape as
        // `==marks==`, and it could only ever see spans the parser happened to leave
        // in one `Text` run — which excluded every span holding markup. It is a
        // source pre-pass now (`InlineMathExtractor`), so by this point a span is
        // already a sentinel and this run is ordinary prose around it.
        return plainTextHTML(for: text.string)
    }

    /// A text run with no math in it: `==marks==` if enabled, escaped otherwise.
    private func plainTextHTML(for string: String) -> String {
        if options.highlightMarks, string.contains("==") {
            return Self.highlightedHTML(for: string)
        }
        return HTMLEscaping.text(string)
    }

    /// `==content==` → `<mark>content</mark>` within one text run. A span is
    /// valid when its content is non-empty and starts and ends with
    /// non-whitespace; an opener that never validly closes stays literal.
    /// Text nodes never carry code-span or code-block content, so code is
    /// naturally exempt.
    static func highlightedHTML(for string: String) -> String {
        var output = ""
        var index = string.startIndex
        while let open = string.range(of: "==", range: index..<string.endIndex) {
            guard let close = string.range(of: "==", range: open.upperBound..<string.endIndex) else {
                break
            }
            let content = string[open.upperBound..<close.lowerBound]
            if let first = content.first, let last = content.last,
               !first.isWhitespace, !last.isWhitespace {
                output += HTMLEscaping.text(String(string[index..<open.lowerBound]))
                output += "<mark>\(HTMLEscaping.text(String(content)))</mark>"
                index = close.upperBound
            } else {
                // Invalid span: the opener is literal; keep scanning after it
                // (the close just found may itself open a later valid span).
                output += HTMLEscaping.text(String(string[index..<open.upperBound]))
                index = open.upperBound
            }
        }
        output += HTMLEscaping.text(String(string[index...]))
        return output
    }

    func visitEmphasis(_ emphasis: Emphasis) -> String {
        "<em>\(content(of: emphasis))</em>"
    }

    func visitStrong(_ strong: Strong) -> String {
        "<strong>\(content(of: strong))</strong>"
    }

    func visitStrikethrough(_ strikethrough: Strikethrough) -> String {
        "<del>\(content(of: strikethrough))</del>"
    }

    func visitInlineCode(_ inlineCode: InlineCode) -> String {
        "<code>\(HTMLEscaping.text(inlineCode.code))</code>"
    }

    func visitLink(_ link: Link) -> String {
        var attributes = ""
        if let destination = link.destination {
            attributes += " href=\"\(HTMLEscaping.attribute(destination))\""
        }
        if let title = link.title, !title.isEmpty {
            attributes += " title=\"\(HTMLEscaping.attribute(title))\""
        }
        return "<a\(attributes)>\(content(of: link))</a>"
    }

    func visitImage(_ image: Image) -> String {
        var attributes = ""
        if let source = image.source {
            attributes += " src=\"\(HTMLEscaping.attribute(source))\""
        }
        attributes += " alt=\"\(HTMLEscaping.attribute(PlainText.extract(from: image)))\""
        if let title = image.title, !title.isEmpty {
            attributes += " title=\"\(HTMLEscaping.attribute(title))\""
        }
        return "<img\(attributes)>"
    }

    func visitSoftBreak(_ softBreak: SoftBreak) -> String {
        switch options.softBreak {
        case .space: return " "
        case .newline: return "\n"
        case .lineBreak: return "<br>\n"
        }
    }

    func visitLineBreak(_ lineBreak: LineBreak) -> String {
        "<br>\n"
    }

    func visitInlineHTML(_ inlineHTML: InlineHTML) -> String {
        switch options.rawHTMLPolicy {
        case .pass: return inlineHTML.rawHTML
        case .escape: return HTMLEscaping.text(inlineHTML.rawHTML)
        case .strip: return ""
        }
    }

    func visitInlineAttributes(_ attributes: InlineAttributes) -> String {
        // Attribute semantics belong to the consumer (via customizing);
        // default renders the wrapped content unadorned.
        content(of: attributes)
    }

    func visitSymbolLink(_ symbolLink: SymbolLink) -> String {
        "<code>\(HTMLEscaping.text(symbolLink.destination ?? ""))</code>"
    }
}
