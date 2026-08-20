//
//  OutputFormatTests.swift
//  mdscribe
//

import Foundation
import MarkdownScribe
import Testing
@testable import mdscribe

@Suite("Output format inference")
struct OutputFormatInferenceTests {

    @Test func htmlExtensionsInfer() {
        #expect(OutputFormat.infer(fromOutputPath: "out.html") == .html)
        #expect(OutputFormat.infer(fromOutputPath: "out.htm") == .html)
        #expect(OutputFormat.infer(fromOutputPath: "/tmp/nested/dir/page.HTML") == .html)
    }

    @Test func pdfExtensionInfers() {
        #expect(OutputFormat.infer(fromOutputPath: "out.pdf") == .pdf)
        #expect(OutputFormat.infer(fromOutputPath: "/tmp/Book.PDF") == .pdf)
    }

    @Test func everyFormatIsReachableFromItsExtensions() {
        for format in OutputFormat.allCases {
            for ext in format.fileExtensions {
                #expect(OutputFormat.infer(fromOutputPath: "f.\(ext)") == format)
            }
        }
    }

    @Test func unsupportedOrMissingExtensionsDoNot() {
        #expect(OutputFormat.infer(fromOutputPath: "out.docx") == nil)
        #expect(OutputFormat.infer(fromOutputPath: "out") == nil)
        #expect(OutputFormat.infer(fromOutputPath: "") == nil)
        #expect(OutputFormat.infer(fromOutputPath: ".html") == nil,
                "A bare dotfile named '.html' has no extension")
    }
}

@Suite("HTML export")
struct HTMLExportTests {

    @Test func producesFullDocumentWithRenderedBodyAndTitle() throws {
        let markdown = """
        # Heading

        Some *emphasis* and a [link](https://example.com).
        """
        let data = try OutputFormat.html.export(markdown: markdown, title: "My Doc")
        let html = try #require(String(data: data, encoding: .utf8))

        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("<title>My Doc</title>"))
        #expect(html.contains("<h1>Heading</h1>"))
        #expect(html.contains("<em>emphasis</em>"))
        #expect(html.contains(#"<a href="https://example.com">link</a>"#))
    }

    @Test func escapesTitle() throws {
        let data = try OutputFormat.html.export(markdown: "text", title: "A <B> & C")
        let html = try #require(String(data: data, encoding: .utf8))
        #expect(html.contains("<title>A &lt;B&gt; &amp; C</title>"))
    }

    @Test func frontmatterTitleBeatsFilenameTitle() throws {
        let data = try OutputFormat.html.export(markdown: "---\ntitle: Authored\n---\nx",
                                            title: "filename-stem")
        let html = try #require(String(data: data, encoding: .utf8))
        #expect(html.contains("<title>Authored</title>"))
        #expect(!html.contains("filename-stem"))
    }

    @Test func templatedExportSplicesIntoTemplate() throws {
        // Template mechanics are tested in MarkdownScribe; this is the CLI
        // seam check that a supplied template is actually used.
        let template = try HTMLDocument(
            template: "<html><head><title>Own Title</title></head><body>old</body></html>")
        let data = try OutputFormat.html.export(markdown: "# New", title: "ignored",
                                            template: template)
        let html = try #require(String(data: data, encoding: .utf8))
        #expect(html.contains("<h1>New</h1>"))
        #expect(!html.contains("old"))
        #expect(html.contains("<title>Own Title</title>"), "Template title is kept")
    }
}

@Suite("PDF export", .enabled(if: ProcessInfo.processInfo.environment["MDSCRIBE_SKIP_WEBKIT_TESTS"] == nil))
struct PDFExportTests {

    @Test func producesPDFBytes() throws {
        let data = try OutputFormat.pdf.export(markdown: "# Heading\n\nBody text.",
                                               title: "My Doc") { _ in }
        #expect(data.starts(with: Array("%PDF-".utf8)))
    }

    /// Front matter no longer decides the page — a document that names one is
    /// simply not consulted, so there is nothing to warn about either.
    @Test func frontmatterPageKeysAreIgnoredWithoutComplaint() throws {
        var warnings: [String] = []
        let data = try OutputFormat.pdf.export(
            markdown: "---\npage-size: tabloid\n---\ntext",
            title: "t") { warnings.append($0) }
        #expect(warnings.isEmpty)
        #expect(data.starts(with: Array("%PDF-".utf8)))
    }

    /// …but the metadata half still travels, which is the whole reason front
    /// matter is still parsed at all.
    @Test func frontmatterMetadataStillReachesTheDocument() throws {
        let data = try OutputFormat.pdf.export(
            markdown: "---\ntitle: The Sea Voyage\nauthor: A. Writer\n---\ntext",
            title: "filename-stem") { _ in }
        let bytes = String(decoding: data, as: UTF8.self)
        #expect(bytes.contains("The Sea Voyage"))
        #expect(!bytes.contains("filename-stem"))
    }

    @Test func imagesCanBeCollectedBesideTheOutput() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: folder.appendingPathComponent("plate.png"))

        var overrides = ExportOverrides()
        overrides.images = .collect
        overrides.imageFolderName = "figures"
        overrides.imageDestination = folder.appendingPathComponent("figures", isDirectory: true)

        let data = try OutputFormat.html.export(markdown: "![p](plate.png)", title: "t",
                                                baseURL: folder, overrides: overrides) { _ in }
        let html = String(decoding: data, as: UTF8.self)
        #expect(html.contains(#"src="figures/plate.png""#))
        #expect(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("figures/plate.png").path))
    }

    @Test func htmlStylingFlagsReachTheDocument() throws {
        var overrides = ExportOverrides()
        overrides.htmlStyle = HTMLStyle(bodyFont: .family("Georgia, serif"),
                                        backgroundColor: "#fdfdfd")
        let data = try OutputFormat.html.export(markdown: "x", title: "t",
                                                overrides: overrides) { _ in }
        let html = String(decoding: data, as: UTF8.self)
        #expect(html.contains("font-family: Georgia, serif;"))
        #expect(html.contains("background: #fdfdfd;"))
        #expect(html.contains("@layer \(HTMLStyle.layerName)"), "…on top of the base sheet")
    }

    @Test func acceptsAnHTMLTemplate() throws {
        #expect(OutputFormat.pdf.supportsHTMLTemplate)
        let template = try HTMLDocument(
            template: "<html><head><title>Own</title></head><body>${body}</body></html>")
        let data = try OutputFormat.pdf.export(markdown: "# New", title: "ignored",
                                               template: template) { _ in }
        #expect(data.starts(with: Array("%PDF-".utf8)))
    }
}
