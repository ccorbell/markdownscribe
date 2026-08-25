//
//  OutputFormat.swift
//  mdscribe
//

import ArgumentParser
import Foundation
import MarkdownScribe

/// Export formats mdscribe can produce. The format is never stated on the
/// command line — it is inferred from the `-o` path's extension. New formats
/// (PDF next) add a case, their extensions, and an `export` implementation.
enum OutputFormat: CaseIterable {
    case html
    case pdf

    /// Lowercase file extensions that select this format.
    var fileExtensions: [String] {
        switch self {
        case .html: ["html", "htm"]
        case .pdf: ["pdf"]
        }
    }

    /// Infers the format from an output path's extension (case-insensitive),
    /// or nil if the extension is missing or unsupported.
    static func infer(fromOutputPath path: String) -> OutputFormat? {
        let ext = (path as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        return allCases.first { $0.fileExtensions.contains(ext) }
    }

    /// Every supported extension, dot-prefixed, for error/help text.
    static var supportedExtensionList: String {
        allCases.flatMap(\.fileExtensions).map { ".\($0)" }.joined(separator: ", ")
    }

    /// Whether this format can consume an HTML `--template`.
    ///
    /// PDF says yes: the template is simply the HTML shell WebKit paginates.
    var supportsHTMLTemplate: Bool {
        switch self {
        case .html, .pdf: true
        }
    }

    /// Converts Markdown source to this format's file contents.
    ///
    /// Returns `Data` (not `String`) so binary formats like PDF fit the same
    /// seam. `title` feeds document metadata (the HTML `<title>`, and through
    /// it the PDF document info); callers derive it from the input filename.
    /// It applies only to the built-in minimal wrapper, and frontmatter's
    /// `title` field beats it there — a custom `template` keeps its own
    /// `<title>` (which may itself use `${title}`).
    ///
    /// The seam is uniform and synchronous for every format. PDF's underlying
    /// WebKit work is async; `WebKitPDFRenderer` hides that behind a blocking
    /// wrapper for Phase 1, and a future async seam may replace both.
    ///
    /// - Parameter baseURL: the input file's directory, so relative image
    ///   references in the document resolve (PDF only — see below).
    /// - Parameter overrides: command-line values. Page and style setup comes
    ///   from flags and defaults only — **never** from the document. A
    ///   manuscript's front matter carries editorial metadata (`title`,
    ///   `author`), not page geometry: the same source has to produce the same
    ///   document wherever it is converted from.
    /// - Parameter onWarning: receives non-fatal complaints — currently images
    ///   that could not be embedded.
    /// Shared across output formats so HTML and PDF can never disagree about
    /// what the source means. `verseBlocks`, `definitionLists` and `mathBlocks`
    /// are on: this CLI exists to develop MarkdownScribe's formats against real
    /// documents, and Bel Writer — the reference implementation — authors all
    /// three. The package itself defaults them off because they are
    /// non-CommonMark extensions.
    ///
    /// `inlineMath` stays **off unless asked for**, and now for one reason only:
    /// a lone `$` is a currency symbol far more often than a delimiter, and a
    /// manuscript full of prices should not have to be escaped to convert. It
    /// used not to work at all here — recognized on a text run, it could never
    /// see a span holding markup — but that is fixed, so `--inline-math` now
    /// buys something real.
    ///
    /// The dialect is `AutoMathDialect` unless `--math-dialect` says otherwise,
    /// matching the package default: LaTeX inside `$$` and `$…$`, MathML when
    /// the expression opens with `<`.
    static func renderOptions(_ overrides: ExportOverrides = ExportOverrides()) -> HTMLRenderOptions {
        HTMLRenderOptions(verseBlocks: true,
                          definitionLists: true,
                          mathBlocks: true,
                          inlineMath: overrides.inlineMath ?? false,
                          mathDialect: (overrides.mathDialect ?? .auto).dialect)
    }

    func export(markdown source: String,
                title: String,
                template: HTMLDocument? = nil,
                baseURL: URL? = nil,
                overrides: ExportOverrides = ExportOverrides(),
                onWarning: (String) -> Void = Self.warnToStandardError) throws -> Data {
        let fields = Frontmatter.split(source)?.frontmatter.fields ?? [:]
        var document = template ?? HTMLDocument()
        if template == nil, fields["title"] == nil {
            document.title = title
        }

        switch self {
        case .html:
            // A template brings its own appearance; generating over the top of
            // one would put us in a fight the caller didn't ask for.
            if template == nil {
                document = document.applying(overrides.htmlStyle)
            }

            // Default: relative references work as written, because HTML output
            // sits next to its images on disk. `--images` says otherwise.
            let inliner: InlineImageCustomizer?
            let collector: ImageCollector?
            switch overrides.images ?? .preserve {
            case .preserve:
                inliner = nil
                collector = nil
            case .embed:
                inliner = InlineImageCustomizer(baseURL: baseURL)
                collector = nil
            case .collect:
                inliner = nil
                collector = ImageCollector(baseURL: baseURL,
                                           folderName: overrides.imageFolderName ?? "images")
            }
            let customizing: (any HTMLRenderCustomizing)? = inliner
                ?? collector.map { CollectingImageCustomizer(collector: $0) }

            let html = HTMLRenderer(options: Self.renderOptions(overrides), customizing: customizing)
                .render(markdown: source, in: document)
            inliner?.warnings.forEach(onWarning)

            if let collector {
                collector.warnings.forEach(onWarning)
                // The copy is the CLI's own job — the package plans, the caller
                // writes — and there is no sandbox here to complicate it.
                if let destination = overrides.imageDestination {
                    try copy(collector.collection, into: destination, onWarning: onWarning)
                }
            }
            return Data(html.utf8)

        case .pdf:
            // Flags over defaults, and nothing else in the chain: page setup is
            // a property of this conversion, not of the manuscript.
            var pageSetup = PDFPageSetup()
            var style = PDFStyle()
            var furniture = PDFPageFurniture.standard
            if let pageSize = overrides.pageSize { pageSetup.pageSize = pageSize }
            if let orientation = overrides.orientation { pageSetup.orientation = orientation }
            if let margin = overrides.marginPoints { pageSetup.margins = .uniform(pt: margin) }
            if let bodySize = overrides.bodyPointSize { style.bodyPointSize = bodySize }
            if let wantsNumbers = overrides.pageNumbers {
                furniture.slots = wantsNumbers ? PDFPageFurniture.standard.slots : [:]
            }

            // Images must be embedded *before* WebKit sees the HTML: content
            // loaded from a string gets no file access, so a `file://` image
            // reference simply never loads (pdf-webkit-findings.md §5).
            let images = InlineImageCustomizer(baseURL: baseURL)
            let html = HTMLRenderer(options: Self.renderOptions(overrides), customizing: images)
                .render(markdown: source, in: document)
            images.warnings.forEach(onWarning)

            var documentInfo = PDFDocumentInfo(frontmatterFields: fields)
            // Same precedence as the HTML <title>: frontmatter wins, filename
            // stem is the fallback.
            documentInfo.title = documentInfo.title ?? title
            return try WebKitPDFRenderer().renderPDF(
                html: html,
                pageSetup: pageSetup,
                documentInfo: documentInfo,
                style: style,
                furniture: furniture,
                baseURL: baseURL)
        }
    }

    /// Default warning sink: one line per warning on stderr.
    static func warnToStandardError(_ message: String) {
        FileHandle.standardError.write(Data("mdscribe: warning: \(message)\n".utf8))
    }

    /// Copies a collected-image plan into the folder beside the output.
    ///
    /// A file that won't copy is reported rather than fatal: one unreadable
    /// figure should not cost the whole conversion, and the warning names it.
    private func copy(_ collection: ImageCollection, into folder: URL,
                      onWarning: (String) -> Void) throws {
        guard !collection.isEmpty else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for item in collection.items {
            let target = folder.appendingPathComponent(item.fileName)
            do {
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.copyItem(at: item.source, to: target)
            } catch {
                onWarning("Could not copy \(item.source.lastPathComponent): "
                          + error.localizedDescription)
            }
        }
    }
}

/// Command-line values that override the defaults.
///
/// Precedence is **flags > defaults**. `nil` means "not specified on the
/// command line" — kept as optionals rather than pre-filled values so that
/// growing the set never changes what an unflagged run produces.
struct ExportOverrides {

    /// What to do with images the document references from disk. Mirrors the
    /// app's three strategies.
    enum ImageStrategy: String, CaseIterable, ExpressibleByArgument {
        case embed
        case preserve
        case collect
    }

    // PDF
    var pageSize: PDFPageSetup.PageSize?
    var orientation: PDFPageSetup.Orientation?
    var marginPoints: Double?
    var bodyPointSize: Double?
    var pageNumbers: Bool?

    /// Which notation the `$$` and `$…$` delimiters hold.
    ///
    /// A flag rather than an inference from the document, on the same principle
    /// as page setup: the same source has to convert the same way everywhere.
    /// `auto` — the default — is itself an inference, but a narrow and
    /// documented one, and it is what lets a document hold both notations.
    enum MathDialectChoice: String, CaseIterable, ExpressibleByArgument {
        /// A leading `<` selects MathML; anything else is LaTeX.
        case auto
        case latex
        case mathml
        /// Emit the source unchanged, checking nothing. The escape hatch for
        /// MathML that `MathScribe`'s object model does not carry.
        case passthrough

        var dialect: any MathDialect {
            switch self {
            case .auto: AutoMathDialect()
            case .latex: LaTeXMathDialect()
            case .mathml: MathMLDialect()
            case .passthrough: PassthroughMathDialect()
            }
        }
    }

    // Math
    var mathDialect: MathDialectChoice?
    var inlineMath: Bool?

    // HTML
    var htmlStyle = HTMLStyle()
    var images: ImageStrategy?
    var imageFolderName: String?
    /// Where a collected-image folder is written — derived from the output path,
    /// not a flag, since it has to sit beside the page it serves.
    var imageDestination: URL?
}
