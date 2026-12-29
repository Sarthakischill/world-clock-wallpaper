import AppKit
import ExtensionFoundation
import os

/// macOS draws the lock screen itself and lets no app window near it. It does let an extension supply
/// the wallpaper, so this one shows the pictures of the map that the app saves (mac/LockScreen.swift).
@main final class LockScreenExtension: AppExtension {
    init() {
        if dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_LAZY) == nil {
            logger.error("WallpaperExtensionKit is missing on this macOS")
        }
        Surfaces.shared.watch()
    }

    var configuration: Connection { Connection() }
}

let logger = Logger(subsystem: "local.worldclock.wallpaper", category: "lockscreen")

struct Connection: AppExtensionConfiguration {
    private static let privateClasses = [
        "WallpaperIDXPC", "WallpaperCreationRequestXPC", "WallpaperUpdateRequestXPC", "WallpaperRemoteContextXPC",
        "WallpaperSnapshotXPC", "WallpaperContentTypeSetXPC", "WallpaperChoiceIDXPC", "WallpaperChoiceIDsXPC",
        "WallpaperExtensionChoiceRequestXPC", "WallpaperChoiceRequestAdditionResultXPC", "WallpaperDebugRequestXPC",
        "WallpaperDebugResponseXPC", "WallpaperMigrationVersionXPC", "WallpaperSettingsViewModelsXPC", "AuditTokenXPC",
    ]

    func accept(connection: NSXPCConnection) -> Bool {
        let interface = NSXPCInterface(with: (any WallpaperExtensionXPCProtocol).self)
        let classes = NSMutableSet(array: [NSString.self, NSNumber.self, NSData.self, NSArray.self, NSDictionary.self, NSURL.self, NSError.self])
        for name in Self.privateClasses {
            if let type = objc_getClass(name) { classes.add(type) } else { logger.error("no class \(name, privacy: .public)") }
        }
        // (method, how many object arguments it takes, whether it replies with an object)
        let methods: [(Selector, Int, Bool)] = [
            (#selector(Handler.acquire(withId:request:reply:)), 2, true),
            (#selector(Handler.update(withId:request:reply:)), 2, false),
            (#selector(Handler.invalidate(withId:reply:)), 1, false),
            (#selector(Handler.snapshot(withId:reply:)), 1, true),
            (#selector(Handler.provideSettingsViewModels(withContentTypes:reply:)), 1, true),
            (#selector(Handler.addChoiceRequest(withChoiceRequest:onBehalfOfProcess:reply:)), 2, true),
            (#selector(Handler.removeChoiceRequest(withChoiceRequest:reply:)), 1, false),
            (#selector(Handler.selectedChoicesDidChange(for:reply:)), 1, false),
            (#selector(Handler.invokeContextMenuAction(withMenuItemID:groupItemID:reply:)), 2, false),
            (#selector(Handler.isChoiceDownloaded(with:reply:)), 1, false),
            (#selector(Handler.download(withChoiceID:reply:)), 1, false),
            (#selector(Handler.pauseDownload(for:reply:)), 1, false),
            (#selector(Handler.cancelDownload(for:reply:)), 1, false),
            (#selector(Handler.resumeDownload(for:reply:)), 1, false),
            (#selector(Handler.removeDownload(for:reply:)), 1, false),
            (#selector(Handler.migrateSelectedChoice(for:reply:)), 1, true),
            (#selector(Handler.migrate(from:to:reply:)), 2, false),
            (#selector(Handler.skipShuffledContent(withId:reply:)), 1, false),
            (#selector(Handler.canSkipShuffledContent(withId:reply:)), 1, false),
            (#selector(Handler.handleDebugRequest(for:reply:)), 1, true),
            (#selector(Handler.handleNotification(withNamed:reply:)), 1, false),
        ]
        let allowed = classes as! Set<AnyHashable>
        for (method, arguments, repliesWithObject) in methods {
            for index in 0..<arguments { interface.setClasses(allowed, for: method, argumentIndex: index, ofReply: false) }
            if repliesWithObject { interface.setClasses(allowed, for: method, argumentIndex: 0, ofReply: true) }
        }
        connection.exportedInterface = interface
        connection.exportedObject = Handler()
        connection.resume()
        return true
    }
}

/// Only the first five do anything; the rest are about downloads, shuffling and user-added pictures.
final class Handler: NSObject, WallpaperExtensionXPCProtocol {
    func acquire(withId id: Any?, request: Any?, reply: @escaping (Any?, (any Error)?) -> Void) {
        let key = find(UUID.self, in: id) ?? UUID(uuid: UUID_NULL)
        let destination = find("destination", in: request)
        let size = find("size", in: destination) as? CGSize ?? CGSize(width: 1512, height: 982)
        let scale = find("scaleFactor", in: destination) as? CGFloat ?? 2
        let display = find("directDisplayID", in: destination) as? UInt32
        Surfaces.shared.acquire(key, size: size, scale: scale, display: display) { context in
            guard let context, let wrapped = wrap(context: context) else {
                logger.error("could not make a surface")
                return reply(nil, CocoaError(.featureUnsupported))
            }
            reply(wrapped, nil)
        }
    }

    func update(withId id: Any?, request: Any?, reply: @escaping ((any Error)?) -> Void) {
        logger.info("update: \(String(describing: find("presentationMode", in: request)), privacy: .public)")
        Surfaces.shared.refresh()
        reply(nil)
    }

    func invalidate(withId id: Any?, reply: @escaping ((any Error)?) -> Void) {
        Surfaces.shared.release(find(UUID.self, in: id) ?? UUID(uuid: UUID_NULL))
        reply(nil)
    }

    func snapshot(withId id: Any?, reply: @escaping (Any?, (any Error)?) -> Void) { reply(nil, nil) }

    func provideSettingsViewModels(withContentTypes types: Any?, reply: @escaping (Any?, (any Error)?) -> Void) {
        reply(settingsEntry(), nil)
    }

    func addChoiceRequest(withChoiceRequest: Any?, onBehalfOfProcess: Any?, reply: @escaping (Any?, (any Error)?) -> Void) { reply(nil, nil) }
    func removeChoiceRequest(withChoiceRequest: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func selectedChoicesDidChange(for: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func invokeContextMenuAction(withMenuItemID: Any?, groupItemID: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func isChoiceDownloaded(with: Any?, reply: @escaping (Bool, (any Error)?) -> Void) { reply(true, nil) }
    func download(withChoiceID: Any?, reply: @escaping ((any Error)?) -> Void) -> Any? { reply(nil); return nil }
    func pauseDownload(for: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func cancelDownload(for: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func resumeDownload(for: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func removeDownload(for: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func migrateSelectedChoice(for: Any?, reply: @escaping (Any?, (any Error)?) -> Void) { reply(nil, nil) }
    func migrate(from: Any?, to: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func skipShuffledContent(withId: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func canSkipShuffledContent(withId: Any?, reply: @escaping (Bool, (any Error)?) -> Void) { reply(false, nil) }
    func handleDebugRequest(for: Any?, reply: @escaping (Any?, (any Error)?) -> Void) { reply(nil, nil) }
    func handleNotification(withNamed: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
}

// MARK: Reading and making Apple's private types

/// A stored property anywhere inside a value.
private func find(_ label: String, in value: Any?, depth: Int = 0) -> Any? {
    guard let value, depth < 7 else { return nil }
    let children = Mirror(reflecting: value).children
    if let hit = children.first(where: { $0.label == label }) { return hit.value }
    for child in children {
        if let hit = find(label, in: child.value, depth: depth + 1) { return hit }
    }
    return nil
}

private func find<T>(_ type: T.Type, in value: Any?, depth: Int = 0) -> T? {
    guard let value, depth < 8 else { return nil }
    if let hit = value as? T { return hit }
    for child in Mirror(reflecting: value).children {
        if let hit = find(type, in: child.value, depth: depth + 1) { return hit }
    }
    return nil
}

/// macOS wants the layer tree's number inside its own WallpaperRemoteContextXPC, which has no usable
/// initializer. Checks that the field is there and fits before writing to it.
private func wrap(context: UInt32) -> AnyObject? {
    guard let type = objc_getClass("WallpaperRemoteContextXPC") as? AnyClass,
          let field = class_getInstanceVariable(type, "box"),
          ivar_getOffset(field) + MemoryLayout<UInt32>.size <= class_getInstanceSize(type),
          let object = class_createInstance(type, 0) as AnyObject?
    else { return nil }
    Unmanaged.passUnretained(object).toOpaque().storeBytes(of: context, toByteOffset: ivar_getOffset(field), as: UInt32.self)
    return object
}
