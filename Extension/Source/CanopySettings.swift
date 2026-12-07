import Foundation
import os

// These fields match the WallpaperExtensionKit settings archive. Both pickers use the same choice.
// The archive bridge follows the MIT-licensed Phosphene CodableShims implementation.
private struct CanopySettings: Encodable {
    let desktop: Catalog
    let screenSaver: Catalog

    struct Catalog: Encodable {
        let groups: [Group]
        let refreshPolicy = RefreshPolicy.default
        let isModificationDisabled = false
    }

    struct Group: Encodable {
        let id = NameID(id: "vice-city")
        let items: [Item]
        let localizedName = "Vice City"
        let disposability = Disposability.none
        let sortOrder = 0
        let sortID = NameID(id: "vice-city")
        let shouldHideItemLabels = false
        let contextMenu = ContextMenu()
    }

    struct Item: Encodable {
        let id: ChoiceID
        let localizedName: String
        let thumbnail: Thumbnail
        let choice: Choice
        let contentBadge = Badge.video
        let showInTopLevel = true
        let sortOrder = 0
        let disposability = Disposability.none
        let contextMenu = ContextMenu()
    }

    struct ChoiceID: Encodable {
        let id: String
        let descriptor: Descriptor
    }

    struct Descriptor: Encodable {
        let provider: String
        let identifier: String
        let files: [URL] = []
        let configuration: Data
    }

    struct Choice: Encodable {
        let id: ChoiceID
        let provider: String
        let identifier: String
        let name: String
        let localizedDescription = ""
        let thumbnail: Thumbnail
        let isDownloaded = true
        let options: [Option]
    }

    enum Option: Encodable { case picker(MenuPicker) }

    struct MenuPicker: Encodable {
        let id: String
        let localizedLabel: String
        let defaultValueID: String
        let items: [MenuItem]
    }

    enum MenuItem: Encodable { case item(PickerItem) }

    struct PickerItem: Encodable {
        let id: String
        let localizedName: String
        let isDownloaded = true
    }

    struct NameID: Encodable { let id: String }
    struct ContextMenu: Encodable { let items: [String] = [] }
    enum RefreshPolicy: Encodable { case `default` }
    enum Disposability: Encodable { case none }
    enum Badge: Encodable { case video }
    enum Thumbnail: Encodable { case image(url: URL) }
}

@objc(CanopySettingsArchive)
final class CanopySettingsArchive: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true
    private let value: CanopySettings

    private init(value: CanopySettings) { self.value = value }

    required init?(coder: NSCoder) { return nil }

    func encode(with coder: NSCoder) {
        guard let archiver = coder as? NSKeyedArchiver else { return }
        do {
            try archiver.encodeEncodable(value, forKey: "WallpaperSettingsViewModels")
        } catch { coder.failWithError(error) }
    }

    static func response() -> AnyObject? {
        guard let thumbnailURL = Bundle.main.url(forResource: "LightPoster", withExtension: "jpg"),
              let type = objc_getClass("WallpaperSettingsViewModelsXPC") as? AnyClass,
              let provider = Bundle.main.bundleIdentifier else { return nil }
        let identifier = "canopy"
        let name = "Vice City Screensaver"
        let descriptor = CanopySettings.Descriptor(provider: provider, identifier: identifier, configuration: Data(identifier.utf8))
        let id = CanopySettings.ChoiceID(id: identifier, descriptor: descriptor)
        let thumbnail = CanopySettings.Thumbnail.image(url: thumbnailURL)
        let optionID = CanopySkyMode.optionID
        let skies: [CanopySettings.MenuItem] = CanopySkyMode.allCases.map { mode in
            let key = "\(optionID).\(mode.rawValue)"
            let label = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
            return .item(.init(id: mode.rawValue, localizedName: label))
        }
        let mode = CanopySettings.MenuPicker(
            id: optionID,
            localizedLabel: Bundle.main.localizedString(forKey: "\(optionID).label", value: nil, table: nil),
            defaultValueID: CanopySkyMode.system.rawValue,
            items: skies
        )
        let choice = CanopySettings.Choice(id: id, provider: provider, identifier: identifier, name: name,
                                           thumbnail: thumbnail, options: [.picker(mode)])
        let item = CanopySettings.Item(id: id, localizedName: name, thumbnail: thumbnail, choice: choice)
        let catalog = CanopySettings.Catalog(groups: [.init(items: [item])])
        let archive = CanopySettingsArchive(value: CanopySettings(desktop: catalog, screenSaver: catalog))

        do {
            // Class substitution only decodes this locally constructed archive.
            let data = try NSKeyedArchiver.archivedData(withRootObject: archive, requiringSecureCoding: false)
            let decoder = try NSKeyedUnarchiver(forReadingFrom: data)
            decoder.requiresSecureCoding = false
            decoder.decodingFailurePolicy = .setErrorAndReturn
            decoder.setClass(type, forClassName: "CanopySettingsArchive")
            defer { decoder.finishDecoding() }
            let result = decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
            if let error = decoder.error { throw error }
            return result as AnyObject?
        } catch {
            Logger(subsystem: provider, category: "catalog").error("Could not encode catalog: \(String(reflecting: error), privacy: .public)")
            return nil
        }
    }
}
