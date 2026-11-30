//
//  MeasurementHarness.swift
//  MarkdownScribe
//
//  Runs `PDFPaginator.measurementScript` against real laid-out HTML and hands
//  back what it reported.
//
//  The pure paginator suites cover the *scoring* of break candidates; nothing
//  covered which candidates the browser actually offers. That is the half of
//  the engine written in JavaScript, and it can only be exercised by putting
//  content in front of WebKit and asking.
//

#if canImport(WebKit)

import Foundation
import WebKit
@testable import MarkdownScribe

/// One measurement of a laid-out document, in CSS pixels as the script reports
/// them (no `cssPointScale` conversion — this is the raw JS result).
struct Measurement {
    let height: Double
    let breaks: [PDFPaginator.Break]
    /// Document-relative top/bottom of the element named by `probeSelector`,
    /// when one was requested and matched.
    let probe: (top: Double, bottom: Double)?

    /// The break offsets falling strictly inside the probed element — the ones
    /// that would cut through it. Boundary-tolerant by half a pixel so the
    /// element's own legal trailing-edge break is never counted.
    var offsetsInsideProbe: [Double] {
        guard let probe else { return [] }
        return breaks.map(\.offset)
            .filter { $0 > probe.top + 0.5 && $0 < probe.bottom - 0.5 }
    }
}

enum MeasurementHarness {

    enum HarnessError: Error { case timedOut, badResult(String) }

    /// Loads `html` at `width` points, then evaluates the measurement script.
    ///
    /// Synchronous and run-loop-spinning, matching the shape the CLI path uses:
    /// swift-testing runs these off the main thread, but WebKit needs a live
    /// main run loop either way, and spinning here keeps the helper usable from
    /// either context.
    /// - Parameter probeSelector: an optional CSS selector whose bounding box is
    ///   reported alongside the breaks, so a test can ask "did anything land
    ///   inside *this*".
    static func measure(html: String,
                        width: Double = 468,
                        probeSelector: String? = nil,
                        timeout: Double = 15) throws -> Measurement {
        let box = ResultBox()
        DispatchQueue.main.async {
            let session = Probe(width: width, probeSelector: probeSelector, box: box)
            box.probe = session
            session.start(html: html)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while box.result == nil && Date() < deadline {
            if Thread.isMainThread {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            } else {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }

        guard let result = box.result else { throw HarnessError.timedOut }
        return try result.get()
    }

    /// Shared mutable state between the caller's wait loop and the main-queue
    /// probe. Guarded by a lock: the probe writes from the main thread while a
    /// test thread polls.
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _result: Result<Measurement, Error>?
        /// Retains the probe (and so its web view) for the duration.
        var probe: AnyObject?

        var result: Result<Measurement, Error>? {
            get { lock.withLock { _result } }
            set { lock.withLock { _result = newValue } }
        }
    }

    private final class Probe: NSObject, WKNavigationDelegate {
        private let webView: WKWebView
        private let probeSelector: String?
        private let box: ResultBox

        init(width: Double, probeSelector: String?, box: ResultBox) {
            self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 600))
            self.probeSelector = probeSelector
            self.box = box
            super.init()
            webView.pageZoom = WebKitPDFRenderer.cssPointScale
            webView.navigationDelegate = self
        }

        func start(html: String) {
            webView.loadHTMLString(html, baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // The same settle delay the renderer uses; measuring earlier yields
            // line positions that final layout then moves.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
                webView.evaluateJavaScript(PDFPaginator.measurementScript) { value, error in
                    if let error {
                        self.box.result = .failure(error)
                        return
                    }
                    guard let raw = value as? [String: Any],
                          let height = raw["height"] as? Double else {
                        self.box.result = .failure(
                            HarnessError.badResult("measurement was not readable"))
                        return
                    }
                    let breaks = PDFPaginator.breaks(fromMeasurement: raw["breaks"])
                    self.measureProbe { probe in
                        self.box.result = .success(
                            Measurement(height: height, breaks: breaks, probe: probe))
                    }
                }
            }
        }

        /// Second pass for the probed element's box, in the same document
        /// coordinates the measurement script reports (`scrollY`-adjusted).
        private func measureProbe(_ completion: @escaping ((top: Double, bottom: Double)?) -> Void) {
            guard let probeSelector else {
                completion(nil)
                return
            }
            let script = """
            (function () {
                var el = document.querySelector('\(probeSelector)');
                if (!el) { return null; }
                var box = el.getBoundingClientRect();
                var offset = window.scrollY || 0;
                return { top: box.top + offset, bottom: box.bottom + offset };
            })()
            """
            webView.evaluateJavaScript(script) { value, _ in
                guard let raw = value as? [String: Any],
                      let top = raw["top"] as? Double,
                      let bottom = raw["bottom"] as? Double else {
                    completion(nil)
                    return
                }
                completion((top: top, bottom: bottom))
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            box.result = .failure(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            box.result = .failure(error)
        }
    }

    // MARK: - Links

    /// Loads `html` at `width` points and runs `PDFLinks.measurementScript`,
    /// returning its report read at a scale of 1 — CSS pixels, as laid out.
    static func measureLinks(html: String,
                             width: Double = 468,
                             timeout: Double = 15) throws -> PDFLinks.Measured {
        let box = LinkResultBox()
        DispatchQueue.main.async {
            let probe = LinkProbe(width: width, box: box)
            box.probe = probe
            probe.start(html: html)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while box.result == nil && Date() < deadline {
            if Thread.isMainThread {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            } else {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }

        guard let result = box.result else { throw HarnessError.timedOut }
        return try result.get()
    }

    private final class LinkResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _result: Result<PDFLinks.Measured, Error>?
        var probe: AnyObject?

        var result: Result<PDFLinks.Measured, Error>? {
            get { lock.withLock { _result } }
            set { lock.withLock { _result = newValue } }
        }
    }

    private final class LinkProbe: NSObject, WKNavigationDelegate {
        private let webView: WKWebView
        private let box: LinkResultBox

        init(width: Double, box: LinkResultBox) {
            self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 600))
            self.box = box
            super.init()
            webView.pageZoom = WebKitPDFRenderer.cssPointScale
            webView.navigationDelegate = self
        }

        func start(html: String) {
            webView.loadHTMLString(html, baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
                webView.evaluateJavaScript(PDFLinks.measurementScript) { value, error in
                    if let error {
                        self.box.result = .failure(error)
                        return
                    }
                    guard value is [String: Any] else {
                        self.box.result = .failure(
                            HarnessError.badResult("link measurement was not readable"))
                        return
                    }
                    self.box.result = .success(PDFLinks.measured(from: value))
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            box.result = .failure(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            box.result = .failure(error)
        }
    }

    // MARK: - Content helpers

    /// A page whose only interesting content is `body`, laid out with no
    /// stylesheet, so a measurement reflects the markup and nothing else.
    static func page(_ body: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">\
        <style>html, body { margin: 0; padding: 0; }</style></head>\
        <body>\(body)</body></html>
        """
    }

    /// `<math>` deep enough to be tall — nested fractions, `depth` levels.
    static func nestedFraction(depth: Int) -> String {
        func frac(_ n: Int) -> String {
            guard n > 0 else { return "<mi>x</mi>" }
            return "<mfrac><mrow><mi>a</mi><mo>+</mo>\(frac(n - 1))</mrow>"
                 + "<mrow><mi>b</mi><mo>+</mo>\(frac(n - 1))</mrow></mfrac>"
        }
        return "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\">"
             + frac(depth) + "</math>"
    }
}

#endif
