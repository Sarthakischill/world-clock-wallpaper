import AppKit
import WebKit

/// The lock screen shows the system wallpaper, never an app's windows. So the app saves pictures of the map,
/// and the extension in mac/lockscreen, chosen as the system wallpaper, shows them.
@MainActor enum LockScreen {
    static let provider = "local.worldclock.wallpaper.lockscreen"
    static let pictures = CitiesFile.folder.appendingPathComponent("Lock Screen", isDirectory: true)

    private static let store = URL.libraryDirectory.appendingPathComponent("Application Support/com.apple.wallpaper/Store/Index.plist")
    /// The wallpaper settings as they were before, to put back.
    private static let before = CitiesFile.folder.appendingPathComponent("wallpaper-before.plist")
    private static let returnKey = "lockScreenReturns"

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static var plugin: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Extensions/WorldClockLockScreen.appex")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var isAvailable: Bool {
        if #available(macOS 26, *) { return plugin != nil }
        return false
    }

    /// Read from macOS every time, so picking another wallpaper in System Settings counts as turning this off.
    static var isOn: Bool {
        guard let settings = read(store) else { return false }
        return uses(settings)
    }

    // MARK: Turning it on and off

    static func turnOn() throws {
        guard isAvailable, let plugin else { throw Problem("This needs macOS 26 or later.") }
        guard var settings = read(store) else { throw Problem("Could not read the macOS wallpaper settings.") }
        try run("/usr/bin/pluginkit", "-a", plugin.path)
        try run("/usr/bin/pluginkit", "-e", "use", "-i", provider)
        if uses(settings) { return restartAgent() }

        try FileManager.default.createDirectory(at: CitiesFile.folder, withIntermediateDirectories: true)
        try Data(contentsOf: store).write(to: before, options: .atomic)

        // One entry for every display and Space. The screen saver (Idle) stays what it was.
        let old = settings["AllSpacesAndDisplays"] as? [String: Any] ?? [:]
        let fallback = settings["SystemDefault"] as? [String: Any] ?? [:]
        var entry: [String: Any] = ["Type": "individual", "Desktop": try choice()]
        if let idle = old["Idle"] ?? old["Linked"] ?? fallback["Idle"] ?? fallback["Linked"] { entry["Idle"] = idle }
        settings["AllSpacesAndDisplays"] = entry
        settings["SystemDefault"] = entry
        settings["Spaces"] = [String: Any]()
        settings["Displays"] = [String: Any]()
        try write(settings)
        restartAgent()
    }

    /// Puts the earlier wallpaper back, unless another one has been picked since.
    static func turnOff() throws {
        guard isOn else { return }
        guard let earlier = read(before), !uses(earlier) else {
            throw Problem("The earlier wallpaper was not saved. Pick one in System Settings > Wallpaper instead.")
        }
        try write(earlier)
        restartAgent()
    }

    /// For quitting: without the app the times would go stale, so step aside until it opens again.
    static func pause() {
        guard isOn else { return }
        do {
            try turnOff()
            UserDefaults.standard.set(true, forKey: returnKey)
        } catch { complain("lock screen: \(error.localizedDescription)") }
    }

    static func resume() {
        guard UserDefaults.standard.bool(forKey: returnKey) else { return }
        UserDefaults.standard.removeObject(forKey: returnKey)
        do { try turnOn() } catch { complain("lock screen: \(error.localizedDescription)") }
    }

    // MARK: Pictures

    static func save(_ image: CGImage, display: CGDirectDisplayID) async throws {
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        let url = pictures.appendingPathComponent("\(display).png")
        let copy = Picture(image: image)
        try await Task.detached(priority: .userInitiated) {
            guard let png = NSBitmapImageRep(cgImage: copy.image).representation(using: .png, properties: [.compressionFactor: 0])
            else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: url, options: .atomic)
        }.value
    }
    private struct Picture: @unchecked Sendable { let image: CGImage }

    static func announce(displays: Set<CGDirectDisplayID>) {
        let names = Set(displays.map { "\($0).png" })
        for file in (try? FileManager.default.contentsOfDirectory(at: pictures, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "png" && !names.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("local.worldclock.wallpaper.pictures" as CFString), nil, nil, true)
    }

    // MARK: The macOS wallpaper settings file

    private static func choice() throws -> [String: Any] {
        let options = try PropertyListSerialization.data(fromPropertyList: ["values": [String: Any]()], format: .binary, options: 0)
        return [
            "Content": [
                "Choices": [["Provider": provider, "Files": [Any](), "Configuration": Data("world-clock".utf8)] as [String: Any]],
                "EncodedOptionValues": options,
                "Shuffle": "$null",
            ] as [String: Any],
            "LastSet": Date(),
            "LastUse": Date(),
        ]
    }

    private static func read(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    private static func write(_ settings: [String: Any]) throws {
        try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0).write(to: store, options: .atomic)
    }

    private static func uses(_ value: Any) -> Bool {
        if let group = value as? [String: Any] {
            return group["Provider"] as? String == provider || group.values.contains(where: uses)
        }
        return (value as? [Any])?.contains(where: uses) ?? false
    }

    /// macOS reads the file only when its wallpaper service starts, and starts it again by itself.
    private static func restartAgent() {
        do { try run("/usr/bin/killall", "WallpaperAgent") } catch { complain("lock screen: \(error.localizedDescription)") }
    }

    private static func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw Problem("\(tool) \(arguments.joined(separator: " ")) failed (\(process.terminationStatus)).") }
    }
}

extension Page {
    /// A picture of the page as it should look this minute, even while it is paused or covered.
    func still() async -> CGImage? {
        guard isLoaded else { return nil }
        _ = try? await view.callAsyncJavaScript("window.WC_APP && WC_APP.still && WC_APP.still(); return 0", contentWorld: .page)
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        return try? await view.takeSnapshot(configuration: config).cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
