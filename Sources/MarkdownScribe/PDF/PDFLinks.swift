//
//  PDFLinks.swift
//  MarkdownScribe
//

#if canImport(CoreGraphics)

import CoreGraphics
import Foundation

/// Carries the document's hyperlinks through pagination as real PDF link
/// annotations.
///
/// WebKit does annotate its slices, but none of that survives to the output
/// (measured; see `pdf-webkit-findings.md` §12). `PDFAssembler` places each
/// slice with `drawPDFPage`, which copies a page's content stream and nothing
/// else, so every annotation is left behind. And the ones WebKit writes for
/// same-document links would be useless even if they were carried over: their
/// `/Dest` references name objects that are never written, whether or not the
/// target shares the slice.
///
/// So links take the same route as page breaks. A script measures where each
/// link's text sits and where each same-document target is, `layout` maps
/// those positions onto the chosen pages, and the assembler writes them with
/// `CGPDFContext`'s own link calls — still no PDFKit.
///
/// Like `PDFPaginator`, everything past the script is pure and synchronous so
/// it can be tested without WebKit.
enum PDFLinks {

    /// Where following a link goes.
    enum Target: Equatable, Sendable {
        /// Out of the document.
        case url(URL)
        /// To another place in the document, by the target element's `id` (or
        /// an `<a name>`). The name is also the PDF destination's name.
        case anchor(String)
    }

    /// One `<a href>`, and the boxes its text occupies.
    struct Link: Equatable, Sendable {
        var target: Target
        /// One rect per rendered line, so a link that wraps is clickable on
        /// every line and not across the gap between them. In points, from the
        /// top-left of the document.
        var rects: [CGRect]
    }

    /// Everything the link script reported, converted to points.
    struct Measured: Equatable, Sendable {
        var links: [Link] = []
        /// The top-left of every element a same-document link points at, in
        /// points from the top-left of the document. Only targets something
        /// links to are reported, and every `.anchor` link's name is a key.
        var anchors: [String: CGPoint] = [:]
    }

    /// A link area on one page.
    struct Annotation: Equatable, Sendable {
        /// In points, from the top-left of the page's slice.
        var rect: CGRect
        var target: Target
    }

    /// A place a same-document link can land, on one page.
    struct Destination: Equatable, Sendable {
        var name: String
        /// In points, from the top-left of the page's slice.
        var point: CGPoint
    }

    /// The links belonging to one page, in that page's slice coordinates —
    /// the assembler adds the margins, exactly as it does for the slice itself.
    struct PageLinks: Equatable, Sendable {
        var annotations: [Annotation] = []
        var destinations: [Destination] = []

        var isEmpty: Bool { annotations.isEmpty && destinations.isEmpty }
    }

    // MARK: - Layout

    /// Distributes measured links over `pages`.
    ///
    /// Each link rect is clipped to every page window it overlaps. Page breaks
    /// fall between lines, so a line's rect normally lands whole on one page;
    /// clipping matters for the hard cut `PDFPaginator` makes through content
    /// taller than a page, where the half of a link on each side of the cut
    /// stays clickable on its own page.
    ///
    /// A destination goes on the page whose window contains the target's top.
    /// Pages are contiguous, so every in-range point has exactly one; a target
    /// at or past the very end (an empty element closing the document) goes on
    /// the last page rather than nowhere.
    ///
    /// - Returns: one entry per page, in page order.
    static func layout(_ measured: Measured,
                       pages: [PDFPaginator.Page],
                       contentWidth: Double) -> [PageLinks] {
        guard !pages.isEmpty else { return [] }
        var result = Array(repeating: PageLinks(), count: pages.count)

        for link in measured.links {
            for rect in link.rects {
                for (index, page) in pages.enumerated() {
                    let window = CGRect(x: 0, y: page.offset,
                                        width: contentWidth, height: page.height)
                    let clipped = rect.intersection(window)
                    guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { continue }
                    result[index].annotations.append(
                        Annotation(rect: clipped.offsetBy(dx: 0, dy: -page.offset),
                                   target: link.target))
                }
            }
        }

        // Sorted so the output is deterministic; dictionary order is not.
        for (name, point) in measured.anchors.sorted(by: { $0.key < $1.key }) {
            let index = pages.firstIndex { point.y < $0.end } ?? pages.count - 1
            let page = pages[index]
            let x = min(max(point.x, 0), contentWidth)
            let y = min(max(point.y - page.offset, 0), page.height)
            result[index].destinations.append(Destination(name: name,
                                                          point: CGPoint(x: x, y: y)))
        }

        return result
    }

    // MARK: - Measurement

    /// URL schemes that are never written as links.
    ///
    /// - `file`: a path on the author's own disk means nothing to whoever reads
    ///   the PDF. This is also where a relative link (`chapter-2.md`) ends up
    ///   once the renderer is given the input's directory as its base URL.
    /// - `about`, `applewebdata`: what a relative link resolves against when
    ///   there is no base URL at all — WebKit's placeholder, not a destination.
    /// - `javascript`, `data`, `blob`: page-scoped, with nothing to go to once
    ///   the page is gone.
    static let excludedSchemes: Set<String> = [
        "file", "about", "applewebdata", "javascript", "data", "blob"
    ]

    /// Whether `url` is worth an annotation. Anything with a scheme not in
    /// `excludedSchemes` is — including app schemes a writer might link to,
    /// which an allow-list would have to anticipate.
    static func isLinkable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty else { return false }
        return !excludedSchemes.contains(scheme)
    }

    /// Reads the link script's output.
    ///
    /// Tolerant by construction, like `PDFPaginator.breaks(fromMeasurement:)`:
    /// anything malformed is dropped rather than failing the export. A link
    /// that cannot be written is dropped too — an unlinkable scheme, or a
    /// fragment naming an element the script did not report — since a dead
    /// annotation is no better than plain text.
    ///
    /// - Parameter scale: converts the script's CSS pixels into points. The
    ///   renderer passes `cssPointScale`; tests measuring raw layout pass 1.
    static func measured(from raw: Any?, scale: Double = 1) -> Measured {
        guard let dictionary = raw as? [String: Any] else { return Measured() }

        var anchors: [String: CGPoint] = [:]
        for (name, value) in (dictionary["anchors"] as? [String: Any]) ?? [:] {
            guard let entry = value as? [String: Any],
                  let x = entry["x"] as? Double, x.isFinite,
                  let y = entry["y"] as? Double, y.isFinite else { continue }
            anchors[name] = CGPoint(x: x * scale, y: y * scale)
        }

        var links: [Link] = []
        for entry in (dictionary["links"] as? [[String: Any]]) ?? [] {
            let target: Target
            if let name = entry["anchor"] as? String {
                guard anchors[name] != nil else { continue }
                target = .anchor(name)
            } else if let href = entry["url"] as? String,
                      let url = URL(string: href), isLinkable(url) {
                target = .url(url)
            } else {
                continue
            }

            let rects = ((entry["rects"] as? [[String: Any]]) ?? []).compactMap { rect -> CGRect? in
                guard let x = rect["x"] as? Double, x.isFinite,
                      let y = rect["y"] as? Double, y.isFinite,
                      let width = rect["width"] as? Double, width.isFinite, width > 0,
                      let height = rect["height"] as? Double, height.isFinite, height > 0
                else { return nil }
                return CGRect(x: x * scale, y: y * scale,
                              width: width * scale, height: height * scale)
            }
            guard !rects.isEmpty else { continue }
            links.append(Link(target: target, rects: rects))
        }

        // An anchor nothing survived to point at would be a destination with no
        // way in; keep the invariant that every anchor is referenced.
        let referenced = Set(links.compactMap { link -> String? in
            if case .anchor(let name) = link.target { return name }
            return nil
        })
        return Measured(links: links, anchors: anchors.filter { referenced.contains($0.key) })
    }

    /// JavaScript that reports every link's line boxes and every same-document
    /// target's position, in CSS pixels from the top-left of the document.
    ///
    /// A same-document link is one whose *authored* `href` starts with `#`. The
    /// resolved `a.href` is no help there: in a string-loaded page it is
    /// relative to a placeholder base, and would read as an external URL.
    /// Everything else reports the resolved `a.href`, and Swift decides whether
    /// its scheme is worth a link.
    ///
    /// Fragments are percent-decoded before lookup, as a browser does, so a
    /// heading id with non-ASCII characters is still found. An `id` wins over
    /// an `<a name>`, again as in a browser.
    ///
    /// `getClientRects()` on the anchor element gives one box per line it
    /// spans, which is the clickable shape a wrapped link should have.
    static let measurementScript = """
    (function () {
        var scrollX = window.scrollX || 0;
        var scrollY = window.scrollY || 0;

        function lineRects(el) {
            var rects = el.getClientRects();
            var result = [];
            for (var i = 0; i < rects.length; i++) {
                var r = rects[i];
                if (r.width <= 0 || r.height <= 0) { continue; }
                result.push({ x: r.left + scrollX, y: r.top + scrollY,
                              width: r.width, height: r.height });
            }
            return result;
        }

        function findTarget(fragment) {
            if (!fragment) { return null; }
            var name = fragment;
            try { name = decodeURIComponent(fragment); } catch (e) {}
            var el = document.getElementById(name);
            if (!el) {
                var named = document.getElementsByName(name);
                for (var i = 0; i < named.length; i++) {
                    if (named[i].tagName.toUpperCase() === 'A') { el = named[i]; break; }
                }
            }
            return el ? { name: name, element: el } : null;
        }

        var links = [];
        // A plain object would find `constructor` or `__proto__` as ids.
        var anchors = Object.create(null);
        var found = document.querySelectorAll('a[href]');

        for (var i = 0; i < found.length; i++) {
            var a = found[i];
            if (getComputedStyle(a).visibility === 'hidden') { continue; }
            var rects = lineRects(a);
            if (rects.length === 0) { continue; }

            var href = a.getAttribute('href') || '';
            if (href.charAt(0) === '#') {
                var target = findTarget(href.substring(1));
                if (!target) { continue; }
                if (!(target.name in anchors)) {
                    // A `display: none` target has no box to scroll to.
                    if (target.element.getClientRects().length === 0) { continue; }
                    var box = target.element.getBoundingClientRect();
                    anchors[target.name] = { x: box.left + scrollX, y: box.top + scrollY };
                }
                links.push({ anchor: target.name, rects: rects });
            } else {
                links.push({ url: a.href, rects: rects });
            }
        }

        var anchorList = {};
        for (var key in anchors) { anchorList[key] = anchors[key]; }
        return { links: links, anchors: anchorList };
    })();
    """
}

#endif
