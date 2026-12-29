import AppKit
import WebKit

struct SnapshotOptions {
    var output = URL(fileURLWithPath: "/dev/null")
    var width = 1512.0, height = 982.0, scale = 2.0
    var time: String?
    var hover: String?
    var insets = HostInfo.Insets()
    var cities: URL?
    var settle = 1.5
    var errors = false
}

/// Renders the page to a PNG in WebKit. The window it needs is never on any display.
@MainActor final class Snapshot: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
    private let root: URL
    private let options: SnapshotOptions
    private var page: Page?
    private var window: NSWindow?

    init(root: URL, options: SnapshotOptions) {
        self.root = root
        self.options = options
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = HostInfo(
            insets: options.insets,
            screen: .init(w: options.width, h: options.height, scale: options.scale))
        let page = Page(
            root: root,
            query: [("t", options.time), ("hover", options.hover)].compactMap { name, value in
                value.map { URLQueryItem(name: name, value: $0) }
            },
            host: host,
            extraScripts: [Snapshot.reporter]
        ) { [options] in options.cities.flatMap { CitiesFile.read($0) } }
        self.page = page
        page.view.configuration.userContentController.add(self, name: "report")
        // WebKit reduces errors in file:// scripts to "Script error." unless files count as one origin.
        // The wallpaper itself never sets this, so it stays an option.
        let preferences = page.view.configuration.preferences
        if options.errors, preferences.responds(to: Selector(("_setAllowFileAccessFromFileURLs:"))) {
            preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        }
        page.onFailure = { fail("Could not load the page: \($0)") }
        page.onLoad = { [weak self] citiesError in
            if let citiesError { complain("cities.js: \(citiesError)") }
            Task { await self?.capture() }
        }

        // Private, but the only way to get a chosen devicePixelRatio whatever displays are attached.
        let setScale = Selector(("_setOverrideDeviceScaleFactor:"))
        if page.view.responds(to: setScale) {
            page.view.setValue(options.scale, forKey: "overrideDeviceScaleFactor")
        } else {
            complain("This macOS cannot override the scale; using the display's own")
        }

        // Far outside every display. It has to be ordered in, or WebKit treats the page as hidden and
        // never runs requestAnimationFrame.
        let window = DesktopWindow(frame: NSRect(x: -60000, y: -60000, width: options.width, height: options.height))
        window.contentView = page.view
        if page.view.responds(to: Selector(("_setWindowOcclusionDetectionEnabled:"))) {
            page.view.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        }
        window.orderBack(nil)
        self.window = window
        page.load()

        Task {
            try? await Task.sleep(for: .seconds(30 + options.settle))
            fail("Timed out")
        }
    }

    private func capture() async {
        guard let view = page?.view else { return }
        _ = try? await view.callAsyncJavaScript("await document.fonts.ready; return 0", contentWorld: .page)
        try? await Task.sleep(for: .seconds(options.settle))
        let facts = try? await view.evaluateJavaScript("innerWidth + 'x' + innerHeight + ' @' + devicePixelRatio + ', ' + document.visibilityState")

        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        config.snapshotWidth = NSNumber(value: options.width)
        do {
            let image = try await view.takeSnapshot(configuration: config)
            guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let png = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
            else { fail("WebKit gave no picture") }
            try png.write(to: options.output)
            print("\(options.output.path): \(bitmap.width)x\(bitmap.height) px, page \(facts as? String ?? "?")")
            exit(0)
        } catch {
            fail("Snapshot failed: \(error.localizedDescription)")
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        complain("page: \(message.body)")
    }

    /// Sends page errors to stderr.
    private static let reporter = """
        (function () {
          var send = function (m) { window.webkit.messageHandlers.report.postMessage(String(m)); };
          addEventListener('error', function (e) {
            send(e.message ? 'error: ' + e.message + ' (' + e.filename + ':' + e.lineno + ')'
                           : 'could not load ' + (e.target && (e.target.src || e.target.href)));
          }, true);
          addEventListener('unhandledrejection', function (e) { send('unhandled rejection: ' + e.reason); });
          ['error', 'warn'].forEach(function (k) {
            var original = console[k];
            console[k] = function () { send(k + ': ' + [].map.call(arguments, String).join(' ')); original.apply(console, arguments); };
          });
        })();
        """
}

func fail(_ message: String) -> Never {
    complain(message)
    exit(1)
}
