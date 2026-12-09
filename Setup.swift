import AppKit
import Sparkle

enum ActivationError: LocalizedError {
    case unsupportedStore
    case concurrentChange
    case registrationFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedStore: NSLocalizedString("error.store", comment: "")
        case .concurrentChange: NSLocalizedString("error.changed", comment: "")
        case .registrationFailed: NSLocalizedString("error.registration", comment: "")
        }
    }
}

@main
@MainActor
final class CanopySetup: NSObject, NSApplicationDelegate {
    private let setup = NSAlert()
    private let settings = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!
    private let updates = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)

    static func main() {
        let app = NSApplication.shared
        let delegate = CanopySetup()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setup.messageText = "Vice City Screensaver"
        setup.informativeText = NSLocalizedString("intro", comment: "")
        let apply = setup.addButton(withTitle: NSLocalizedString("apply", comment: ""))
        let preferences = setup.addButton(withTitle: NSLocalizedString("settings", comment: ""))
        let check = setup.addButton(withTitle: NSLocalizedString("updates", comment: ""))
        let cancel = setup.addButton(withTitle: NSLocalizedString("cancel", comment: ""))
        // NSAlert wires its default target/action during layout. Install ours afterwards.
        setup.layout()
        apply.target = self
        apply.action = #selector(applyWallpaper)
        apply.keyEquivalent = "\r"
        preferences.target = self
        preferences.action = #selector(openSettings)
        check.target = updates
        check.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
        check.bind(.enabled, to: updates.updater, withKeyPath: "canCheckForUpdates", options: nil)
        cancel.target = NSApp
        cancel.action = #selector(NSApplication.terminate(_:))
        cancel.keyEquivalent = "\u{1b}"
        // Sparkle's opt-in prompt also points people to the application menu.
        let menu = NSMenu()
        let applicationMenu = NSMenu()
        menu.addItem(withTitle: "Vice City Screensaver", action: nil, keyEquivalent: "").submenu = applicationMenu
        let menuCheck = applicationMenu.addItem(withTitle: check.title, action: check.action, keyEquivalent: "")
        menuCheck.target = updates
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: NSLocalizedString("quit", comment: ""),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        NSApp.mainMenu = menu
        // Sparkle needs the normal AppKit event loop while its update windows are open.
        setup.window.center()
        setup.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        updates.startUpdater()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Sparkle briefly closes its offer window before presenting download progress.
        !updates.updater.sessionInProgress
    }

    @objc private func openSettings() {
        try? Self.register()
        NSWorkspace.shared.open(settings)
        NSApp.terminate(nil)
    }

    @objc private func applyWallpaper() {
        do {
            try Self.register()
            try Self.activate(in: FileManager.default.homeDirectoryForCurrentUser)
            let restart = Process()
            restart.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            restart.arguments = ["-u", NSUserName(), "WallpaperAgent"]
            try restart.run()
            restart.waitUntilExit()
            NSWorkspace.shared.open(settings)
        } catch {
            let message = NSAlert()
            message.messageText = NSLocalizedString("error.title", comment: "")
            message.informativeText = error.localizedDescription
                + "\n\n" + NSLocalizedString("error.recovery", comment: "")
            message.addButton(withTitle: NSLocalizedString("settings", comment: ""))
            message.addButton(withTitle: NSLocalizedString("close", comment: ""))
            if message.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(settings) }
        }
        NSApp.terminate(nil)
    }

    private static func register() throws {
        let plugin = Bundle.main.bundleURL.appendingPathComponent("Contents/Extensions/CanopyNative.appex")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-a", plugin.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ActivationError.registrationFailed }
    }

    static func activate(in home: URL, provider: String = "local.vicecity.canopy.native.wallpaper") throws {
        let library = home.appendingPathComponent("Library/Application Support")
        let store = library.appendingPathComponent("com.apple.wallpaper/Store/Index.plist")
        let original = try Data(contentsOf: store)
        guard var index = try PropertyListSerialization.propertyList(from: original, format: nil) as? [String: Any],
              let shared = index["AllSpacesAndDisplays"] as? [String: Any],
              let fallback = index["SystemDefault"] as? [String: Any] else { throw ActivationError.unsupportedStore }

        var changed = false
        let now = Date()
        func linked(_ scope: [String: Any]) throws -> [String: Any] {
            guard let type = scope["Type"] as? String, ["linked", "individual", "idle", "desktop"].contains(type) else {
                throw ActivationError.unsupportedStore
            }
            if type == "linked", let previous = scope["Linked"] as? [String: Any],
               let content = previous["Content"] as? [String: Any],
               let choices = content["Choices"] as? [[String: Any]], choices.count == 1,
               choices[0]["Provider"] as? String == provider,
               choices[0]["Configuration"] as? Data == Data("canopy".utf8) { return scope }

            // Match the system's Automatic pairing while keeping unrelated settings and keys.
            changed = true
            var next = scope
            next["Type"] = "linked"
            next.removeValue(forKey: "Desktop")
            next.removeValue(forKey: "Idle")
            next["Linked"] = [
                "Content": ["Choices": [["Provider": provider, "Configuration": Data("canopy".utf8), "Files": []]]],
                "LastUse": now,
                "LastSet": now
            ]
            return next
        }

        index["AllSpacesAndDisplays"] = try linked(shared)
        index["SystemDefault"] = try linked(fallback)
        if let displays = index["Displays"] as? [String: [String: Any]] {
            index["Displays"] = try displays.mapValues(linked)
        }
        if let spaces = index["Spaces"] as? [String: [String: Any]] {
            index["Spaces"] = try spaces.mapValues { space in
                var next = space
                if let scope = space["Default"] as? [String: Any] { next["Default"] = try linked(scope) }
                if let displays = space["Displays"] as? [String: [String: Any]] {
                    next["Displays"] = try displays.mapValues(linked)
                }
                return next
            }
        }
        guard changed else { return }
        let replacement = try PropertyListSerialization.data(fromPropertyList: index, format: .binary, options: 0)
        let backups = library.appendingPathComponent("Vice City Screensaver/Backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try original.write(to: backups.appendingPathComponent("Wallpaper-\(UUID()).plist"), options: .withoutOverwriting)
        guard try Data(contentsOf: store) == original else { throw ActivationError.concurrentChange }
        try replacement.write(to: store, options: .atomic)
    }
}
