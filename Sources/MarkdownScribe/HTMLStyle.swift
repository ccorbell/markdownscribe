//
//  HTMLStyle.swift
//  MarkdownScribe
//

import Foundation

/// The appearance half of HTML output — the partner to `HTMLRenderer`, which
/// produces the body, and the web-page counterpart of `PDFStyle`.
///
/// Its job is to turn a handful of user-facing choices (a typeface, a margin,
/// two colours, some CSS of their own) into the `<style>` blocks and `<link>`
/// elements an `HTMLDocument` carries in its head. It generates text and
/// nothing else: no files are read, no network is touched, no fonts are
/// resolved. A host that wants to embed a font hands the bytes in already
/// encoded (`FontSource.embedded`).
///
/// ## Cascade
///
/// `styleBlocks()` returns, in order:
///
/// 1. `HTMLDefaultStyle.css`, wrapped in `@layer markdownscribe.base`. Layered
///    rules lose to unlayered ones **regardless of source order**, so this is
///    a floor a caller can override without knowing it exists.
/// 2. The generated block — the choices below, unlayered.
/// 3. `customCSS` verbatim, unlayered and last, so the writer always wins.
///
/// Known limitation, shared with `PDFStyle`: a template declaring its *own*
/// `@layer` before ours would order itself below `markdownscribe.base` and lose.
public struct HTMLStyle: Sendable, Equatable {

    /// The cascade layer the default stylesheet is injected into. The same
    /// name `PDFStyle` uses — one document is never both, and sharing the name
    /// means a caller's override CSS reads the same for either output.
    public static let layerName = PDFStyle.layerName

    /// Where a typeface comes from, which decides what has to go in the head.
    ///
    /// `unset` is not "the default font" — it is *say nothing*, leaving the
    /// stylesheet's own stack (or the UA's) in place. That distinction matters
    /// because the two halves are independent: a writer can choose a body face
    /// and leave code alone.
    public enum FontSource: Sendable, Equatable {

        /// Nothing is emitted for this role.
        case unset

        /// A complete CSS `font-family` value, written through verbatim —
        /// `Georgia, serif`, `"Courier New", monospace`. This is both the
        /// web-safe path (the host picks the stack) and the bring-your-own path
        /// (the writer types it).
        case family(String)

        /// A hosted web font: a stylesheet URL to `<link>`, plus the family
        /// name to actually use. Loading is the browser's problem, and a
        /// failure degrades to the fallback stack rather than to nothing.
        case link(url: String, family: String)

        /// Faces the caller has already read and base64-encoded, emitted as
        /// `@font-face` blocks so the document carries its own typeface.
        ///
        /// The only self-contained option, and the only one that works where
        /// the renderer has no file or network access — which is every
        /// `loadHTMLString` web view (see `ImageInliner`).
        case embedded(family: String, faces: [EmbeddedFace])

        /// The CSS `font-family` value this source contributes, or `nil` when
        /// it contributes none.
        public var cssFamily: String? {
            switch self {
            case .unset: nil
            case .family(let value): value
            case .link(_, let family): Self.quoting(family)
            case .embedded(let family, _): Self.quoting(family)
            }
        }

        /// Wraps a bare family name in quotes so a multi-word name survives.
        /// A value that already looks like a list or a quoted name is left
        /// alone — `.family` is verbatim by contract and these two build on it.
        private static func quoting(_ family: String) -> String {
            let trimmed = family.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return trimmed }
            if trimmed.contains(",") || trimmed.hasPrefix("\"") || trimmed.hasPrefix("'") {
                return trimmed
            }
            return "\"\(trimmed)\""
        }
    }

    /// One face of an embedded family, already encoded as a `data:` URI.
    public struct EmbeddedFace: Sendable, Equatable {
        /// CSS `font-weight` (400 regular, 700 bold, …).
        public var weight: Int
        public var isItalic: Bool
        /// A complete `data:` URI, e.g. `data:font/ttf;base64,…`.
        public var dataURI: String
        /// The `format()` hint, matching the bytes in `dataURI`.
        public var format: String

        public init(weight: Int = 400, isItalic: Bool = false,
                    dataURI: String, format: String = "truetype") {
            self.weight = weight
            self.isItalic = isItalic
            self.dataURI = dataURI
            self.format = format
        }
    }

    /// The elements the monospace choice governs. `code`/`pre` are what
    /// Markdown itself produces; `kbd`/`samp`/`tt` arrive through raw HTML and
    /// are plain-text by definition, so they follow the same choice.
    public static let monospaceSelector = "code, pre, kbd, samp, tt"

    /// The element the math choice governs. Just `math`: MathML's own token
    /// elements inherit from it, and naming them individually would fight the
    /// engine's per-element defaults rather than set a face.
    public static let mathSelector = "math"

    public var bodyFont: FontSource
    /// Body size in CSS pixels. `nil` leaves the stylesheet's own size.
    public var bodyPixelSize: Double?

    public var monospaceFont: FontSource
    /// Code size in CSS pixels. `nil` leaves the stylesheet's own relative size,
    /// which is the better default — `0.88em` tracks whatever the body does.
    public var monospacePixelSize: Double?

    /// The face for rendered mathematics.
    ///
    /// `unset` — the default — leaves WebKit's own MathML font fallback in
    /// place, which is correct on every platform this package supports and is
    /// why no font ships here. Set it when the system fallback is not enough:
    /// an OpenType MATH face such as STIX Two Math, supplied as
    /// `.embedded(family:faces:)`, is the only form that survives a
    /// `loadHTMLString` web view — which is every PDF export — because such a
    /// view is granted no file or network access.
    public var mathFont: FontSource

    /// A CSS `margin` shorthand for `body` — one to four values (`0.5in`,
    /// `0.5in auto`, `25px 50px 75px 100px`). Written through verbatim.
    public var bodyMargin: String?

    /// Any legal CSS colour, or `nil` to leave the UA's.
    public var backgroundColor: String?
    public var textColor: String?

    /// The writer's own CSS, emitted last so it beats everything above.
    public var customCSS: String?

    /// Whether to emit the layered default stylesheet at all. `false` starts
    /// the page from bare UA defaults.
    public var usesDefaultStylesheet: Bool

    /// A stylesheet URL or relative path to `<link>` instead of generating CSS.
    ///
    /// When set, **nothing else here is emitted** — not the default sheet, not
    /// the font or colour choices, not `customCSS`. "Use an external
    /// stylesheet" means the writer owns the appearance completely, and half a
    /// generated stylesheet fighting theirs would be the worst of both.
    public var externalStylesheet: String?

    public init(bodyFont: FontSource = .unset,
                bodyPixelSize: Double? = nil,
                monospaceFont: FontSource = .unset,
                monospacePixelSize: Double? = nil,
                mathFont: FontSource = .unset,
                bodyMargin: String? = nil,
                backgroundColor: String? = nil,
                textColor: String? = nil,
                customCSS: String? = nil,
                usesDefaultStylesheet: Bool = true,
                externalStylesheet: String? = nil) {
        self.bodyFont = bodyFont
        self.bodyPixelSize = bodyPixelSize
        self.monospaceFont = monospaceFont
        self.monospacePixelSize = monospacePixelSize
        self.mathFont = mathFont
        self.bodyMargin = bodyMargin
        self.backgroundColor = backgroundColor
        self.textColor = textColor
        self.customCSS = customCSS
        self.usesDefaultStylesheet = usesDefaultStylesheet
        self.externalStylesheet = externalStylesheet
    }

    // MARK: - The default stylesheet

    /// The default stylesheet's text, loaded from the package resource.
    ///
    /// Empty means the resource bundle did not make it into the build;
    /// `defaultStylesheetIsAvailable` exists so a test catches that as a
    /// packaging regression rather than a mysteriously ugly page.
    static let defaultStylesheet: String = {
        guard let url = Bundle.module.url(forResource: "HTMLDefaultStyle", withExtension: "css"),
              let css = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return css
    }()

    static var defaultStylesheetIsAvailable: Bool { !defaultStylesheet.isEmpty }

    // MARK: - Emission

    /// The CSS texts for `HTMLDocument.styles`, in cascade order.
    public func styleBlocks() -> [String] {
        // An external stylesheet is a complete handover: the `<link>` from
        // `headLinks()` is the whole of the page's appearance.
        guard externalStylesheet == nil else { return [] }

        var blocks: [String] = []
        if usesDefaultStylesheet, !Self.defaultStylesheet.isEmpty {
            blocks.append("@layer \(Self.layerName) {\n\(Self.defaultStylesheet)\n}")
        }
        let generated = generatedCSS()
        if !generated.isEmpty { blocks.append(generated) }
        if let customCSS, !customCSS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(customCSS)
        }
        return blocks
    }

    /// The `<link>` elements for `HTMLDocument.headLinks`: the external
    /// stylesheet if there is one, otherwise any web-font links the font
    /// choices imply.
    public func headLinks() -> [String] {
        if let externalStylesheet {
            return ["<link rel=\"stylesheet\" href=\"\(HTMLEscaping.attribute(externalStylesheet))\">"]
        }
        // Distinct URLs only: nothing stops the same service supplying both
        // roles, and a duplicate link is a second network round trip for bytes
        // the browser already has.
        var seen = Set<String>()
        return [bodyFont, monospaceFont, mathFont].compactMap { (source: FontSource) -> String? in
            guard case .link(let url, _) = source, seen.insert(url).inserted else { return nil }
            return "<link rel=\"stylesheet\" href=\"\(HTMLEscaping.attribute(url))\">"
        }
    }

    /// The unlayered block carrying the caller's choices.
    private func generatedCSS() -> String {
        var css = ""

        // `@font-face` first, and each family only once: nothing stops the same
        // family serving both roles, and duplicate blocks would re-encode the
        // same bytes into the document.
        var embedded = Set<String>()
        for source in [bodyFont, monospaceFont, mathFont] {
            guard case .embedded(let family, let faces) = source,
                  embedded.insert(family).inserted else { continue }
            for face in faces {
                css += """
                @font-face { font-family: "\(family)"; \
                font-style: \(face.isItalic ? "italic" : "normal"); \
                font-weight: \(face.weight); \
                src: url("\(face.dataURI)") format("\(face.format)"); }

                """
            }
        }

        var body: [String] = []
        if let family = bodyFont.cssFamily {
            body.append("font-family: " + Self.stack(family, fallback: "ui-serif, Georgia, serif"))
        }
        if let bodyPixelSize { body.append("font-size: \(Self.length(bodyPixelSize))") }
        if let bodyMargin, !bodyMargin.trimmingCharacters(in: .whitespaces).isEmpty {
            body.append("margin: \(bodyMargin.trimmingCharacters(in: .whitespaces))")
        }
        if let backgroundColor, !backgroundColor.isEmpty {
            body.append("background: \(backgroundColor)")
        }
        if let textColor, !textColor.isEmpty { body.append("color: \(textColor)") }
        if !body.isEmpty {
            css += "body { " + body.map { $0 + ";" }.joined(separator: " ") + " }\n"
        }

        // Headings follow the body face rather than inheriting, because the
        // default stylesheet's `font-family: inherit` would otherwise be
        // outranked by nothing at all — but a template that sets a display face
        // for headings must still win, so this stays in the same block.
        if let family = bodyFont.cssFamily {
            css += "h1, h2, h3, h4, h5, h6 { font-family: "
                + Self.stack(family, fallback: "ui-serif, Georgia, serif") + "; }\n"
        }

        var mono: [String] = []
        if let family = monospaceFont.cssFamily {
            mono.append("font-family: "
                        + Self.stack(family, fallback: "ui-monospace, Menlo, monospace"))
        }
        if let monospacePixelSize { mono.append("font-size: \(Self.length(monospacePixelSize))") }
        if !mono.isEmpty {
            css += Self.monospaceSelector + " { "
                + mono.map { $0 + ";" }.joined(separator: " ") + " }\n"
            // The size lands on the `pre`; a nested `code` must inherit it
            // rather than apply it a second time.
            if monospacePixelSize != nil { css += "pre code { font-size: 1em; }\n" }
        }

        if let family = mathFont.cssFamily {
            // No fallback tail: an OpenType MATH face has no substitute worth
            // naming, and listing a text font behind it would silently produce
            // mathematics set in something that cannot draw a radical.
            css += Self.mathSelector + " { font-family: \(family); }\n"
        }

        return css
    }

    /// Formats a size as a CSS pixel length, dropping a redundant `.0`.
    private static func length(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))px" : "\(value)px"
    }

    /// A `font-family` value with a fallback tail, so an unresolved face
    /// degrades to the default stylesheet's own look rather than to the UA's.
    ///
    /// The tail is omitted when the value already ends in a CSS generic family:
    /// nothing after a generic is ever reached, so appending would only produce
    /// `Georgia, serif, ui-serif, Georgia, serif`.
    private static func stack(_ family: String, fallback: String) -> String {
        let last = family.split(separator: ",").last
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        return Self.genericFamilies.contains(last) ? family : "\(family), \(fallback)"
    }

    private static let genericFamilies: Set<String> = [
        "serif", "sans-serif", "monospace", "cursive", "fantasy",
        "system-ui", "ui-serif", "ui-sans-serif", "ui-monospace", "ui-rounded",
        "math", "emoji", "fangsong"
    ]
}

// MARK: - Applying to a document

public extension HTMLDocument {

    /// Returns a copy carrying `style`'s links and CSS in its head, appended
    /// after whatever the document already holds.
    func applying(_ style: HTMLStyle) -> HTMLDocument {
        var copy = self
        copy.headLinks += style.headLinks()
        copy.styles += style.styleBlocks()
        return copy
    }
}
