//
//  WebKitPDFRenderer.swift
//  MarkdownScribe
//

#if canImport(WebKit)

import Foundation
import WebKit

/// Something that went wrong turning HTML into PDF bytes.
public enum PDFRenderError: Error, CustomStringConvertible, Sendable {

    /// WebKit failed to load the HTML (provisional or committed navigation).
    case loadFailed(String)
    /// WebKit's PDF creation reported an error, or produced no data.
    case pdfCreationFailed(String)
    /// The render did not complete within the allotted time.
    ///
    /// This is also where a main-thread deadlock would surface, if the run-loop
    /// spin below ever failed to make progress — there is no separate
    /// "would deadlock" case because the spin resolves that situation rather
    /// than refusing it.
    case timedOut(seconds: Double)

    public var description: String {
        switch self {
        case .loadFailed(let reason):
            "Could not load the HTML for PDF rendering: \(reason)"
        case .pdfCreationFailed(let reason):
            "Could not create the PDF: \(reason)"
        case .timedOut(let seconds):
            "PDF rendering did not finish within \(PDFPageSetup.format(seconds))s."
        }
    }
}

/// Paginates complete standalone HTML into PDF bytes using WebKit.
///
/// ## Two entry points
///
/// - **`renderPDF(...) async`** — preferred for apps. Suspends rather than
///   blocking, so it occupies no thread while WebKit works, and honors task
///   cancellation between pages. Safe to call from any actor, including
///   `@MainActor`: it hops to the main actor for the WebKit work and awaits a
///   continuation, so there is no thread to deadlock.
/// - **`renderPDF(...) throws`** — the original synchronous form, kept for
///   callers that have no async context. `mdscribe` is the real one: a
///   command-line tool whose `main` cannot await.
///
/// The synchronous form is *not* deprecated and its behavior is unchanged; it
/// is simply the wrong shape for an app, because it must block a thread for the
/// duration of the render.
///
/// ## Threading of the synchronous form
///
/// - **Called off the main thread** (the natural case for a GUI app): the work
///   is dispatched to the main queue and the calling thread waits on a
///   semaphore. This requires the process's main run loop to already be
///   running, which is true in any app. Note this blocks the calling thread —
///   on a Swift-concurrency cooperative thread, that is exactly what the async
///   form exists to avoid.
/// - **Called on the main thread** (the natural case for a command-line tool,
///   whose main run loop is *not* running): blocking would deadlock, so the
///   work is scheduled and the main run loop is spun in place until it
///   completes. This is also what gives WebKit the live run loop it needs in a
///   CLI process.
public struct WebKitPDFRenderer: Sendable {

    /// How long to wait before giving up on a single render.
    public var timeout: Double

    public init(timeout: Double = 30) {
        self.timeout = timeout
    }

    /// The web view's `pageZoom`, and the reason paged output is set at the
    /// size the author actually asked for.
    ///
    /// Three facts, all measured (see `pdf-webkit-findings.md` §10):
    ///
    /// 1. CSS defines `1pt = 96/72 px`, so `font-size: 11pt` computes to
    ///    14.667 **CSS px** — that ratio is fixed and not ours to change.
    /// 2. `WKPDFConfiguration.rect` is in **view points**, and `createPDF`
    ///    emits exactly one PDF point per view point.
    /// 3. `pageZoom` is the CSS-px-to-view-point ratio.
    ///
    /// Left at zoom 1, a CSS pixel *is* a view point, so an 11pt body landed on
    /// paper as 14.667pt — every export 4/3 too large, and every absolute
    /// length in a template with it. At 72/96 the chain closes: one CSS point
    /// becomes one PDF point, `1px` becomes the 1/96in CSS says it is, and
    /// images are set at the same size a browser would show them.
    ///
    /// The frame stays in view points, so page geometry is untouched: a 468pt
    /// column is still 6.5in of paper, it simply now holds 624 CSS px of
    /// layout instead of 468.
    ///
    /// The one thing this *does* shift is the measurement script, which reports
    /// CSS pixels — hence the conversion in `paginateAndRender`.
    static let cssPointScale = 72.0 / 96.0

    /// Renders `html` to PDF at `pageSetup`'s geometry and `style`'s typography.
    ///
    /// Two style blocks are injected at opposite ends of the head — see
    /// `preparingHead(of:pageSetup:documentInfo:style:)` for why. `documentInfo`'s
    /// author/subject/keywords are injected as `<meta>` tags in the same pass.
    ///
    /// - Parameter baseURL: the input file's directory. Note that WebKit grants
    ///   string-loaded content no file access regardless, so local images must
    ///   already be embedded as `data:` URIs (`ImageInliner`) — this only
    ///   affects things WebKit resolves without reading, such as anchors.
    public func renderPDF(html: String,
                          pageSetup: PDFPageSetup,
                          documentInfo: PDFDocumentInfo = PDFDocumentInfo(),
                          style: PDFStyle = PDFStyle(),
                          furniture: PDFPageFurniture = .standard,
                          baseURL: URL? = nil) throws -> Data {
        let prepared = Self.preparingHead(of: html,
                                          pageSetup: pageSetup,
                                          documentInfo: documentInfo,
                                          style: style)
        let outcome = Outcome()

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                Self.start(html: prepared, pageSetup: pageSetup,
                           documentInfo: documentInfo, furniture: furniture,
                           baseURL: baseURL, outcome: outcome)
            }
            let deadline = Date().addingTimeInterval(timeout)
            while outcome.result == nil {
                guard Date() < deadline else { throw PDFRenderError.timedOut(seconds: timeout) }
                // Spinning the main run loop services both WebKit and the
                // main-actor work we just scheduled.
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }
        } else {
            let semaphore = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Self.start(html: prepared, pageSetup: pageSetup,
                               documentInfo: documentInfo, furniture: furniture,
                               baseURL: baseURL, outcome: outcome) {
                        semaphore.signal()
                    }
                }
            }
            guard semaphore.wait(timeout: .now() + timeout) == .success else {
                throw PDFRenderError.timedOut(seconds: timeout)
            }
        }

        guard let result = outcome.result else {
            throw PDFRenderError.timedOut(seconds: timeout)
        }
        return try result.get()
    }

    // MARK: - Async entry point

    /// Renders `html` to PDF, suspending rather than blocking.
    ///
    /// Identical output to the synchronous form — same injection, same
    /// pagination, same assembly — but it holds no thread while WebKit works
    /// and it is cancellable. A cancelled task stops the render at the next
    /// page boundary and throws `CancellationError`; pages already rendered are
    /// discarded rather than assembled into a truncated document.
    ///
    /// - Parameter baseURL: the input file's directory. Note that WebKit grants
    ///   string-loaded content no file access regardless, so local images must
    ///   already be embedded as `data:` URIs (`ImageInliner`) — this only
    ///   affects things WebKit resolves without reading, such as anchors.
    public func renderPDF(html: String,
                          pageSetup: PDFPageSetup,
                          documentInfo: PDFDocumentInfo = PDFDocumentInfo(),
                          style: PDFStyle = PDFStyle(),
                          furniture: PDFPageFurniture = .standard,
                          baseURL: URL? = nil) async throws -> Data {
        let prepared = Self.preparingHead(of: html,
                                          pageSetup: pageSetup,
                                          documentInfo: documentInfo,
                                          style: style)
        let handle = SessionHandle()
        let timeout = self.timeout

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Task { @MainActor in
                    // The task may have been cancelled between the handler being
                    // installed and this hop landing; starting a web view then
                    // would leak a render nobody is waiting for.
                    guard !handle.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let session = PDFSession(pageSetup: pageSetup,
                                             documentInfo: documentInfo,
                                             furniture: furniture)
                    handle.adopt(session)
                    Self.sessions.insert(session)
                    // The synchronous form enforces its deadline in the waiting
                    // loop; with nothing waiting, the session has to enforce its
                    // own or a stuck load would hang the caller forever.
                    session.startTimeout(timeout)
                    session.load(html: prepared, baseURL: baseURL) { result in
                        Self.sessions.remove(session)
                        continuation.resume(with: result)
                    }
                }
            }
        } onCancel: {
            handle.cancel()
        }
    }

    // MARK: - Driving WebKit

    /// Live sessions, kept alive for the duration of their render (a
    /// `WKWebView` and its navigation delegate are otherwise unowned here).
    @MainActor private static var sessions: Set<PDFSession> = []

    @MainActor
    private static func start(html: String,
                              pageSetup: PDFPageSetup,
                              documentInfo: PDFDocumentInfo,
                              furniture: PDFPageFurniture,
                              baseURL: URL?,
                              outcome: Outcome,
                              completion: (@Sendable () -> Void)? = nil) {
        let session = PDFSession(pageSetup: pageSetup, documentInfo: documentInfo,
                                 furniture: furniture)
        sessions.insert(session)
        session.load(html: html, baseURL: baseURL) { result in
            sessions.remove(session)
            outcome.finish(result)
            completion?()
        }
    }

    // MARK: - Head injection

    /// Inserts our two style blocks into the document head, at opposite ends,
    /// because they want opposite cascade outcomes:
    ///
    /// - **First in the head:** the default print stylesheet, wrapped in the
    ///   `markdownscribe.base` cascade layer. Layered rules lose to unlayered
    ///   ones regardless of source order, so a caller's template overrides our
    ///   typography with ordinary CSS. Being first also means a template that
    ///   *does* care can reference the layer by name.
    /// - **Last in the head:** page geometry and the margin reset, unlayered.
    ///   These must win — they are not opinions, they are what makes the
    ///   slicing arithmetic correct.
    ///
    /// Document-info metas ride along with the geometry block.
    static func preparingHead(of html: String,
                              pageSetup: PDFPageSetup,
                              documentInfo: PDFDocumentInfo,
                              style: PDFStyle) -> String {
        var geometry = documentInfo.metaTags()
        if !geometry.isEmpty { geometry += "\n" }
        // Zero the UA's default `body { margin: 8px }`. Page margins are
        // imposed at assembly time from `PDFPageSetup`, and the web view is
        // already sized to the content width — leaving the body margin in
        // would inset the text a second time and narrow the column. Padding is
        // deliberately left alone: a template may use it for backgrounds.
        geometry += """
        <style>
        html, body { margin: 0; }
        \(pageSetup.pageCSS())
        </style>

        """

        var result = insertingBeforeHeadClose(geometry, into: html)
        if let base = style.baseStyleBlock() {
            result = insertingAfterHeadOpen(base, into: result)
        }
        return result
    }

    /// Places `block` at the very end of the head, falling back the same way
    /// `HTMLDocument` does when there is no head to speak of.
    private static func insertingBeforeHeadClose(_ block: String, into html: String) -> String {
        if let headClose = html.range(of: "</head>", options: [.caseInsensitive]) {
            return html.replacingCharacters(in: headClose.lowerBound..<headClose.lowerBound,
                                            with: block)
        }
        if let bodyOpen = html.range(of: "<body\\b[^>]*>",
                                     options: [.regularExpression, .caseInsensitive]) {
            return html.replacingCharacters(in: bodyOpen.upperBound..<bodyOpen.upperBound,
                                            with: "\n" + block)
        }
        return block + html
    }

    /// Places `block` immediately after the opening `<head>`, so it precedes
    /// every style the template contributes. With no head, it goes to the very
    /// front of the document — still ahead of everything, which is the point.
    private static func insertingAfterHeadOpen(_ block: String, into html: String) -> String {
        if let headOpen = html.range(of: "<head\\b[^>]*>",
                                     options: [.regularExpression, .caseInsensitive]) {
            return html.replacingCharacters(in: headOpen.upperBound..<headOpen.upperBound,
                                            with: "\n" + block)
        }
        return block + html
    }
}

// MARK: - Session

/// One web view + navigation delegate, alive for a single render.
@MainActor
private final class PDFSession: NSObject, WKNavigationDelegate {

    private let webView: WKWebView
    private let pageSetup: PDFPageSetup
    private let documentInfo: PDFDocumentInfo
    private let furniture: PDFPageFurniture
    private var completion: ((Result<Data, Error>) -> Void)?

    /// Set when the awaiting task was cancelled. Checked between page slices,
    /// which is the only safe place to stop: a `createPDF` already in flight
    /// will still call back, and `finish` ignores it because the completion has
    /// been cleared.
    private var isCancelled = false

    /// Deadline enforcement for the async path. The synchronous path enforces
    /// its own deadline in the waiting loop, so it never sets this.
    private var timeoutWork: DispatchWorkItem?

    init(pageSetup: PDFPageSetup, documentInfo: PDFDocumentInfo,
         furniture: PDFPageFurniture) {
        self.pageSetup = pageSetup
        self.documentInfo = documentInfo
        self.furniture = furniture
        let configuration = WKWebViewConfiguration()
        // Lay out at the *content* width, not the page width: the margins are
        // imposed at assembly time, so as far as CSS is concerned the viewport
        // is the text column. (WebKit ignores `@page`, so margins cannot come
        // from there — see pdf-webkit-findings.md §2.)
        //
        // This is in view points, which is also what `createPDF` emits — so the
        // frame *is* the content box on paper, whatever the zoom.
        let frame = CGRect(x: 0, y: 0,
                           width: pageSetup.contentWidthPt,
                           height: pageSetup.contentHeightPt)
        webView = WKWebView(frame: frame, configuration: configuration)
        super.init()
        // Makes one CSS point one PDF point. See `cssPointScale`.
        webView.pageZoom = WebKitPDFRenderer.cssPointScale
        webView.navigationDelegate = self
    }

    func load(html: String, baseURL: URL?, completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    /// Stops the render at the next page boundary.
    func cancel() {
        isCancelled = true
        finish(.failure(CancellationError()))
    }

    /// Fails the render if it has not finished within `seconds`. Used only by
    /// the async entry point, where nothing else is watching a clock.
    func startTimeout(_ seconds: Double) {
        let work = DispatchWorkItem { [weak self] in
            self?.finish(.failure(PDFRenderError.timedOut(seconds: seconds)))
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Let fonts and final layout settle before measuring — measuring too
        // early yields line positions that the final layout then moves.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.paginateAndRender()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                 withError error: Error) {
        finish(.failure(PDFRenderError.loadFailed(error.localizedDescription)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        finish(.failure(PDFRenderError.loadFailed(error.localizedDescription)))
    }

    /// Measures the laid-out document, decides the page breaks, measures the
    /// links against those pages, then renders one slice per page.
    ///
    /// `WKPDFConfiguration.rect` is the *only* geometry control WebKit offers
    /// (the class has exactly two properties), and leaving it at its default
    /// null rect is what yields a single document-tall page. Setting it per
    /// page-sized window is what produces real pages.
    private func paginateAndRender() {
        webView.evaluateJavaScript(PDFPaginator.measurementScript) { [weak self] value, error in
            guard let self else { return }
            if let error {
                finish(.failure(PDFRenderError.pdfCreationFailed(
                    "Could not measure the document: \(error.localizedDescription)")))
                return
            }
            guard let measurement = value as? [String: Any],
                  let height = measurement["height"] as? Double else {
                finish(.failure(PDFRenderError.pdfCreationFailed(
                    "The document measurement was not readable.")))
                return
            }
            // The script measures in CSS pixels; the paginator, the page
            // budget, and `rect` are all in view points. `cssPointScale` is the
            // ratio, so converting here keeps every downstream number in the
            // one unit that reaches the paper.
            let scale = WebKitPDFRenderer.cssPointScale
            let pages = PDFPaginator.paginate(
                contentHeight: height * scale,
                pageContentHeight: pageSetup.contentHeightPt,
                breaks: PDFPaginator.breaks(fromMeasurement: measurement["breaks"],
                                            scale: scale))
            guard !pages.isEmpty else {
                finish(.failure(PDFRenderError.pdfCreationFailed("The document is empty.")))
                return
            }
            measureLinks(scale: scale, pages: pages)
        }
    }

    /// Measures the document's links against the pages just chosen, then
    /// starts rendering.
    ///
    /// A failure here does not fail the export: links are an enhancement to a
    /// document that is otherwise complete, so a script error yields a PDF
    /// without them rather than no PDF at all. `PDFLinks.measured` is tolerant
    /// of a missing result for the same reason.
    private func measureLinks(scale: Double, pages: [PDFPaginator.Page]) {
        webView.evaluateJavaScript(PDFLinks.measurementScript) { [weak self] value, _ in
            guard let self else { return }
            let links = PDFLinks.layout(PDFLinks.measured(from: value, scale: scale),
                                        pages: pages,
                                        contentWidth: pageSetup.contentWidthPt)
            renderSlice(at: 0, of: pages, links: links, into: [])
        }
    }

    /// Renders page `index`, then recurses. Sequential rather than concurrent:
    /// these all share one web view, and `rect` is read at call time.
    private func renderSlice(at index: Int, of pages: [PDFPaginator.Page],
                             links: [PDFLinks.PageLinks], into slices: [Data]) {
        guard index < pages.count else {
            do {
                finish(.success(try PDFAssembler.assemble(slices: slices,
                                                          pageSetup: pageSetup,
                                                          documentInfo: documentInfo,
                                                          furniture: furniture,
                                                          links: links)))
            } catch {
                finish(.failure(error))
            }
            return
        }

        guard !isCancelled else { return }

        let page = pages[index]
        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(x: 0, y: page.offset,
                                    width: pageSetup.contentWidthPt,
                                    height: page.height)
        webView.createPDF(configuration: configuration) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let data) where !data.isEmpty:
                renderSlice(at: index + 1, of: pages, links: links, into: slices + [data])
            case .success:
                finish(.failure(PDFRenderError.pdfCreationFailed(
                    "WebKit returned no data for page \(index + 1).")))
            case .failure(let error):
                finish(.failure(PDFRenderError.pdfCreationFailed(
                    "Page \(index + 1): \(error.localizedDescription)")))
            }
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        guard let completion else { return }  // Only the first outcome counts.
        self.completion = nil
        timeoutWork?.cancel()
        timeoutWork = nil
        webView.navigationDelegate = nil
        webView.stopLoading()
        completion(result)
    }
}

// MARK: - Cancellation

/// Bridges `withTaskCancellationHandler` to the main-actor session.
///
/// The cancellation handler can run on any thread, at any time — including
/// before the session exists — so it cannot touch the session directly. This
/// records the intent under a lock and forwards it to the session once there is
/// one, which also closes the window where a cancel lands between installing
/// the handler and the main-actor hop starting the render.
private final class SessionHandle: @unchecked Sendable {

    private let lock = NSLock()
    private var session: PDFSession?
    private var cancelled = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    @MainActor
    func adopt(_ session: PDFSession) {
        let alreadyCancelled = lock.withLock { () -> Bool in
            self.session = session
            return cancelled
        }
        if alreadyCancelled { session.cancel() }
    }

    func cancel() {
        let session = lock.withLock { () -> PDFSession? in
            cancelled = true
            return self.session
        }
        guard let session else { return }
        Task { @MainActor in session.cancel() }
    }
}

// MARK: - Cross-thread result box

/// Carries the render's outcome from the main actor back to the waiting
/// caller. Written once on the main actor, polled from the waiting thread.
private final class Outcome: @unchecked Sendable {

    private let lock = NSLock()
    private var storage: Result<Data, Error>?

    var result: Result<Data, Error>? {
        lock.withLock { storage }
    }

    func finish(_ result: Result<Data, Error>) {
        lock.withLock { if storage == nil { storage = result } }
    }
}

#endif
