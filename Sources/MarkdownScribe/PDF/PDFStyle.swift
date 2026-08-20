//
//  PDFStyle.swift
//  MarkdownScribe
//

import Foundation

/// The typographic half of PDF output — everything about how the text is set,
/// as opposed to `PDFPageSetup`, which is about the shape of the paper.
///
/// The defaults live in `PDFDefaultStyle.css`, a real stylesheet resource
/// rather than a Swift string literal: it is meant to be edited by eye, and
/// diffing typography as CSS is far easier than as an escaped literal.
public struct PDFStyle: Sendable, Equatable {

    /// The cascade layer the default stylesheet is injected into.
    ///
    /// Layered rules lose to unlayered rules **regardless of source order**, so
    /// putting our defaults in a layer is what lets a caller's `--template`
    /// override them with ordinary CSS, without the template having to know we
    /// exist or fight us on specificity.
    ///
    /// Known limitation: a template that declares its own `@layer` *before* our
    /// block would order itself below `markdownscribe.base` and lose. Templates
    /// that use plain unlayered CSS — which is all of them today — are
    /// unaffected.
    public static let layerName = "markdownscribe.base"

    /// Body text size in points. Print convention is 10–12pt; WebKit's UA
    /// default of 16px is a screen size and reads far too large on paper.
    public var bodyPointSize: Double

    /// Whether to inject the default stylesheet at all. `false` hands the
    /// caller's template complete control, including the UA defaults.
    public var usesDefaultStylesheet: Bool

    public init(bodyPointSize: Double = 11, usesDefaultStylesheet: Bool = true) {
        self.bodyPointSize = bodyPointSize
        self.usesDefaultStylesheet = usesDefaultStylesheet
    }

    // MARK: - The stylesheet

    /// The default stylesheet's text, loaded from the package resource.
    ///
    /// If this is ever empty, the resource bundle did not make it into the
    /// build — `defaultStylesheetIsAvailable` exists so a test catches that as
    /// a packaging regression rather than a mysteriously ugly PDF.
    static let defaultStylesheet: String = {
        guard let url = Bundle.module.url(forResource: "PDFDefaultStyle", withExtension: "css"),
              let css = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return css
    }()

    /// Whether the default stylesheet resource was found. Tested, not for
    /// callers to branch on.
    static var defaultStylesheetIsAvailable: Bool { !defaultStylesheet.isEmpty }

    /// The complete `<style>` block to inject **first** in the head, or `nil`
    /// when defaults are turned off.
    ///
    /// The body size is applied as a trailing custom-property override rather
    /// than by rewriting the stylesheet text: same layer, same specificity,
    /// later wins, and the CSS file stays a plain readable stylesheet.
    func baseStyleBlock() -> String? {
        guard usesDefaultStylesheet, !Self.defaultStylesheet.isEmpty else { return nil }
        let size = PDFPageSetup.format(bodyPointSize)
        return """
        <style>
        @layer \(Self.layerName) {
        \(Self.defaultStylesheet)
        :root { --ms-body-size: \(size)pt; }
        }
        </style>

        """
    }
}

// MARK: - Parsing

extension PDFStyle {

    /// A body size in points. Shares `parseLength`'s unit handling, then
    /// applies a sanity range — a 0pt or 500pt body is a mistake, not a
    /// preference, and silently honoring it wastes the author's time.
    public static func parseBodySize(_ raw: String) -> Double? {
        guard let points = PDFPageSetup.parseLength(raw),
              points >= 4, points <= 72 else { return nil }
        return points
    }
}
