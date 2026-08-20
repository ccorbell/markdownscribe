//
//  ImageInliner.swift
//  MarkdownScribe
//

import Foundation
import Markdown

#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Why an image source was left as-is instead of being embedded.
///
/// Callers discriminate on this rather than on a bare `nil`, because the right
/// response differs sharply by case: a sandbox refusal is worth offering the
/// reader a permission grant, while a missing file is a typo in the source and
/// nagging about it would be noise.
public enum ImagePassThroughReason: Sendable, Equatable {

    /// A `http:`, `https:`, or already-inline `data:` source. Not a defect —
    /// these are meant to pass through.
    case notALocalFile
    /// The source didn't resolve to a filesystem location at all (empty, or
    /// relative with no base directory to resolve against).
    case unresolvable
    /// Resolved to a path with nothing there.
    case missing(URL)
    /// The file exists but the process was refused permission to read it.
    case permissionDenied(URL)
    /// Larger than the configured budget.
    case tooLarge(URL, bytes: Int)
    /// Zero bytes — a syntactically valid but useless `data:` URI.
    case empty(URL)
    /// Read failed for some other reason.
    case unreadable(URL, message: String)

    /// Whether this represents something the author would want to know about.
    /// `notALocalFile` is normal operation; everything else lost an image.
    public var isProblem: Bool {
        if case .notALocalFile = self { return false }
        return true
    }

    /// A short human-readable explanation, or `nil` when there is nothing worth
    /// reporting. Suitable for a warning sink.
    public var warningMessage: String? {
        switch self {
        case .notALocalFile:
            nil
        case .unresolvable:
            "Could not resolve an image reference to a file."
        case .missing(let url):
            "Image not found: \(url.path)"
        case .permissionDenied(let url):
            "No permission to read image: \(url.path)"
        case .tooLarge(let url, let bytes):
            "Image too large to embed (\(bytes) bytes): \(url.path)"
        case .empty(let url):
            "Image file is empty: \(url.path)"
        case .unreadable(let url, let message):
            "Could not read image \(url.path): \(message)"
        }
    }
}

/// The result of trying to embed one image.
public enum ImageInliningOutcome: Sendable, Equatable {

    /// A complete `data:` URI carrying the image bytes.
    case inlined(String)
    /// The original source should be left in place.
    case passedThrough(ImagePassThroughReason)

    /// The `data:` URI, or `nil` if the source should be left alone — the
    /// shape callers want when they don't care *why*.
    public var dataURI: String? {
        if case .inlined(let uri) = self { return uri }
        return nil
    }
}

/// Turns local Markdown image references into self-contained `data:` URIs.
///
/// Both of MarkdownScribe's WebKit consumers need this for the same reason:
/// `loadHTMLString(_:baseURL:)` gives the web content a null origin with **no**
/// file access, so `file://` subresources referenced from string-loaded HTML
/// never load, and `baseURL` does not change that. Embedding the bytes
/// sidesteps it entirely and has the side benefit of making the composed HTML
/// portable.
///
/// This type is deliberately free of any sandbox or permission handling: it
/// reads what it is allowed to read and reports what it could not. A host app
/// that needs to *acquire* access first (security-scoped bookmarks, document
/// pickers) wraps this and holds that scope for the inliner's lifetime.
public struct ImageInliner: Sendable {

    /// Default ceiling on an embedded image's on-disk size. Base64 grows bytes
    /// by ~4/3 and the whole document is one string the web view parses at
    /// once, so a runaway asset would hitch the render; oversized images are
    /// skipped instead. Generous for a document's figures and portraits.
    public static let defaultMaximumBytes = 25 * 1024 * 1024

    /// The directory relative references resolve against — normally the
    /// Markdown file's own folder.
    public var baseURL: URL?

    /// Ceiling on an embedded image's on-disk size.
    public var maximumBytes: Int

    public init(baseURL: URL?, maximumBytes: Int = ImageInliner.defaultMaximumBytes) {
        self.baseURL = baseURL
        self.maximumBytes = maximumBytes
    }

    /// Attempts to embed `source`, reporting why if it declines.
    public func inline(_ source: String) -> ImageInliningOutcome {
        // Remote images load over the network normally; `data:` is already
        // inline. Only local references need embedding.
        if let scheme = URL(string: source)?.scheme?.lowercased(),
           ["http", "https", "data"].contains(scheme) {
            return .passedThrough(.notALocalFile)
        }
        guard let fileURL = Self.resolve(source, relativeTo: baseURL) else {
            return .passedThrough(.unresolvable)
        }

        // Check the advertised size before reading, so an enormous file is
        // never pulled into memory just to be rejected.
        let advertised = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        if let advertised, advertised > maximumBytes {
            return .passedThrough(.tooLarge(fileURL, bytes: advertised))
        }

        do {
            let data = try Data(contentsOf: fileURL)
            guard !data.isEmpty else { return .passedThrough(.empty(fileURL)) }
            guard data.count <= maximumBytes else {
                return .passedThrough(.tooLarge(fileURL, bytes: data.count))
            }
            return .inlined("data:\(Self.mimeType(for: fileURL));base64,\(data.base64EncodedString())")
        } catch let error as NSError {
            return .passedThrough(Self.passThroughReason(for: error, at: fileURL))
        }
    }

    /// Convenience for callers that only want the URI.
    public func dataURI(for source: String) -> String? {
        inline(source).dataURI
    }

    // MARK: - Resolution

    /// Resolves a Markdown image source to a filesystem URL. Handles absolute
    /// paths, explicit `file:` URLs, and relative paths against `baseURL`;
    /// percent-encoding in the source is decoded first.
    public static func resolve(_ source: String, relativeTo baseURL: URL?) -> URL? {
        if let url = URL(string: source), url.isFileURL { return url.standardizedFileURL }
        let path = source.removingPercentEncoding ?? source
        guard !path.isEmpty else { return nil }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        guard let baseURL else { return nil }
        // Force directory semantics on the base. `URL(fileURLWithPath:relativeTo:)`
        // resolves against the base's *parent* when the base lacks its directory
        // flag — so a folder URL built with `appendingPathComponent(_:)` (no
        // `isDirectory:`) silently resolves images one level too high. `baseURL`
        // is documented as a directory, so honor that rather than trusting how
        // the caller happened to construct it.
        let directory = baseURL.hasDirectoryPath
            ? baseURL
            : URL(fileURLWithPath: baseURL.path, isDirectory: true)
        return URL(fileURLWithPath: path, relativeTo: directory).standardizedFileURL
    }

    // MARK: - Classification

    /// Separates "you may not read this" from "there is nothing here" across
    /// the Cocoa and POSIX error domains — the distinction a host app needs to
    /// decide whether asking the user for access would even help.
    ///
    /// Shared with `CollectingImageCustomizer`, which reaches a file the same
    /// ways and wants the same distinction.
    static func passThroughReason(for error: NSError, at url: URL) -> ImagePassThroughReason {
        let isPermission = (error.domain == NSCocoaErrorDomain
                            && error.code == NSFileReadNoPermissionError)
            || (error.domain == NSPOSIXErrorDomain
                && (error.code == Int(EPERM) || error.code == Int(EACCES)))
        if isPermission { return .permissionDenied(url) }

        // Both Cocoa spellings: `NSFileReadNoSuchFileError` (260) is what a
        // failed read reports; `NSFileNoSuchFileError` (4) is the generic
        // file-operation one, and turns up from other Foundation entry points.
        let isMissing = (error.domain == NSCocoaErrorDomain
                         && (error.code == NSFileReadNoSuchFileError
                             || error.code == NSFileNoSuchFileError))
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
        if isMissing { return .missing(url) }

        return .unreadable(url, message: error.localizedDescription)
    }

    // MARK: - MIME types

    /// The image types worth naming explicitly, so the common path needs no
    /// platform services and stays testable anywhere.
    private static let knownMIMETypes: [String: String] = [
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp",
        "svg": "image/svg+xml",
        "bmp": "image/bmp",
        "tif": "image/tiff",
        "tiff": "image/tiff",
        "heic": "image/heic",
        "heif": "image/heif",
        "avif": "image/avif",
        "ico": "image/vnd.microsoft.icon"
    ]

    /// MIME type from the file extension: the table above first, then the
    /// system's type database where there is one, then a generic binary type
    /// so an unknown extension still yields a syntactically valid URI.
    public static func mimeType(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if let known = knownMIMETypes[ext] { return known }
        #if canImport(UniformTypeIdentifiers)
        if let inferred = UTType(filenameExtension: ext)?.preferredMIMEType { return inferred }
        #endif
        return "application/octet-stream"
    }

    // MARK: - Rewriting rendered image tags

    /// Swaps the `src` of an already-emitted `<img>` tag, preserving everything
    /// else the default emitter produced (`alt`, `title`, escaping).
    ///
    /// Shared because the "which occurrence is the src" reasoning is subtle and
    /// worth stating once: `HTMLRenderer.visitImage` emits `src` **first**, so
    /// replacing the first match of the escaped `src="…"` needle can never hit
    /// a same-valued `alt`. Returns `nil` if the needle isn't found, meaning
    /// the caller should leave the tag alone.
    public static func replacingSource(in tag: String,
                                       original: String,
                                       with replacement: String) -> String? {
        let needle = "src=\"\(HTMLEscaping.attribute(original))\""
        guard let range = tag.range(of: needle) else { return nil }
        return tag.replacingCharacters(in: range, with: "src=\"\(replacement)\"")
    }
}

// MARK: - Render customization

/// A render customizer that embeds local images as `data:` URIs, collecting
/// the ones it could not embed so the caller can report them.
///
/// This is the piece a PDF or standalone-HTML export wants: WebKit gives
/// string-loaded content no file access, so an export that doesn't inline its
/// images simply doesn't have them.
///
/// A reference type because rendering must record what it skipped, and
/// internally locked because `HTMLRenderCustomizing` promises thread safety.
public final class InlineImageCustomizer: HTMLRenderCustomizing, @unchecked Sendable {

    private let inliner: ImageInliner
    private let lock = NSLock()
    private var problems: [ImagePassThroughReason] = []

    public init(inliner: ImageInliner) {
        self.inliner = inliner
    }

    public convenience init(baseURL: URL?,
                            maximumBytes: Int = ImageInliner.defaultMaximumBytes) {
        self.init(inliner: ImageInliner(baseURL: baseURL, maximumBytes: maximumBytes))
    }

    /// Images that could not be embedded, in encounter order. Remote and
    /// already-inline sources are not problems and never appear here.
    public var reportedProblems: [ImagePassThroughReason] {
        lock.withLock { problems }
    }

    /// Warning lines for everything that failed to embed — the shape a
    /// `onWarning` sink wants.
    public var warnings: [String] {
        reportedProblems.compactMap(\.warningMessage)
    }

    public func html(for markup: Markup, default defaultHTML: () -> String) -> String? {
        guard let image = markup as? Image, let source = image.source else { return nil }

        switch inliner.inline(source) {
        case .inlined(let dataURI):
            return ImageInliner.replacingSource(in: defaultHTML(),
                                                original: source, with: dataURI)
        case .passedThrough(let reason):
            if reason.isProblem {
                lock.withLock { problems.append(reason) }
            }
            return nil  // Leave the original tag exactly as emitted.
        }
    }
}
