import AppKit

let webBackground = NSColor(srgbRed: 0x03 / 255, green: 0x04 / 255, blue: 0x05 / 255, alpha: 1)

/// Logs to stderr, only when WCW_DEBUG is set.
let debugEnabled = ProcessInfo.processInfo.environment["WCW_DEBUG"] != nil
func log(_ message: @autoclosure () -> String) {
    if debugEnabled { complain(message()) }
}
func complain(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func jsonLiteral(_ string: String) -> String {
    let data = try? JSONEncoder().encode(string)
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
}

/// What the page sees as window.WC_HOST.
struct HostInfo: Codable, Equatable {
    struct Insets: Codable, Equatable {
        var top = 0.0, right = 0.0, bottom = 0.0, left = 0.0
    }
    struct Screen: Codable, Equatable {
        var w: Double, h: Double, scale: Double
    }
    var insets = Insets()
    var screen: Screen
    var main = true

    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try? encoder.encode(self)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

extension HostInfo {
    @MainActor init(screen: NSScreen) {
        let full = screen.frame, free = screen.visibleFrame
        self.init(
            insets: Insets(
                top: max(full.maxY - free.maxY, screen.safeAreaInsets.top),
                right: max(full.maxX - free.maxX, 0),
                bottom: max(free.minY - full.minY, 0),
                left: max(free.minX - full.minX, 0)),
            screen: Screen(w: full.width, h: full.height, scale: screen.backingScaleFactor),
            main: screen == NSScreen.screens.first)
    }
}

/// The user's editable cities.js.
enum CitiesFile {
    static let folder: URL = {
        if let path = ProcessInfo.processInfo.environment["WCW_SUPPORT_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL.applicationSupportDirectory.appendingPathComponent("World Clock Wallpaper", isDirectory: true)
    }()
    static let url = folder.appendingPathComponent("cities.js")

    /// Copies the bundled file into place if there is none. Never overwrites.
    static func createIfMissing(from webRoot: URL) {
        let files = FileManager.default
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            // attributesOfItem does not follow links, so a dangling symlink still counts as the user's file.
            if (try? files.attributesOfItem(atPath: url.path)) == nil {
                try files.copyItem(at: webRoot.appendingPathComponent("cities.js"), to: url)
            }
        } catch {
            complain("Could not create \(url.path): \(error.localizedDescription)")
        }
    }

    static func read(_ url: URL = url) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        let text = String(data: data, encoding: utf16 ? .utf16 : .utf8) ?? String(data: data, encoding: .isoLatin1)
        guard let text else { return nil }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}

/// Watches a folder by path with FSEvents, which covers in-place writes, atomic renames and
/// the folder itself being deleted and made again.
@MainActor final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let changed: () -> Void

    init(folders: [URL], changed: @escaping () -> Void) {
        self.changed = changed
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let address = UInt(bitPattern: info)
            MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<FolderWatcher>.fromOpaque(pointer).takeUnretainedValue().changed()
            }
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
        stream = FSEventStreamCreate(
            nil, callback, &context, folders.map(\.path) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, FSEventStreamCreateFlags(flags))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

/// One copy per support folder. The lock goes away with the process, however it ends.
enum SingleInstance {
    static func claim() -> Bool {
        try? FileManager.default.createDirectory(at: CitiesFile.folder, withIntermediateDirectories: true)
        let path = CitiesFile.folder.appendingPathComponent(".lock").path
        let handle = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard handle >= 0 else { return true }
        return flock(handle, LOCK_EX | LOCK_NB) == 0
    }
}
