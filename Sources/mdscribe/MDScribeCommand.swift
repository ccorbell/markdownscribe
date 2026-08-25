//
//  MDScribeCommand.swift
//  mdscribe
//

import ArgumentParser
import Foundation
import MarkdownScribe

@main
struct MDScribeCommand: ParsableCommand {

    static let configuration = CommandConfiguration(
        commandName: "mdscribe",
        abstract: "Convert a Markdown file to another format using MarkdownScribe.",
        discussion: """
            The output format is inferred from the extension of the -o path. \
            Supported: \(OutputFormat.supportedExtensionList).

            Page setup and styling come from flags and defaults only. A \
            document's front matter carries editorial metadata — title, author, \
            subject, keywords — which reaches the PDF's info dictionary and any \
            {title}/{author} running head, but it never decides how the page \
            looks: the same source has to convert the same way wherever it runs.
            """
    )

    @Argument(help: "Path to the input Markdown file.",
              completion: .file(extensions: ["md", "markdown", "txt", "text"]))
    var input: String

    @Option(name: .shortAndLong,
            help: "Path of the output file; its extension selects the format.",
            completion: .file())
    var output: String

    @Option(help: """
            Path to an HTML template file; the converted output replaces the \
            template's <body></body> content.
            """,
            completion: .file(extensions: ["html", "htm"]))
    var template: String?

    @Option(help: """
            PDF page size: a3, a4, a5, b5, letter, half-letter, legal, tabloid.
            """)
    var pageSize: String?

    @Option(help: "PDF page orientation: portrait or landscape.")
    var orientation: String?

    @Option(help: "PDF page margin, e.g. 1in or 72pt (a bare number is points).")
    var pageMargin: String?

    @Option(help: "PDF body text size, e.g. 11pt or 12 (a bare number is points).")
    var fontSize: String?

    @Flag(inversion: .prefixedNo, help: "Draw page numbers in the PDF.")
    var pageNumbers: Bool?

    // MARK: HTML styling

    @Option(help: """
            HTML only: link this stylesheet instead of generating CSS. \
            The page's appearance becomes entirely yours.
            """)
    var css: String?

    @Flag(name: .customLong("no-default-style"),
          help: "HTML only: omit MarkdownScribe's base stylesheet.")
    var noDefaultStyle = false

    @Option(help: #"HTML only: CSS font-family for body text, e.g. "Georgia, serif"."#)
    var bodyFont: String?

    @Option(help: #"HTML only: CSS font-family for code, e.g. "Courier New", monospace."#)
    var codeFont: String?

    @Option(help: "HTML only: CSS margin for <body>, e.g. 0.5in or '2rem auto'.")
    var bodyMargin: String?

    @Option(help: "HTML only: CSS background color for the page.")
    var background: String?

    @Option(help: "HTML only: CSS text color for the page.")
    var textColor: String?

    @Option(help: "HTML only: path to a CSS file appended after the generated styles.",
            completion: .file(extensions: ["css"]))
    var customCSS: String?

    // MARK: Math

    @Option(help: """
            What the $$ and $ math delimiters contain: auto (a leading < means \
            MathML, otherwise LaTeX — the default), latex, mathml, or \
            passthrough (emit the source unchecked).
            """)
    var mathDialect: ExportOverrides.MathDialectChoice?

    @Flag(help: """
          Also recognize $...$ inline math. Off by default: a lone $ is a \
          currency symbol far more often than a delimiter.
          """)
    var inlineMath = false

    // MARK: Images

    @Option(help: """
            What to do with local images: embed (as data: URIs), preserve \
            (leave the links as written — the default for HTML), or collect \
            (copy into a folder beside the output). PDF always embeds.
            """)
    var images: ExportOverrides.ImageStrategy?

    @Option(help: "Folder name for --images collect. Defaults to 'images'.")
    var imageFolder: String?

    /// Runs on the process's main thread, as ArgumentParser always does.
    ///
    /// That is deliberate for the PDF path: a CLI's main run loop is not
    /// running, so `WebKitPDFRenderer` detects the main thread and spins the
    /// run loop in place rather than blocking on it. Spinning is what gives
    /// WebKit a live run loop here — moving this work to a background thread
    /// would leave nothing servicing WebKit and hang instead.
    func run() throws {
        guard let format = OutputFormat.infer(fromOutputPath: output) else {
            throw ValidationError("""
                Cannot infer an output format from '\(output)'. \
                Supported extensions: \(OutputFormat.supportedExtensionList).
                """)
        }

        var htmlTemplate: HTMLDocument?
        if let templatePath = template {
            guard format.supportsHTMLTemplate else {
                throw ValidationError("--template applies only to HTML-derived output.")
            }
            let templateHTML: String
            do {
                templateHTML = try String(contentsOf: URL(fileURLWithPath: templatePath),
                                          encoding: .utf8)
            } catch {
                throw RuntimeError("Cannot read template '\(templatePath)': \(error.localizedDescription)")
            }
            do {
                htmlTemplate = try HTMLDocument(template: templateHTML)
            } catch {
                throw RuntimeError("Invalid template '\(templatePath)': \(error).")
            }
        }

        let inputURL = URL(fileURLWithPath: input)
        let source: String
        do {
            source = try String(contentsOf: inputURL, encoding: .utf8)
        } catch {
            throw RuntimeError("Cannot read '\(input)': \(error.localizedDescription)")
        }

        let title = inputURL.deletingPathExtension().lastPathComponent
        // The base URL is the input's directory, so relative image references
        // resolve for formats that load the HTML (PDF).
        let baseURL = inputURL.deletingLastPathComponent()
        let outputURL = URL(fileURLWithPath: output)
        let data: Data
        do {
            data = try format.export(markdown: source, title: title,
                                     template: htmlTemplate, baseURL: baseURL,
                                     overrides: try makeOverrides(outputURL: outputURL))
        } catch {
            throw RuntimeError("Cannot convert '\(input)': \(error).")
        }

        do {
            try data.write(to: outputURL, options: .atomic)
        } catch {
            throw RuntimeError("Cannot write '\(output)': \(error.localizedDescription)")
        }
    }

    /// Parses the geometry/typography flags.
    ///
    /// A bad flag is a usage error and fails rather than falling back: the user
    /// is right there and can fix it, and silently ignoring what they
    /// explicitly asked for would be worse than stopping.
    private func makeOverrides(outputURL: URL) throws -> ExportOverrides {
        var overrides = ExportOverrides()

        overrides.htmlStyle = try makeHTMLStyle()
        overrides.mathDialect = mathDialect
        // Only ever set when asked for, so an unflagged run keeps the default.
        overrides.inlineMath = inlineMath ? true : nil
        overrides.images = images
        overrides.imageFolder(named: imageFolder, beside: outputURL)

        if let raw = pageSize {
            guard let value = PDFPageSetup.parsePageSize(raw) else {
                throw ValidationError("""
                    Unrecognized --page-size '\(raw)'. Expected: a3, a4, a5, b5, \
                    letter, half-letter, legal, tabloid.
                    """)
            }
            overrides.pageSize = value
        }
        if let raw = orientation {
            guard let value = PDFPageSetup.parseOrientation(raw) else {
                throw ValidationError(
                    "Unrecognized --orientation '\(raw)'. Expected: portrait or landscape.")
            }
            overrides.orientation = value
        }
        if let raw = pageMargin {
            guard let value = PDFPageSetup.parseLength(raw) else {
                throw ValidationError(
                    "Unrecognized --page-margin '\(raw)'. Expected e.g. 1in, 72pt, or 72.")
            }
            overrides.marginPoints = value
        }
        if let raw = fontSize {
            guard let value = PDFStyle.parseBodySize(raw) else {
                throw ValidationError(
                    "Unrecognized --font-size '\(raw)'. Expected e.g. 11pt or 12 (4–72pt).")
            }
            overrides.bodyPointSize = value
        }
        overrides.pageNumbers = pageNumbers

        return overrides
    }

    /// The HTML appearance flags as a style. `--css` is a complete handover, so
    /// it silences everything else — the same rule the app's export dialog
    /// follows, and for the same reason: half a generated stylesheet fighting
    /// the caller's is the worst of both.
    private func makeHTMLStyle() throws -> HTMLStyle {
        if let css, !css.isEmpty {
            return HTMLStyle(usesDefaultStylesheet: false, externalStylesheet: css)
        }

        var custom: String?
        if let path = customCSS {
            do {
                custom = try String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8)
            } catch {
                throw RuntimeError("Cannot read --custom-css '\(path)': "
                                   + error.localizedDescription)
            }
        }

        return HTMLStyle(
            bodyFont: bodyFont.map { .family($0) } ?? .unset,
            monospaceFont: codeFont.map { .family($0) } ?? .unset,
            bodyMargin: bodyMargin,
            backgroundColor: background,
            textColor: textColor,
            customCSS: custom,
            usesDefaultStylesheet: !noDefaultStyle
        )
    }
}

private extension ExportOverrides {
    /// Points the collected-image folder at a sibling of the output file, which
    /// is the only place a relative `src` in that file could find it.
    mutating func imageFolder(named name: String?, beside output: URL) {
        let folder = (name?.trimmingCharacters(in: .whitespaces)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "images"
        imageFolderName = folder
        imageDestination = output.deletingLastPathComponent()
            .appendingPathComponent(folder, isDirectory: true)
    }
}

/// A non-usage failure (I/O, conversion). Distinct from `ValidationError` so
/// ArgumentParser prints just the message without the usage banner.
struct RuntimeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
