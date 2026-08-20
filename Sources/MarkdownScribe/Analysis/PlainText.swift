//
//  PlainText.swift
//  MarkdownScribe
//

import Foundation
import Markdown

/// Plain-text projection of a parsed document and the content-focused stats
/// derived from it. Built on the same `Document` the renderer consumes, so an
/// app never parses twice for one render pass. Consumers that only want HTML
/// pay nothing for this.
public enum PlainText {

    /// The document's readable text: entity-free, markup-free, with block
    /// boundaries as newlines. Raw HTML nodes contribute nothing (their
    /// content isn't authored prose); code blocks and inline code contribute
    /// their text.
    public static func extract(from markup: Markup) -> String {
        var extractor = Extractor()
        extractor.visit(markup)
        return extractor.result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whitespace-separated word count of the readable text.
    public static func wordCount(of markup: Markup) -> Int {
        extract(from: markup)
            .split(whereSeparator: \.isWhitespace)
            .count
    }

    /// Estimated reading time in seconds at a given pace (default 250 wpm, a
    /// typical adult prose rate).
    public static func readingTime(of markup: Markup, wordsPerMinute: Double = 250) -> TimeInterval {
        guard wordsPerMinute > 0 else { return 0 }
        return Double(wordCount(of: markup)) / wordsPerMinute * 60
    }
}

private struct Extractor: MarkupWalker {
    var result = ""

    mutating func defaultVisit(_ markup: Markup) {
        descendInto(markup)
        if markup is any BlockMarkup {
            result += "\n"
        }
    }

    mutating func visitText(_ text: Text) {
        result += text.string
    }

    mutating func visitInlineCode(_ inlineCode: InlineCode) {
        result += inlineCode.code
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
        result += codeBlock.code
        if !codeBlock.code.hasSuffix("\n") {
            result += "\n"
        }
    }

    mutating func visitSoftBreak(_ softBreak: SoftBreak) {
        result += " "
    }

    mutating func visitLineBreak(_ lineBreak: LineBreak) {
        result += "\n"
    }

    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) {}

    mutating func visitHTMLBlock(_ html: HTMLBlock) {}
}
