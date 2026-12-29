import Foundation
import os

// The entry under System Settings > Wallpaper. These mirror the field names of Apple's private types; the
// archive is written with ours and read back as theirs, so a mismatch gives nil, not a crash.

private struct Models: Codable { var desktop: Model? }
private struct Model: Codable { var groups: [Group]; var refreshPolicy = Refresh.default; var isModificationDisabled = false }
private enum Refresh: Codable { case `default` }
private enum Disposability: Codable { case none, removable, purgeable }
private enum Badge: Codable { case none, video, dynamic }
private enum Thumbnail: Codable { case image(url: URL) }
private struct ID: Codable { var id: String }
private struct Option: Codable {}
private struct Group: Codable {
    var id: ID, items: [Item], localizedName: String, disposability = Disposability.none, sortOrder = -100, shouldHideItemLabels = false
}
private struct Item: Codable {
    var id: ChoiceID, localizedName: String, thumbnail: Thumbnail, choice: Choice
    var contentBadge = Badge.dynamic, showInTopLevel = true, sortOrder = 0, disposability = Disposability.none
}
private struct ChoiceID: Codable { var id: String, descriptor: Descriptor }
private struct Descriptor: Codable { var provider: String, identifier: String, files: [URL], configuration: Data }
private struct Choice: Codable {
    var id: ChoiceID, provider: String, identifier: String, name: String?, localizedDescription: String
    var thumbnail: Thumbnail, isDownloaded = true, options: [Option] = []
}

@objc(WorldClockModels) private final class Archive: NSObject, NSCoding {
    let models: Models
    init(_ models: Models) { self.models = models }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) {
        try? (coder as? NSKeyedArchiver)?.encodeEncodable(models, forKey: "WallpaperSettingsViewModels")
    }
}

func settingsEntry() -> AnyObject? {
    guard let bundled = Bundle.main.url(forResource: "thumbnail", withExtension: "jpg"),
          let provider = Bundle.main.bundleIdentifier, let type = objc_getClass("WallpaperSettingsViewModelsXPC") as? AnyClass
    else { return nil }
    let name = "World Clock"
    let id = ChoiceID(id: "world-clock", descriptor: Descriptor(provider: provider, identifier: "world-clock", files: [], configuration: Data("world-clock".utf8)))
    let choice = Choice(
        id: id, provider: provider, identifier: "world-clock", name: name,
        localizedDescription: "The world clock map. Keep the World Clock Wallpaper app open so the times stay right.", thumbnail: .image(url: bundled))
    let models = Models(desktop: Model(groups: [Group(
        id: ID(id: "world-clock"), items: [Item(id: id, localizedName: name, thumbnail: .image(url: bundled), choice: choice)], localizedName: name)]))
    do {
        let data = try NSKeyedArchiver.archivedData(withRootObject: Archive(models), requiringSecureCoding: false)
        let reader = try NSKeyedUnarchiver(forReadingFrom: data)
        reader.requiresSecureCoding = false
        reader.decodingFailurePolicy = .setErrorAndReturn
        reader.setClass(type, forClassName: "WorldClockModels")
        let result = reader.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        if let error = reader.error { logger.error("settings entry: \(error, privacy: .public)") }
        return result as AnyObject?
    } catch {
        logger.error("settings entry: \(error, privacy: .public)")
        return nil
    }
}
