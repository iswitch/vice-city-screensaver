import AppKit

enum ActivationError: LocalizedError {
    case unsupportedStore
    case concurrentChange
    case registrationFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedStore: "This version of macOS stores wallpaper settings differently."
        case .concurrentChange: "Wallpaper settings changed during setup. Close System Settings and try again."
        case .registrationFailed: "macOS could not register the wallpaper extension."
        }
    }
}

@main
struct CanopySetup {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate()
        let settings = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!
        let alert = NSAlert()
        alert.messageText = "Vice City Screensaver"
        alert.informativeText = "Use the canopy as your wallpaper and screen saver across all displays and Spaces."
        alert.addButton(withTitle: "Use Wallpaper & Screen Saver")
        alert.addButton(withTitle: "Open Wallpaper Settings")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            do {
                try register()
                try activate(in: FileManager.default.homeDirectoryForCurrentUser)
                let restart = Process()
                restart.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
                restart.arguments = ["-u", NSUserName(), "WallpaperAgent"]
                try restart.run()
                restart.waitUntilExit()
                NSWorkspace.shared.open(settings)
            } catch {
                let message = NSAlert()
                message.messageText = "Automatic setup couldn’t finish"
                message.informativeText = error.localizedDescription
                    + "\n\nChoose Vice City Screensaver in Wallpaper, then open Screen Saver and select Automatic."
                message.addButton(withTitle: "Open Wallpaper Settings")
                message.addButton(withTitle: "Close")
                if message.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(settings) }
            }
        case .alertSecondButtonReturn:
            try? register()
            NSWorkspace.shared.open(settings)
        default:
            break
        }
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
