import AppKit
import IOSurface
import os

/// The places macOS is showing this wallpaper: each display's desktop and lock screen, and the
/// preview in System Settings. All of it is touched only on `queue`.
final class Surfaces: @unchecked Sendable {
    static let shared = Surfaces()

    private struct Surface {
        let context: CAContext
        let layer: CALayer
        var size: CGSize
        var display: UInt32?
        var shown: Picture?
        var closing: DispatchWorkItem?
    }
    private struct Picture: Equatable {
        let url: URL
        let saved: Date
        let pixels: CGSize
        var aspect: Double { pixels.width / max(pixels.height, 1) }
    }

    private let queue = DispatchQueue(label: "local.worldclock.wallpaper.surfaces", qos: .userInitiated)
    private var surfaces: [UUID: Surface] = [:]
    private var decoded: [URL: (Picture, IOSurface)] = [:]

    /// The home folder is the sandbox's own, so ask for the real one.
    private let folder: URL = {
        let home = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/World Clock Wallpaper/Lock Screen", isDirectory: true)
    }()

    /// The app posts this after saving new pictures.
    func watch() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in Surfaces.shared.refresh() },
            "local.worldclock.wallpaper.pictures" as CFString, nil, .deliverImmediately)
    }

    func acquire(_ id: UUID, size: CGSize, scale: CGFloat, display: UInt32?, done: @escaping (UInt32?) -> Void) {
        queue.async { [self] in
            if surfaces[id] == nil {
                guard let context = CAContext.remote(), context.contextId != 0 else { return done(nil) }
                let layer = CALayer()
                layer.contentsGravity = .resizeAspectFill
                layer.masksToBounds = true
                layer.isOpaque = true
                layer.backgroundColor = CGColor(srgbRed: 0x03 / 255, green: 0x04 / 255, blue: 0x05 / 255, alpha: 1)
                surfaces[id] = Surface(context: context, layer: layer, size: size, display: display)
            }
            guard var surface = surfaces[id] else { return done(nil) }
            surface.closing?.cancel()
            surface.closing = nil
            surface.size = size
            surface.display = display ?? surface.display
            commit {
                surface.layer.frame = CGRect(origin: .zero, size: size)
                surface.layer.contentsScale = scale
                if surface.context.layer == nil { surface.context.layer = surface.layer }
            }
            surfaces[id] = surface
            show(on: id)
            logger.info("acquired \(id, privacy: .public) display \(display ?? 0) \(size.width)x\(size.height) @\(scale)")
            done(surface.context.contextId)
        }
    }

    /// macOS often lets go and asks again a moment later, so wait before really closing.
    func release(_ id: UUID) {
        queue.async { [self] in
            guard surfaces[id] != nil else { return }
            surfaces[id]?.closing?.cancel()
            let work = DispatchWorkItem { [self] in
                surfaces.removeValue(forKey: id)?.context.invalidate()
                if surfaces.isEmpty { decoded = [:] }
            }
            surfaces[id]?.closing = work
            queue.asyncAfter(deadline: .now() + 15, execute: work)
        }
    }

    func refresh() {
        queue.async { [self] in surfaces.keys.forEach(show) }
    }

    private func show(on id: UUID) {
        guard let surface = surfaces[id], let picture = best(for: surface), picture != surface.shown else { return }
        guard let pixels = load(picture) else { return logger.error("could not read \(picture.url.path, privacy: .public)") }
        commit { surface.layer.contents = pixels }
        surfaces[id]?.shown = picture
        logger.info("showing \(picture.url.lastPathComponent, privacy: .public) saved \(picture.saved, privacy: .public)")
    }

    /// The picture made for this display, or else the one closest in shape.
    private func best(for surface: Surface) -> Picture? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let pictures = files.filter { $0.pathExtension == "png" }.compactMap { url -> Picture? in
            // A fresh URL, because URLs cache the date they were first asked for.
            guard let saved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
            if let known = decoded[url]?.0, known.saved == saved { return known }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double
            else { return nil }
            return Picture(url: url, saved: saved, pixels: CGSize(width: width, height: height))
        }
        let shape = surface.size.width / max(surface.size.height, 1)
        func distance(_ p: Picture) -> Double { abs(log(p.aspect / shape)) }
        if let display = surface.display,
           let own = pictures.first(where: { $0.url.deletingPathExtension().lastPathComponent == String(display) }), distance(own) < 0.05 {
            return own
        }
        return pictures.min { distance($0) < distance($1) }
    }

    /// Layers shown inside another process need their pixels in shared memory.
    private func load(_ picture: Picture) -> IOSurface? {
        if let (known, pixels) = decoded[picture.url], known == picture { return pixels }
        guard let source = CGImageSourceCreateWithURL(picture.url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let pixels = IOSurface(properties: [
                  .width: image.width, .height: image.height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA,
              ])
        else { return nil }
        pixels.lock(options: [], seed: nil)
        let context = CGContext(
            data: pixels.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: pixels.bytesPerRow,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        pixels.unlock(options: [], seed: nil)
        guard context != nil else { return nil }
        if let profile = space.copyPropertyList() { IOSurfaceSetValue(unsafeBitCast(pixels, to: IOSurfaceRef.self), kIOSurfaceColorSpace, profile) }
        decoded[picture.url] = (picture, pixels)
        return pixels
    }

    /// There is no run loop here to send changes to the window server, so flush them by hand.
    private func commit(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
        CATransaction.flush()
    }
}
