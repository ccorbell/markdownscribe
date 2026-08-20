//
//  FixtureTests.swift
//  MarkdownScribeTests
//

import Foundation
import Testing
@testable import MarkdownScribe

/// Conformance fixtures: each `Fixtures/<name>.md` renders (default options)
/// to exactly `Fixtures/<name>.html`.
@Suite struct FixtureTests {

    static func fixtureNames() throws -> [String] {
        let urls = Bundle.module.urls(forResourcesWithExtension: "md", subdirectory: "Fixtures") ?? []
        #expect(!urls.isEmpty, "No fixtures found in test bundle")
        return urls.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    @Test(arguments: try fixtureNames())
    func rendersFixture(name: String) throws {
        let markdownURL = try #require(Bundle.module.url(forResource: name,
                                                         withExtension: "md",
                                                         subdirectory: "Fixtures"))
        let expectedURL = try #require(Bundle.module.url(forResource: name,
                                                         withExtension: "html",
                                                         subdirectory: "Fixtures"),
                                       "Missing expected output for fixture \(name)")
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        let expected = try String(contentsOf: expectedURL, encoding: .utf8)

        let rendered = HTMLRenderer().renderFragment(markdown: markdown)
        #expect(rendered == expected, "Fixture \(name) mismatch")
    }
}
