//
//  ImageCollector.swift
//  MarkdownScribe
//

import Foundation
import Markdown

/// What a `CollectingImageCustomizer` decided should be copied alongside an
/// exported document, and under what names.
///
/// A *plan*, not an action: nothing here touches the filesystem. Copying is the
/// host's job, for the same reason inlining leaves permission to the host —
/// only the host can acquire a sandbox scope, coordinate the write, or ask the
/// reader where the files may go.
public struct ImageCollection: Sendable, Equatable {

    public struct Item: Sendable, Equatable {
        /// The resolved file to copy.
        public var source: URL
        /// The name it should take inside the folder — usually the source's own
        /// last component, disambiguated when two directories contribute the
        /// same basename.
        public var fileName: String

        public init(source: URL, fileName: String) {
            self.source = source
            self.fileName = fileName
        }
    }

    /// The folder, relative to the exported document, the items belong in.
    public var folderName: String
    /// Files to copy, in encounter order, one entry per distinct source.
    public var items: [Item]

    public init(folderName: String, items: [Item] = []) {
        self.folderName = folderName
        self.items = items
    }

    public var isEmpty: Bool { items.isEmpty }
}

/// Rewrites local image references to point into a sidecar folder, accumulating
/// the plan of what would have to be copied there.
///
/// The third of the three ways an export can treat a local image, alongside
/// embedding it (`ImageInliner`) and leaving it exactly as written (doing
/// nothing at all). This one suits a document that will be published as a
/// folder — the HTML stays small and the images stay images.
///
/// The value/customizer split mirrors `ImageInliner` and `InlineImageCustomizer`:
/// this type does the work and can be driven directly by a host that has its own
/// customizer, while `CollectingImageCustomizer` wraps it for callers that don't.
/// A reference type because it accumulates, and internally locked because the
/// customizer above it promises thread safety.
public final class ImageCollector: @unchecked Sendable {

    private let baseURL: URL?
    private let folderName: String
    private let lock = NSLock()
    /// Resolved source path → the name it was given inside the folder. Keyed by
    /// path so the same image referenced twice is copied once.
    private var assigned: [String: String] = [:]
    private var order: [ImageCollection.Item] = []
    private var problems: [ImagePassThroughReason] = []

    /// - Parameter folderName: the sidecar folder's name. Path separators are
    ///   stripped — this names a single folder beside the document, not a
    ///   location elsewhere.
    public init(baseURL: URL?, folderName: String = "images") {
        self.baseURL = baseURL
        self.folderName = Self.sanitizing(folderName)
    }

    /// The copy plan built so far.
    public var collection: ImageCollection {
        lock.withLock { ImageCollection(folderName: folderName, items: order) }
    }

    /// Images that could not be located, in encounter order. Remote and
    /// already-inline sources are not problems and never appear here.
    public var reportedProblems: [ImagePassThroughReason] {
        lock.withLock { problems }
    }

    public var warnings: [String] {
        reportedProblems.compactMap(\.warningMessage)
    }

    /// The `src` this image should get — a path inside the sidecar folder — or
    /// `nil` to leave the original alone (remote sources, and local ones that
    /// could not be found).
    public func collectedSource(for source: String) -> String? {
        // Remote and already-inline sources are already portable; collecting
        // them would mean downloading, which an exporter has no business doing.
        if let scheme = URL(string: source)?.scheme?.lowercased(),
           ["http", "https", "data"].contains(scheme) {
            return nil
        }
        guard let fileURL = ImageInliner.resolve(source, relativeTo: baseURL) else {
            record(.unresolvable)
            return nil
        }
        do {
            guard try fileURL.checkResourceIsReachable() else {
                record(.missing(fileURL))
                return nil
            }
        } catch let error as NSError {
            record(ImageInliner.passThroughReason(for: error, at: fileURL))
            return nil
        }

        // Percent-encode for the attribute: a file named "cover art.png" is
        // perfectly legal on disk and not legal in a URL. The plan keeps the
        // raw name, because that is what the copy has to write.
        let fileName = claimName(for: fileURL)
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? fileName
        return "\(folderName)/\(encoded)"
    }

    /// The name this source takes inside the folder, assigning one on first
    /// sight. Two files with the same basename from different directories get
    /// `name-2.png`, `name-3.png`, … rather than silently overwriting.
    private func claimName(for fileURL: URL) -> String {
        lock.withLock {
            let key = fileURL.standardizedFileURL.path
            if let existing = assigned[key] { return existing }

            let taken = Set(assigned.values)
            let base = fileURL.deletingPathExtension().lastPathComponent
            let ext = fileURL.pathExtension
            var candidate = fileURL.lastPathComponent
            var suffix = 2
            while taken.contains(candidate) {
                candidate = ext.isEmpty ? "\(base)-\(suffix)" : "\(base)-\(suffix).\(ext)"
                suffix += 1
            }

            assigned[key] = candidate
            order.append(ImageCollection.Item(source: fileURL, fileName: candidate))
            return candidate
        }
    }

    private func record(_ reason: ImagePassThroughReason) {
        guard reason.isProblem else { return }
        lock.withLock { problems.append(reason) }
    }

    /// Reduces a folder name to a single safe path component. An empty or
    /// all-separator name falls back to `images` rather than writing the
    /// sidecar into the document's own directory.
    private static func sanitizing(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let component = trimmed.split(separator: "/").last.map(String.init) ?? ""
        return component.isEmpty || component == "." || component == ".."
            ? "images"
            : component
    }
}

/// An `HTMLRenderCustomizing` over `ImageCollector`, for callers with no
/// customizer of their own. A host that already has one (to give block
/// directives meaning, say) drives the collector directly instead.
public final class CollectingImageCustomizer: HTMLRenderCustomizing, @unchecked Sendable {

    public let collector: ImageCollector

    public init(collector: ImageCollector) {
        self.collector = collector
    }

    public convenience init(baseURL: URL?, folderName: String = "images") {
        self.init(collector: ImageCollector(baseURL: baseURL, folderName: folderName))
    }

    public var collection: ImageCollection { collector.collection }
    public var reportedProblems: [ImagePassThroughReason] { collector.reportedProblems }
    public var warnings: [String] { collector.warnings }

    public func html(for markup: Markup, default defaultHTML: () -> String) -> String? {
        guard let image = markup as? Image, let source = image.source,
              let replacement = collector.collectedSource(for: source) else { return nil }
        return ImageInliner.replacingSource(in: defaultHTML(), original: source,
                                            with: replacement)
    }
}
