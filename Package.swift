// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "MarkdownScribe",
    platforms: [
        // macOS is the primary target. The floor tracks the consuming apps
        // rather than the language: each of them sits at or above this, and
        // WebKit's MathML Core rendering is only dependable from here up.
        // The `mdscribe` executable is macOS-only in practice, but a product
        // nobody asks for is never built, so one platform list serves all.
        .macOS(.v15),
        .iOS(.v18),
        .visionOS(.v2)
    ],
    products: [
        // Explicitly static: with the automatic product type, Xcode's
        // build-for-testing switches package products to dynamic frameworks,
        // and consumers of the re-exported `Markdown` module (Bel Writer uses
        // `ParseOptions`/`BlockDirective` directly) fail to link against the
        // then-separate Markdown framework.
        .library(name: "MarkdownScribe", type: .static, targets: ["MarkdownScribe"]),
        // The math object model and its MathML codec, depending on nothing —
        // not swift-markdown, not WebKit, not a UI framework. Separately
        // importable because a consumer that only needs math should not link
        // a Markdown parser, and because a Foundation-only target is the only
        // shape that compiles everywhere a client app runs (watchOS included,
        // where there is no web view to render into).
        //
        // `MarkdownScribe` re-exports it, so a consumer of that product never
        // needs to name this one.
        .library(name: "MathScribe", type: .static, targets: ["MathScribe"]),
        // The command-line converter. It ships alongside the library rather
        // than in its own package so that a change to the export formats can
        // be exercised end-to-end from one checkout; library consumers never
        // build it.
        .executable(name: "mdscribe", targets: ["mdscribe"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
        // Used only by the `mdscribe` executable target.
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0")
    ],
    targets: [
        // Foundation only, deliberately: see the product comment above. Nothing
        // may be added here that does not build on every supported platform.
        .target(
            name: "MathScribe"
        ),
        .target(
            name: "MarkdownScribe",
            dependencies: [
                "MathScribe",
                .product(name: "Markdown", package: "swift-markdown")
            ],
            resources: [
                // The default stylesheets ship as real .css files so they can
                // be edited by eye. Reached via `Bundle.module`; tests assert
                // both load, so a packaging regression fails the suite rather
                // than silently producing unstyled output.
                .process("Resources"),
                .process("PDF/Resources")
            ]
        ),
        .executableTarget(
            name: "mdscribe",
            dependencies: [
                "MarkdownScribe",
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ],
            // The tool's own documentation lives beside its source; it is not
            // a resource, and an undeclared file in a target directory is a
            // build warning.
            exclude: ["README.md"]
        ),
        .testTarget(
            name: "MarkdownScribeTests",
            dependencies: ["MarkdownScribe"],
            resources: [
                .copy("Fixtures")
            ]
        ),
        .testTarget(
            name: "MathScribeTests",
            dependencies: ["MathScribe"]
        ),
        .testTarget(
            name: "mdscribeTests",
            dependencies: ["mdscribe"]
        )
    ]
)
