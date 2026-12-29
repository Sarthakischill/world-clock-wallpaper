import AppKit
import JavaScriptCore
import WebKit

/// One web view showing index.html, plus everything the page is told by the host.
@MainActor final class Page: NSObject, WKNavigationDelegate {
    let view: WKWebView
    /// Called after each load with the cities.js error, if there was one.
    var onLoad: ((String?) -> Void)?
    /// Called when a load fails. If nil, the page retries by itself with backoff.
    var onFailure: ((String) -> Void)?

    private let root: URL
    private let address: URL
    private let cities: () -> String?
    private let extraScripts: [String]
    private(set) var host: HostInfo
    private(set) var paused = false
    private var loaded = false
    var isLoaded: Bool { loaded }
    private var pointer: CGPoint?
    private var pointing = false
    private var hostAtLoad: HostInfo?
    private var failures = 0
    private var lastFailure = Date.distantPast
    private var retry: Task<Void, Never>?

    init(root: URL, query: [URLQueryItem] = [], host: HostInfo, extraScripts: [String] = [],
         cities: @escaping () -> String?) {
        self.root = root.resolvingSymlinksInPath()
        self.host = host
        self.cities = cities
        self.extraScripts = extraScripts
        let index = self.root.appendingPathComponent("index.html")
        address = query.isEmpty ? index : index.appending(queryItems: query)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.suppressesIncrementalRendering = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.inactiveSchedulingPolicy = .none
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: host.screen.w, height: host.screen.h), configuration: config)
        super.init()
        view.navigationDelegate = self
        view.isInspectable = false
        view.allowsLinkPreview = false
        view.allowsMagnification = false
        view.allowsBackForwardNavigationGestures = false
        view.underPageBackgroundColor = webBackground
        // Without this WebKit fills the view with white until the first paint.
        if view.responds(to: Selector(("_setDrawsBackground:"))) {
            view.setValue(false, forKey: "drawsBackground")
        }
    }

    func load() {
        retry?.cancel()
        loaded = false
        pointer = nil
        pointing = false
        hostAtLoad = host
        let scripts = view.configuration.userContentController
        scripts.removeAllUserScripts()
        for source in extraScripts + [hostScript, citiesScript].compactMap({ $0 }) {
            scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        view.loadFileURL(address, allowingReadAccessTo: root)
    }

    func close() {
        retry?.cancel()
        view.navigationDelegate = nil
        view.stopLoading()
        view.removeFromSuperview()
    }

    // MARK: Telling the page things

    func update(host new: HostInfo) {
        guard new != host else { return }
        host = new
        if loaded { sendHost() }
    }

    func setPaused(_ value: Bool) {
        guard value != paused else { return }
        paused = value
        log(value ? "paused" : "resumed")
        if loaded { sendPaused() }
    }

    /// The system clock jumped.
    func refresh() {
        guard loaded, !paused else { return }
        run("var a = window.WC_APP; if (a) { if (a.refresh) a.refresh(); else if (a.resume) a.resume(); }")
    }

    /// Where the pointer is on this display in CSS pixels, or nil when it is not over the bare desktop.
    /// One message at a time: moves that arrive while the page is busy collapse into the latest one.
    func point(_ location: CGPoint?) {
        guard loaded, !paused, location != pointer else { return }
        pointer = location
        guard !pointing else { return }
        pointing = true
        let sent = location
        let call = location.map { "\($0.x), \($0.y)" } ?? "null"
        view.evaluateJavaScript("window.WC_APP && WC_APP.pointer && WC_APP.pointer(\(call)); 0") { [weak self] _, _ in
            guard let self else { return }
            pointing = false
            if pointer != sent {
                let latest = pointer
                pointer = sent
                point(latest)
            }
        }
    }

    private func sendHost() {
        run("""
            var h = window.WC_HOST = \(host.json);
            if (window.WC_APP && WC_APP.host) WC_APP.host(h);
            """)
    }

    private func sendPaused() {
        run("""
            if (window.WC_APP && WC_APP.\(paused ? "pause" : "resume")) WC_APP.\(paused ? "pause" : "resume")();
            """)
    }

    private func run(_ body: String) {
        view.evaluateJavaScript("(function () { \(body) })(); 0") { _, error in
            if let error { log("page script failed: \(error)") }
        }
    }

    // MARK: Scripts that run before the page's own

    private var hostScript: String { "window.WC_HOST = \(host.json);" }

    /// The file is evaluated from a string, so a typo in it is caught instead of killing the script.
    private var citiesScript: String? {
        guard let source = cities() else { return nil }
        return """
            (function () {
              try {
                delete window.CITIES;
                (0, eval)(\(jsonLiteral(source)));
                if (!Array.isArray(window.CITIES)) throw new Error('window.CITIES is not a list');
                window.CITIES_NATIVE = window.CITIES;
              } catch (e) {
                window.CITIES_NATIVE_ERROR = true;
                window.CITIES_NATIVE_ERROR_MESSAGE = e && e.message || String(e);
              }
            })();
            """
    }

    /// WebKit reports the line of the eval call, not of the file, so ask JavaScriptCore instead.
    private func citiesErrorLine() -> Int? {
        guard let source = cities(), let context = JSContext() else { return nil }
        let script = JSStringCreateWithCFString(source as CFString)
        defer { JSStringRelease(script) }
        var exception: JSValueRef?
        if JSCheckScriptSyntax(context.jsGlobalContextRef, script, nil, 1, &exception) { return nil }
        return JSValue(jsValueRef: exception, in: context)?.objectForKeyedSubscript("line")?.toNumber()?.intValue
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        let inside = url.map {
            $0.isFileURL && $0.resolvingSymlinksInPath().path.hasPrefix(root.path + "/")
        } ?? false
        if !inside { complain("blocked navigation to \(url?.absoluteString ?? "nothing")") }
        decisionHandler(inside ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        if host != hostAtLoad { sendHost() }
        if paused { sendPaused() }
        view.evaluateJavaScript("window.CITIES_NATIVE_ERROR ? String(window.CITIES_NATIVE_ERROR_MESSAGE) : ''") {
            [weak self] result, _ in
            var message = result as? String ?? ""
            if !message.isEmpty, let line = self?.citiesErrorLine() { message += " (line \(line))" }
            log("page loaded, cities.js error: \(message.isEmpty ? "none" : message)")
            self?.onLoad?(message.isEmpty ? nil : message)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        recover("web content process ended")
    }

    private func failed(_ error: any Error) {
        // A newer load() or a blocked navigation is not a failure.
        let code = (error as NSError).code
        if code == NSURLErrorCancelled || code == 102 { return }
        recover(error.localizedDescription)
    }

    private func recover(_ reason: String) {
        loaded = false
        if let onFailure { return onFailure(reason) }
        if Date().timeIntervalSince(lastFailure) > 300 { failures = 0 }
        lastFailure = Date()
        let delay = min(pow(2, Double(failures)), 60)
        failures += 1
        log("\(reason); loading again in \(delay)s")
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.load() }
        }
    }
}
