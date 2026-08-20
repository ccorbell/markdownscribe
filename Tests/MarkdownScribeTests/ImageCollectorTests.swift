//
//  ImageCollectorTests.swift
//  MarkdownScribe
//

import Foundation
import Testing
@testable import MarkdownScribe

@Suite("Image collection")
struct ImageCollectorTests {

    /// A folder of real files to reference; each test gets its own so names
    /// can't collide across runs.
    private func makeFolder(_ names: [String]) throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("collect-\(UUID().uuidString)", isDirectory: true)
        for name in names {
            let file = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
        }
        return folder
    }

    private func render(_ markdown: String, in folder: URL?,
                        folderName: String = "images")
    -> (html: String, collector: CollectingImageCustomizer) {
        let collector = CollectingImageCustomizer(baseURL: folder, folderName: folderName)
        let html = HTMLRenderer(customizing: collector).render(markdown: markdown)
        return (html, collector)
    }

    @Test func localImageIsRewrittenIntoTheFolderAndPlanned() throws {
        let folder = try makeFolder(["photo.png"])
        let (html, collector) = render("![A photo](photo.png)", in: folder)

        #expect(html.contains(#"src="images/photo.png""#))
        #expect(html.contains(#"alt="A photo""#), "Everything but the src survives")
        #expect(collector.collection.folderName == "images")
        #expect(collector.collection.items.count == 1)
        #expect(collector.collection.items[0].fileName == "photo.png")
        #expect(collector.collection.items[0].source.lastPathComponent == "photo.png")
        #expect(collector.warnings.isEmpty)
    }

    @Test func theSameImageTwiceIsCopiedOnce() throws {
        let folder = try makeFolder(["photo.png"])
        let (html, collector) = render("![a](photo.png)\n\n![b](./photo.png)", in: folder)

        #expect(collector.collection.items.count == 1)
        #expect(html.components(separatedBy: "images/photo.png").count - 1 == 2)
    }

    /// Two directories can each hold a `cover.png`. Copying both under one name
    /// would silently lose one of them.
    @Test func collidingBasenamesAreDisambiguated() throws {
        let folder = try makeFolder(["cover.png", "art/cover.png"])
        let (html, collector) = render("![a](cover.png)\n\n![b](art/cover.png)", in: folder)

        let names = collector.collection.items.map(\.fileName)
        #expect(names == ["cover.png", "cover-2.png"])
        #expect(html.contains("images/cover.png"))
        #expect(html.contains("images/cover-2.png"))
    }

    /// Legal on disk, not legal in a URL — but the copy still has to write the
    /// raw name.
    @Test func spacesArePercentEncodedInTheAttributeButNotInThePlan() throws {
        let folder = try makeFolder(["cover art.png"])
        let (html, collector) = render("![a](cover%20art.png)", in: folder)

        #expect(html.contains("images/cover%20art.png"))
        #expect(collector.collection.items[0].fileName == "cover art.png")
    }

    @Test(arguments: ["https://example.com/x.png", "http://example.com/x.png",
                      "data:image/png;base64,AAAA"])
    func remoteAndInlineSourcesAreLeftAlone(_ source: String) throws {
        let folder = try makeFolder([])
        let (html, collector) = render("![a](\(source))", in: folder)

        #expect(html.contains("src=\"\(source)\""))
        #expect(collector.collection.isEmpty)
        #expect(collector.warnings.isEmpty, "Not collecting a remote image is not a defect")
    }

    @Test func aMissingFileIsReportedAndLeftAsWritten() throws {
        let folder = try makeFolder([])
        let (html, collector) = render("![a](nope.png)", in: folder)

        #expect(html.contains(#"src="nope.png""#))
        #expect(collector.collection.isEmpty)
        #expect(collector.warnings.count == 1)
        #expect(collector.warnings[0].contains("nope.png"))
    }

    @Test func withoutABaseFolderRelativeSourcesAreUnresolvable() {
        let (html, collector) = render("![a](photo.png)", in: nil)

        #expect(html.contains(#"src="photo.png""#))
        #expect(collector.collection.isEmpty)
        #expect(collector.reportedProblems == [.unresolvable])
    }

    // MARK: Folder naming

    @Test func theFolderNameIsTheCallersChoice() throws {
        let folder = try makeFolder(["photo.png"])
        let (html, collector) = render("![a](photo.png)", in: folder, folderName: "assets")

        #expect(html.contains("assets/photo.png"))
        #expect(collector.collection.folderName == "assets")
    }

    /// The name is a folder beside the document, not a location elsewhere —
    /// a traversal or an empty name would write outside where the reader
    /// pointed.
    @Test("Folder names reduce to one safe component",
          arguments: [("../secrets", "secrets"), ("a/b/c", "c"), ("", "images"),
                      ("   ", "images"), ("/", "images"), ("..", "images")])
    func folderNamesAreSanitized(_ given: String, _ expected: String) {
        let collector = CollectingImageCustomizer(baseURL: nil, folderName: given)
        #expect(collector.collection.folderName == expected)
    }
}
