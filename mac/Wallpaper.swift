import AppKit
import WebKit

final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // AppKit would otherwise push the window out from under the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        // The system wallpaper sits one level below this one and the desktop icons twenty above.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isMovable = false
        hasShadow = false
        isOpaque = true
        backgroundColor = webBackground
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        isRestorable = false
        title = "World Clock Wallpaper"
    }
}

/// The wallpaper on one display.
@MainActor final class Wallpaper {
    let window: DesktopWindow
    let page: Page
    private var pendingPause: Task<Void, Never>?

    init(screen: NSScreen, root: URL, cities: @escaping () -> String?) {
        window = DesktopWindow(frame: screen.frame)
        page = Page(root: root, host: HostInfo(screen: screen), cities: cities)
        page.view.autoresizingMask = [.width, .height]
        window.contentView = page.view
        window.setFrame(screen.frame, display: false)
        window.orderFrontRegardless()
        page.load()
    }

    func fit(to screen: NSScreen) {
        if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
        if !window.isVisible { window.orderFrontRegardless() }
        var host = HostInfo(screen: screen)
        // Behind a full-screen app the menu bar and Dock are away; do not lay the page out for that.
        if !window.occlusionState.contains(.visible), host.screen == page.host.screen { host.insets = page.host.insets }
        page.update(host: host)
    }

    /// Resumes at once. Pauses a moment late, so flicking between Spaces does not flap.
    func setPaused(_ paused: Bool) {
        pendingPause?.cancel()
        pendingPause = nil
        guard paused else { return page.setPaused(false) }
        guard !page.paused else { return }
        pendingPause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.page.setPaused(true) }
        }
    }

    func close() {
        pendingPause?.cancel()
        page.close()
        window.orderOut(nil)
        window.close()
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let hiddenKey = "showNormalWallpaper"

    private let root: URL
    private var wallpapers: [CGDirectDisplayID: Wallpaper] = [:]
    private var menu: StatusMenu?
    private var watcher: FolderWatcher?
    private var citiesSource: String?
    private var citiesReload: Task<Void, Never>?
    private var screenChange: Task<Void, Never>?
    private var clockChange: Task<Void, Never>?
    private var heartbeat: Timer?
    private var debugSignals: [any DispatchSourceSignal] = []

    private var systemAsleep = false
    private var displaysAsleep = false
    private var locked = false
    private var sessionInactive = false
    private var activity: (any NSObjectProtocol)?
    private var lockPictures: Task<Void, Never>?

    private var pointerMonitor: Any?
    private var lastPoint = Date.distantPast
    private var trailingPoint: Task<Void, Never>?
    private var judged: (window: Int, isDesktop: Bool)?

    /// On: the world clock steps aside and the ordinary macOS wallpaper shows.
    private var hidden = UserDefaults.standard.bool(forKey: AppDelegate.hiddenKey) {
        didSet { UserDefaults.standard.set(hidden, forKey: AppDelegate.hiddenKey) }
    }

    init(root: URL) {
        self.root = root
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        CitiesFile.createIfMissing(from: root)
        citiesSource = CitiesFile.read()
        locked = AppDelegate.sessionIsLocked()

        menu = StatusMenu(actions: .init(
            edit: { [weak self] in self?.editCities() },
            reveal: { [weak self] in self?.revealCities() },
            reload: { [weak self] in self?.reloadAll() },
            toggleHidden: { [weak self] in
                guard let self else { return }
                hidden.toggle()
                // Step aside on the lock screen too, and come back with the desktop.
                if hidden { LockScreen.pause() } else { LockScreen.resume() }
                fitScreens()
            },
            isHidden: { [weak self] in self?.hidden ?? false },
            toggleLockScreen: { [weak self] in try self?.toggleLockScreen() },
            quit: {
                LockScreen.pause()
                NSApp.terminate(nil)
            }))

        observe()
        fitScreens()
        followPointer()
        if !hidden { LockScreen.resume() }
        savePictures(after: 3)

        // The file may be a link into a dotfiles folder, so watch where it really lives too.
        let real = CitiesFile.url.resolvingSymlinksInPath().deletingLastPathComponent()
        let folder = CitiesFile.folder.resolvingSymlinksInPath()
        watcher = FolderWatcher(folders: real == folder ? [folder] : [folder, real]) { [weak self] in
            self?.citiesFolderChanged()
        }

        // Safety net for changes macOS does not announce to background apps (Dock size, a missed unlock).
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer

        if debugEnabled { installDebugSignals() }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Displays

    private func fitScreens() {
        var gone = Set(wallpapers.keys)
        for screen in hidden ? [] : NSScreen.screens {
            guard let id = screen.displayID else { continue }
            gone.remove(id)
            if let existing = wallpapers[id] {
                existing.fit(to: screen)
            } else {
                let wallpaper = Wallpaper(screen: screen, root: root) { [weak self] in self?.citiesSource }
                wallpaper.page.onLoad = { [weak self] error in self?.menu?.citiesError = error }
                wallpapers[id] = wallpaper
                log("display \(id): \(screen.frame), \(wallpaper.page.host.json)")
            }
        }
        for id in gone {
            log("display \(id) is gone")
            wallpapers.removeValue(forKey: id)?.close()
        }
        updatePower()
    }

    private func reloadAll() {
        citiesSource = CitiesFile.read()
        wallpapers.values.forEach { $0.page.load() }
    }

    // MARK: Lock screen

    private func toggleLockScreen() throws {
        if LockScreen.isOn { return try LockScreen.turnOff() }
        savePictures(always: true)
        try LockScreen.turnOn()
    }

    /// Saves a picture per display now, and then every minute for as long as the locked screen is lit.
    private func savePictures(after delay: Double = 0, always: Bool = false) {
        guard always || LockScreen.isOn else { return }
        lockPictures?.cancel()
        lockPictures = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            while !Task.isCancelled, let self {
                let start = Date()
                for (id, wallpaper) in wallpapers {
                    guard let image = await wallpaper.page.still() else { log("lock screen: no picture of display \(id)"); continue }
                    do { try await LockScreen.save(image, display: id) } catch { complain("lock screen: \(error.localizedDescription)") }
                }
                guard !Task.isCancelled else { return }
                LockScreen.announce(displays: Set(wallpapers.keys))
                log("lock screen: saved \(wallpapers.count) in \(Date().timeIntervalSince(start))s, locked \(locked)")
                guard locked, !displaysAsleep, !systemAsleep else { return }
                try? await Task.sleep(for: .seconds(60.1 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
            }
        }
    }

    // MARK: cities.js

    private func citiesFolderChanged() {
        citiesReload?.cancel()
        citiesReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            let new = CitiesFile.read()
            if new != citiesSource {
                log("cities.js changed")
                reloadAll()
            }
        }
    }

    private func editCities() {
        CitiesFile.createIfMissing(from: root)
        let workspace = NSWorkspace.shared
        let textEdit = workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
        // The default app for .js is often a browser or an IDE, so ask for the plain text editor.
        guard let editor = workspace.urlForApplication(toOpen: .plainText) ?? textEdit else { return revealCities() }
        workspace.open([CitiesFile.url], withApplicationAt: editor, configuration: .init()) { _, error in
            guard error != nil, let textEdit, textEdit != editor else { return }
            Task { @MainActor in
                _ = try? await NSWorkspace.shared.open([CitiesFile.url], withApplicationAt: textEdit, configuration: .init())
            }
        }
    }

    private func revealCities() {
        CitiesFile.createIfMissing(from: root)
        NSWorkspace.shared.activateFileViewerSelecting([CitiesFile.url])
    }

    // MARK: Pointer

    /// The windows let every click through to the Finder, so hover has to be read from the system.
    /// Watching the mouse of other apps needs no permission; only watching keys does.
    private func followPointer() {
        pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.addObserver(self, selector: #selector(pointerContextChanged), name: name, object: nil)
        }
    }

    @objc private func pointerContextChanged() {
        judged = nil
        pointerMoved()
    }

    /// At most about 30 a second, and always once more after the last move.
    private func pointerMoved() {
        trailingPoint?.cancel()
        let wait = 0.033 - Date().timeIntervalSince(lastPoint)
        if wait <= 0 { return sendPointer() }
        trailingPoint = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.sendPointer() }
        }
    }

    private func sendPointer() {
        lastPoint = Date()
        let location = NSEvent.mouseLocation
        let onDesktop = isDesktop(at: location)
        for wallpaper in wallpapers.values {
            let frame = wallpaper.window.frame
            let here = onDesktop && frame.contains(location)
            wallpaper.page.point(here ? CGPoint(x: location.x - frame.minX, y: frame.maxY - location.y) : nil)
        }
    }

    /// True when nothing but the desktop itself is under the pointer.
    private func isDesktop(at location: NSPoint) -> Bool {
        let number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
        if number <= 0 { return true }
        if let judged, judged.window == number { return judged.isDesktop }
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]]
        let layer = list?.first?[kCGWindowLayer as String] as? Int ?? 0
        let result = layer <= Int(CGWindowLevelForKey(.desktopIconWindow))
        log("pointer over window \(number), layer \(layer), desktop \(result)")
        judged = (number, result)
        return result
    }

    // MARK: System events

    private func observe() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.addObserver(self, selector: #selector(clockChanged), name: .NSSystemClockDidChange, object: nil)
        center.addObserver(self, selector: #selector(timeZoneChanged), name: .NSSystemTimeZoneDidChange, object: nil)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displaysSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displaysWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionLeft), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionReturned), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(screenLocked), name: .init("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(screenUnlocked), name: .init("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func screensChanged() {
        // Plugging in a display sends several of these in a row.
        screenChange?.cancel()
        screenChange = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            fitScreens()
            savePictures(after: 3)
        }
    }
    @objc private func occlusionChanged() { fitScreens() }
    @objc private func clockChanged() {
        clockChange?.cancel()
        clockChange = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            log("system clock changed")
            wallpapers.values.forEach { $0.page.refresh() }
        }
    }
    @objc private func timeZoneChanged() {
        // A new document is the sure way past any time zone WebKit has cached.
        NSTimeZone.resetSystemTimeZone()
        log("time zone changed")
        reloadAll()
    }
    @objc private func willSleep() { systemAsleep = true; updatePower() }
    @objc private func didWake() { systemAsleep = false; reconcile(); savePictures() }
    @objc private func displaysSlept() { displaysAsleep = true; updatePower() }
    @objc private func displaysWoke() { displaysAsleep = false; reconcile(); savePictures() }
    @objc private func sessionLeft() { sessionInactive = true; updatePower() }
    @objc private func sessionReturned() { sessionInactive = false; reconcile() }
    @objc private func screenLocked() { locked = true; updatePower(); savePictures() }
    @objc private func screenUnlocked() { locked = false; updatePower() }

    /// Re-reads the real state, so one missed notification cannot leave the wallpaper stuck.
    private func reconcile() {
        locked = AppDelegate.sessionIsLocked()
        if displaysAsleep, wallpapers.keys.contains(where: { CGDisplayIsAsleep($0) == 0 }) { displaysAsleep = false }
        fitScreens()
    }

    private static func sessionIsLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    // MARK: Power

    private func updatePower() {
        let off = systemAsleep || displaysAsleep || locked || sessionInactive
        var anyoneWatching = false
        for wallpaper in wallpapers.values {
            let visible = !off && wallpaper.window.occlusionState.contains(.visible)
            anyoneWatching = anyoneWatching || visible
            wallpaper.setPaused(!visible)
        }
        // The lock screen needs a new picture every minute.
        if locked, !displaysAsleep, !systemAsleep, !wallpapers.isEmpty, LockScreen.isOn { anyoneWatching = true }
        // Holding an activity keeps App Nap from slowing the page's timers while it can be seen.
        if anyoneWatching, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Clock is visible on the desktop")
        } else if !anyoneWatching, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }

    // MARK: Debugging

    /// With WCW_DEBUG set, `kill -USR1 <pid>` prints the state of every window and `kill -USR2 <pid>`
    /// plays a screen lock or unlock.
    private func installDebugSignals() {
        let handlers: [Int32: @MainActor (AppDelegate) -> Void] = [
            SIGUSR1: { $0.dumpState() },
            SIGUSR2: { $0.locked ? $0.screenUnlocked() : $0.screenLocked() },
        ]
        for (number, handler) in handlers {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { if let self { handler(self) } }
            }
            source.resume()
            debugSignals.append(source)
        }
    }

    private func dumpState() {
        log("STATE asleep=\(systemAsleep || displaysAsleep) locked=\(locked) sessionInactive=\(sessionInactive) awakeActivity=\(activity != nil)")
        for (id, item) in wallpapers {
            let w = item.window
            let line = "STATE display=\(id) window=\(w.windowNumber) level=\(w.level.rawValue) frame=\(w.frame) "
                + "behaviour=\(w.collectionBehavior.rawValue) ignoresMouse=\(w.ignoresMouseEvents) key=\(w.isKeyWindow) main=\(w.isMainWindow) "
                + "visible=\(w.occlusionState.contains(.visible)) paused=\(item.page.paused) host=\(item.page.host.json)"
            let probe = "JSON.stringify({visibility: document.visibilityState, dpr: devicePixelRatio, w: innerWidth, h: innerHeight, debug: window.WC_DEBUG || null})"
            item.page.view.evaluateJavaScript(probe) { result, _ in
                log(line + " page=\(result as? String ?? "?")")
            }
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
