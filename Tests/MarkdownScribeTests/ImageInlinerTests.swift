//
//  ImageInlinerTests.swift
//  MarkdownScribe
//

import Foundation
import Testing
@testable import MarkdownScribe

@Suite("Image inlining")
struct ImageInlinerTests {

    /// A scratch directory with a one-pixel PNG in it, cleaned up per test.
    private struct Fixture: ~Copyable {
        let folder: URL
        let imageName = "figure.png"
        /// The smallest thing that is unambiguously a PNG by its signature.
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        init() throws {
            folder = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("ImageInlinerTests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes.write(to: folder.appendingPathComponent(imageName))
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - The happy path

    @Test func inlinesARelativeImageAgainstTheBaseDirectory() throws {
        let fixture = try Fixture()
        let inliner = ImageInliner(baseURL: fixture.folder)

        let uri = try #require(inliner.dataURI(for: fixture.imageName))
        #expect(uri.hasPrefix("data:image/png;base64,"))
        let encoded = String(uri.dropFirst("data:image/png;base64,".count))
        #expect(Data(base64Encoded: encoded) == fixture.bytes, "The bytes must survive the trip")
    }

    @Test func inlinesAnAbsolutePathWithNoBaseDirectory() throws {
        let fixture = try Fixture()
        let path = fixture.folder.appendingPathComponent(fixture.imageName).path
        #expect(ImageInliner(baseURL: nil).dataURI(for: path) != nil)
    }

    @Test func inlinesAnExplicitFileURL() throws {
        let fixture = try Fixture()
        let url = fixture.folder.appendingPathComponent(fixture.imageName)
        #expect(ImageInliner(baseURL: nil).dataURI(for: url.absoluteString) != nil)
    }

    /// Regression: a base URL built with `appendingPathComponent(_:)` carries
    /// no directory flag, and `URL(fileURLWithPath:relativeTo:)` then resolves
    /// against its *parent* — quietly reading images from one level too high.
    /// `resolve` normalizes the base, so both spellings must agree.
    @Test func resolvesTheSameWhetherOrNotTheBaseIsFlaggedADirectory() throws {
        let fixture = try Fixture()
        let unflagged = fixture.folder
        let flagged = URL(fileURLWithPath: fixture.folder.path, isDirectory: true)

        let viaUnflagged = ImageInliner.resolve(fixture.imageName, relativeTo: unflagged)
        let viaFlagged = ImageInliner.resolve(fixture.imageName, relativeTo: flagged)

        #expect(viaUnflagged == viaFlagged)
        #expect(viaUnflagged?.path == fixture.folder.appendingPathComponent(fixture.imageName).path,
                "The image must resolve inside the base directory, not beside it")
    }

    @Test func decodesPercentEncodingInTheSource() throws {
        let fixture = try Fixture()
        let spaced = "a figure.png"
        try fixture.bytes.write(to: fixture.folder.appendingPathComponent(spaced))

        let inliner = ImageInliner(baseURL: fixture.folder)
        #expect(inliner.dataURI(for: "a%20figure.png") != nil)
    }

    // MARK: - Pass-through

    @Test(arguments: [
        "http://example.com/a.png",
        "https://example.com/a.png",
        "HTTPS://example.com/a.png",
        "data:image/png;base64,iVBORw0KGgo="
    ])
    func leavesNonLocalSourcesAlone(_ source: String) {
        let outcome = ImageInliner(baseURL: nil).inline(source)
        #expect(outcome == .passedThrough(.notALocalFile))
        #expect(outcome.dataURI == nil)
    }

    @Test func remoteSourcesAreNotReportedAsProblems() {
        let outcome = ImageInliner(baseURL: nil).inline("https://example.com/a.png")
        guard case .passedThrough(let reason) = outcome else {
            Issue.record("Expected a pass-through")
            return
        }
        #expect(!reason.isProblem, "A remote image is normal operation, not a defect")
        #expect(reason.warningMessage == nil)
    }

    @Test func relativeSourceWithNoBaseDirectoryIsUnresolvable() {
        #expect(ImageInliner(baseURL: nil).inline("figure.png")
                == .passedThrough(.unresolvable))
    }

    @Test func emptySourceIsUnresolvable() {
        #expect(ImageInliner(baseURL: nil).inline("") == .passedThrough(.unresolvable))
    }

    // MARK: - Failures that must warn rather than throw

    @Test func missingFileIsReportedAsMissing() throws {
        let fixture = try Fixture()
        let outcome = ImageInliner(baseURL: fixture.folder).inline("nope.png")

        guard case .passedThrough(.missing(let url)) = outcome else {
            Issue.record("Expected .missing, got \(outcome)")
            return
        }
        #expect(url.lastPathComponent == "nope.png")
        #expect(outcome.dataURI == nil, "The original reference must be left in place")
    }

    @Test func missingIsDistinguishedFromPermissionDenied() throws {
        // The whole reason the outcome carries a reason: the app offers a
        // folder grant for one and stays quiet for the other.
        let fixture = try Fixture()
        let outcome = ImageInliner(baseURL: fixture.folder).inline("nope.png")
        #expect(outcome != .passedThrough(.permissionDenied(
            fixture.folder.appendingPathComponent("nope.png"))))
    }

    @Test func oversizedFileIsSkipped() throws {
        let fixture = try Fixture()
        let inliner = ImageInliner(baseURL: fixture.folder, maximumBytes: 4)

        let outcome = inliner.inline(fixture.imageName)
        guard case .passedThrough(.tooLarge(_, let bytes)) = outcome else {
            Issue.record("Expected .tooLarge, got \(outcome)")
            return
        }
        #expect(bytes == fixture.bytes.count)
    }

    @Test func emptyFileIsSkipped() throws {
        let fixture = try Fixture()
        try Data().write(to: fixture.folder.appendingPathComponent("blank.png"))
        let outcome = ImageInliner(baseURL: fixture.folder).inline("blank.png")

        guard case .passedThrough(.empty) = outcome else {
            Issue.record("Expected .empty, got \(outcome)")
            return
        }
    }

    @Test func everyFailureCarriesAWarningMessage() throws {
        let fixture = try Fixture()
        let url = fixture.folder.appendingPathComponent("x.png")
        let reasons: [ImagePassThroughReason] = [
            .unresolvable, .missing(url), .permissionDenied(url),
            .tooLarge(url, bytes: 99), .empty(url), .unreadable(url, message: "disk on fire")
        ]
        for reason in reasons {
            #expect(reason.isProblem, "\(reason) lost an image, so it is a problem")
            #expect(reason.warningMessage?.isEmpty == false,
                    "\(reason) must be explainable to the author")
        }
    }

    // MARK: - MIME types

    @Test(arguments: [
        ("png", "image/png"), ("jpg", "image/jpeg"), ("jpeg", "image/jpeg"),
        ("gif", "image/gif"), ("webp", "image/webp"), ("svg", "image/svg+xml"),
        ("tiff", "image/tiff"), ("heic", "image/heic")
    ])
    func mapsExtensionsToMIMETypes(_ ext: String, _ expected: String) {
        let url = URL(fileURLWithPath: "/tmp/figure.\(ext)")
        #expect(ImageInliner.mimeType(for: url) == expected)
    }

    @Test func mimeTypeIsCaseInsensitive() {
        #expect(ImageInliner.mimeType(for: URL(fileURLWithPath: "/tmp/a.PNG")) == "image/png")
    }

    @Test func unknownExtensionStillYieldsAValidType() {
        let type = ImageInliner.mimeType(for: URL(fileURLWithPath: "/tmp/a.qqzz"))
        #expect(!type.isEmpty)
        #expect(!type.contains(" "), "Must be usable inside a data: URI")
    }
}
