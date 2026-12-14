import AppKit
import CoreVideo
import ExtensionFoundation
import IOSurface
import Metal
import os
import Security

private let log = Logger(subsystem: "local.vicecity.canopy.native", category: "wallpaper")

private func screen(for display: UInt32) -> NSScreen? {
    NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display }
}

@main
final class CanopyNativeExtension: NSObject, AppExtension {
    required override init() {
        super.init()
        let path = "/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit"
        if dlopen(path, RTLD_LAZY) == nil { log.error("WallpaperExtensionKit did not load") }
    }

    var configuration: some AppExtensionConfiguration { CanopyConfiguration() }
}

struct CanopyConfiguration: AppExtensionConfiguration {
    func accept(connection: NSXPCConnection) -> Bool {
        guard connection.responds(to: NSSelectorFromString("auditToken")) else { return false }
        var token = connection.auditToken
        let audit = withUnsafeBytes(of: &token) { Data($0) }
        var code: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: audit] as CFDictionary, [], &code) == errSecSuccess,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
              let code, let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        else { return false }

        let interface = NSXPCInterface(with: WallpaperExtensionXPCProtocol.self)
        let names = ["WallpaperIDXPC", "WallpaperCreationRequestXPC", "WallpaperUpdateRequestXPC",
                     "WallpaperRemoteContextXPC", "WallpaperSnapshotXPC", "WallpaperContentTypeSetXPC",
                     "WallpaperChoiceIDXPC", "WallpaperChoiceIDsXPC", "WallpaperExtensionChoiceRequestXPC",
                     "WallpaperDebugRequestXPC", "WallpaperMigrationVersionXPC", "WallpaperSettingsViewModelsXPC",
                     "AuditTokenXPC"]
        let types = NSMutableSet(array: [NSString.self, NSNumber.self, NSData.self, NSArray.self, NSDictionary.self, NSURL.self, NSError.self])
        for name in names { if let type = objc_getClass(name) { types.add(type) } }
        let classes = types as! Set<AnyHashable>
        let routes: [(Selector, Int, Bool)] = [
            (#selector(CanopyHost.acquire(withId:request:reply:)), 0, false),
            (#selector(CanopyHost.acquire(withId:request:reply:)), 1, false),
            (#selector(CanopyHost.acquire(withId:request:reply:)), 0, true),
            (#selector(CanopyHost.update(withId:request:reply:)), 0, false),
            (#selector(CanopyHost.update(withId:request:reply:)), 1, false),
            (#selector(CanopyHost.invalidate(withId:reply:)), 0, false),
            (#selector(CanopyHost.snapshot(withId:reply:)), 0, false),
            (#selector(CanopyHost.snapshot(withId:reply:)), 0, true),
            (#selector(CanopyHost.provideSettingsViewModels(withContentTypes:reply:)), 0, false),
            (#selector(CanopyHost.provideSettingsViewModels(withContentTypes:reply:)), 0, true),
            (#selector(CanopyHost.isChoiceDownloaded(with:reply:)), 0, false),
            (#selector(CanopyHost.selectedChoicesDidChange(for:reply:)), 0, false),
            (#selector(CanopyHost.handleNotification(withNamed:reply:)), 0, false),
            (#selector(CanopyHost.migrateSelectedChoice(for:reply:)), 0, false),
            (#selector(CanopyHost.canSkipShuffledContent(withId:reply:)), 0, false)
        ]
        for (selector, index, reply) in routes {
            interface.setClasses(classes, for: selector, argumentIndex: index, ofReply: reply)
        }
        let hostInterface = NSXPCInterface(with: WallpaperExtensionProxyXPCProtocol.self)
        hostInterface.setClasses(classes, for: #selector(WallpaperExtensionProxyXPCProtocol.updateSettingsViewModels(_:reply:)),
                                 argumentIndex: 0, ofReply: false)
        connection.exportedInterface = interface
        connection.exportedObject = CanopyHost()
        connection.remoteObjectInterface = hostInterface
        connection.resume()
        // WallpaperAgent can keep an empty catalog across restarts. Refresh it after the handshake.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak connection] in
            guard let models = CanopySettingsArchive.response(),
                  let host = connection?.remoteObjectProxyWithErrorHandler({ error in
                      log.error("Catalog connection failed: \(error.localizedDescription, privacy: .public)")
                  }) as? WallpaperExtensionProxyXPCProtocol else { return }
            host.updateSettingsViewModels(models) { error in
                if let error { log.error("Catalog update failed: \(error.localizedDescription, privacy: .public)") }
                else { log.notice("Published Vice City for desktop and screen saver") }
            }
        }
        log.notice("Connected Apple wallpaper host")
        return true
    }
}

private func property(_ name: String, in value: Any, depth: Int = 0) -> Any? {
    guard depth < 6 else { return nil }
    let members = Mirror(reflecting: value).children
    if let match = members.first(where: { $0.label == name }) { return match.value }
    for member in members {
        if let match = property(name, in: member.value, depth: depth + 1) { return match }
    }
    return nil
}

private func selectedSkyMode(in request: Any) -> CanopySkyMode? {
    guard let options = property("optionValues", in: request),
          let values = property("values", in: options) else { return nil }
    for entry in Mirror(reflecting: values).children {
        let fields = Mirror(reflecting: entry.value).children
        guard fields.first(where: { $0.label == "key" })?.value as? String == CanopySkyMode.optionID,
              let kind = fields.first(where: { $0.label == "value" })?.value,
              let picker = Mirror(reflecting: kind).children.first, picker.label == "picker",
              let id = property("id", in: picker.value) as? String else { continue }
        // Use the catalog default for a value saved by an earlier build.
        return CanopySkyMode(rawValue: id) ?? .system
    }
    return nil
}

private func scalarReply(_ type: String, field: String, value: UInt32) -> Any? {
    // Match the exact field and validate instance bounds before bridging the private boxed scalar.
    guard let cls = objc_getClass(type) as? AnyClass,
          let member = class_getInstanceVariable(cls, field),
          let object = class_createInstance(cls, 0) else { return nil }
    let offset = ivar_getOffset(member)
    guard offset >= MemoryLayout<UnsafeRawPointer>.size,
          offset + MemoryLayout<UInt32>.size <= class_getInstanceSize(cls)
    else { return nil }
    Unmanaged.passUnretained(object as AnyObject).toOpaque().advanced(by: offset).storeBytes(of: value, as: UInt32.self)
    return object
}

private func snapshotReply(_ image: IOSurfaceRef) -> Any? {
    guard let cls = objc_getClass("WallpaperSnapshotXPC") as? AnyClass,
          let member = class_getInstanceVariable(cls, "rawValue"),
          let object = class_createInstance(cls, 0)
    else { return nil }
    let offset = ivar_getOffset(member)
    guard offset >= MemoryLayout<UnsafeRawPointer>.size,
          offset + MemoryLayout<UnsafeRawPointer>.size <= class_getInstanceSize(cls)
    else { return nil }
    Unmanaged.passUnretained(object as AnyObject).toOpaque().advanced(by: offset)
        .storeBytes(of: Unmanaged.passRetained(image).toOpaque(), as: UnsafeMutableRawPointer.self)
    return object
}

final class CanopyHost: NSObject, WallpaperExtensionXPCProtocol {
    func acquire(withId id: Any?, request: Any?, reply: @escaping (Any?, Error?) -> Void) {
        DispatchQueue.main.async {
            guard let id, let request else { reply(nil, CanopyError.graphics); return }
            do { reply(try CanopyDesktop.shared.acquire(id: id, request: request), nil) }
            catch { log.error("Acquire failed \(String(describing: error), privacy: .public)"); reply(nil, error) }
        }
    }

    func update(withId id: Any?, request: Any?, reply: @escaping (Error?) -> Void) {
        DispatchQueue.main.async {
            CanopyDesktop.shared.update(id: id, request: request)
            reply(nil)
        }
    }

    func invalidate(withId id: Any?, reply: @escaping (Error?) -> Void) {
        DispatchQueue.main.async {
            CanopyDesktop.shared.invalidate(id: id)
            reply(nil)
        }
    }

    func snapshot(withId id: Any?, reply: @escaping (Any?, Error?) -> Void) {
        DispatchQueue.main.async {
            let output = CanopyDesktop.shared.display(for: id).flatMap { CanopyDesktop.shared.outputs[$0] }
            reply(output?.image.flatMap { snapshotReply($0) }, nil)
        }
    }

    func provideSettingsViewModels(withContentTypes types: Any?, reply: @escaping (Any?, Error?) -> Void) {
        reply(CanopySettingsArchive.response(), nil)
    }
    func addChoiceRequest(withChoiceRequest request: Any?, onBehalfOfProcess process: Any?, reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func removeChoiceRequest(withChoiceRequest request: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func selectedChoicesDidChange(for id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func invokeContextMenuAction(withMenuItemID item: Any?, groupItemID: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func isChoiceDownloaded(with id: Any?, reply: @escaping (NSNumber?, Error?) -> Void) { reply(true, nil) }
    func download(withChoiceID id: Any?, reply: @escaping (Error?) -> Void) -> Any? { reply(nil); return nil }
    func pauseDownload(for id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func cancelDownload(for id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func resumeDownload(for id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func removeDownload(for id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func migrateSelectedChoice(for id: Any?, reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func migrate(from: Any?, to: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func skipShuffledContent(withId id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func canSkipShuffledContent(withId id: Any?, reply: @escaping (Bool, Error?) -> Void) { reply(false, nil) }
    func handleDebugRequest(for request: Any?, reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func handleNotification(withNamed name: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
}

private final class CanopyDesktop {
    static let shared = CanopyDesktop()
    var outputs = [UInt32: CanopyOutput]()
    private var ids = [UUID: UInt32]()
    private var renderer: CanopyRenderer?
    private var running = false
    private var dark = false
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = DistributedNotificationCenter.default()
        let routes: [(String, Bool)] = [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false),
                                       ("com.apple.screensaver.didstart", true), ("com.apple.screensaver.willstop", false),
                                       ("com.apple.screensaver.didstop", false)]
        for (name, state) in routes {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                // Mode changes and unlock can arrive together. Both request the same uninterrupted ramp.
                self?.setRunning(state)
            })
        }
        observers.append(center.addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            self?.readAppearance()
        })
        // WindowServer can switch the active screens before WallpaperAgent sends new requests.
        CGDisplayRegisterReconfigurationCallback({ display, flags, _ in
            guard !flags.contains(.beginConfigurationFlag) else { return }
            DispatchQueue.main.async {
                CanopyDesktop.shared.outputs[display]?.refreshDisplay()
            }
        }, nil)
        readAppearance()
    }

    func invalidate(id: Any?) {
        guard let id, let uuid = property("id", in: id) as? UUID,
              let key = ids.removeValue(forKey: uuid), !ids.values.contains(key) else { return }
        // Desktop and lock screen may overlap on one output during a transition.
        outputs.removeValue(forKey: key)?.freeze()
    }

    func display(for id: Any?) -> UInt32? {
        guard let id, let key = property("id", in: id) as? UUID else { return nil }
        return ids[key]
    }

    func acquire(id: Any, request: Any) throws -> Any {
        let destination = property("destination", in: request) ?? request
        let display = property("directDisplayID", in: destination) as? UInt32 ?? CGMainDisplayID()
        let preview = property("isPreview", in: request) as? Bool ?? false
        let key = preview ? display | 0x80000000 : display
        let screen = screen(for: display)
        let size = property("size", in: destination) as? CGSize ?? screen?.frame.size ?? CGSize(width: 1280, height: 720)
        let scale = property("scaleFactor", in: destination) as? CGFloat ?? screen?.backingScaleFactor ?? 1

        if renderer == nil {
            guard let device = MTLCreateSystemDefaultDevice(), let resources = Bundle.main.resourceURL else { throw CanopyError.graphics }
            renderer = try CanopyRenderer(device: device, resources: resources)
        }
        guard let renderer else { throw CanopyError.graphics }
        let existing = outputs[key]
        // A request without picker values can reattach an existing desktop context.
        let sky = selectedSkyMode(in: request) ?? existing?.skyMode ?? .system
        let output: CanopyOutput
        if let existing, existing.layer.frame.size == size, existing.layer.contentsScale == scale {
            output = existing
            output.setSkyMode(sky)
        } else {
            outputs[key]?.freeze()
            output = try CanopyOutput(display: display, size: size, scale: scale, renderer: renderer,
                                      dark: dark, preview: preview, skyMode: sky)
            outputs[key] = output
        }
        let mode = property("presentationMode", in: request).map { String(describing: $0).lowercased() } ?? ""
        if !preview { output.setRunning(running || mode == "locked" || mode == "idle") }
        guard let reply = scalarReply("WallpaperRemoteContextXPC", field: "box", value: output.context.contextId) else {
            throw CanopyError.resource("Remote context reply")
        }
        if let uuid = property("id", in: id) as? UUID { ids[uuid] = key }
        log.notice("Acquired display=\(display) preview=\(preview) mode=\(mode, privacy: .public) skyMode=\(sky.rawValue, privacy: .public) context=\(output.context.contextId)")
        return reply
    }

    func update(id: Any?, request: Any?) {
        guard let request, let display = display(for: id) else { return }
        if let value = property("systemAppearance", in: request) {
            let name = String(describing: value).lowercased()
            if name.contains("dark") { setAppearance(true) }
            if name.contains("light") { setAppearance(false) }
        }
        if let output = outputs[display] {
            if let sky = selectedSkyMode(in: request) { output.setSkyMode(sky) }
        }
        let mode = property("presentationMode", in: request).map { String(describing: $0).lowercased() } ?? ""
        if display & 0x80000000 == 0 {
            if mode == "locked" || mode == "idle" { outputs[display]?.setRunning(true) }
            if mode == "default" || mode == "active" || mode == "desktop" { outputs[display]?.setRunning(false) }
        }
        log.notice("Update display=\(display) mode=\(mode, privacy: .public)")
    }

    private func readAppearance() {
        setAppearance(UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark")
    }

    private func setAppearance(_ appearance: Bool) {
        guard appearance != dark else { return }
        dark = appearance
        for output in outputs.values { output.setDark(dark) }
    }

    private func setRunning(_ state: Bool) {
        running = state
        for (key, output) in outputs where key & 0x80000000 == 0 {
            output.setRunning(state)
        }
    }
}

private final class CanopyOutput: NSObject {
    private static let slowdownDuration = 2.0

    private struct Buffer {
        let image: IOSurfaceRef
        let texture: MTLTexture

        init(device: MTLDevice, width: Int, height: Int) throws {
            let stride = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
            let props: [CFString: Any] = [kIOSurfaceWidth: width, kIOSurfaceHeight: height,
                                          kIOSurfaceBytesPerElement: 4, kIOSurfaceBytesPerRow: stride,
                                          kIOSurfaceAllocSize: stride * height, kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA]
            let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                 height: height, mipmapped: false)
            color.storageMode = .shared
            color.usage = .renderTarget
            guard let image = IOSurfaceCreate(props as CFDictionary),
                  let texture = device.makeTexture(descriptor: color, iosurface: image, plane: 0)
            else { throw CanopyError.graphics }
            self.image = image
            self.texture = texture
        }
    }

    let context: CAContext
    let layer = CALayer()
    private let renderer: CanopyRenderer
    private var buffers: [Buffer]
    private let attachments: CanopyAttachments
    private let display: UInt32
    private let phaseKey: String?
    private var clock: CVDisplayLink?
    private var ticks: DispatchSourceUserDataAdd?
    private var wantsAnimation = false
    private var frameWatchdog: Timer?
    private var slowdownTimer: Timer?
    private var idleSkyTimer: Timer?
    private var rendering: Set<IOSurfaceID> = []
    private var generation = 0
    private var submittedFrame = 0
    private var presentedFrame = 0
    private var cursor = 0
    private var speed = 0.0
    private var startSpeed = 0.0
    private var targetSpeed = 0.0
    private var speedStart = 0.0
    private var previousTime = 0.0
    private var presentedPhase: Double
    private var presentedAt = 0.0
    private var sampleStart = 0.0
    private var sampleFrames = 0
    private var sampleLongestInterval = 0.0
    private var refreshCount = 0
    private var sampleRefreshStart = 0
    private var sampleGPUTime = 0.0
    private var nativeGPULoad = 0.0
    private var halfRate = false
    private var changeWindows = 0
    private var dark: Bool
    private(set) var skyMode: CanopySkyMode
    private var clockSkyHour: Double?
    private var presentedSkyHour: Double?
    private(set) var image: IOSurfaceRef?
    private var phase: Double

    init(display: UInt32, size: CGSize, scale: CGFloat, renderer: CanopyRenderer,
         dark: Bool, preview: Bool, skyMode: CanopySkyMode = .system) throws {
        self.renderer = renderer
        self.display = display
        let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue()
        let key = uuid.map { "HeldPhase.\(CFUUIDCreateString(nil, $0) as String)" } ?? "HeldPhase.\(display)"
        phaseKey = preview ? nil : key
        phase = preview ? 13 : UserDefaults.standard.object(forKey: key) as? Double ?? 13
        presentedPhase = phase
        self.dark = dark
        self.skyMode = skyMode
        clockSkyHour = skyMode == .clock ? CanopySkyMode.localHour : nil
        let options: [String: Any] = ["displayId": display]
        guard let context = CAContext.perform(NSSelectorFromString("remoteContextWithOptions:"),
                                              with: options)?.takeUnretainedValue() as? CAContext,
              context.contextId != 0
        else { throw CanopyError.resource("Remote CAContext") }
        self.context = context

        let width = min(5120, max(2, Int((size.width * scale).rounded())))
        let height = max(2, Int((CGFloat(width) * size.height / max(size.width, 1)).rounded()))
        guard height <= 5120 else { throw CanopyError.graphics }
        attachments = try CanopyAttachments(renderer: renderer, width: width, height: height, displayScale: scale)
        // Two GPU frames can be queued while Core Animation keeps the current and previous surfaces.
        buffers = try (0..<4).map { _ in
            try Buffer(device: renderer.device, width: width, height: height)
        }
        super.init()
        layer.frame = CGRect(origin: .zero, size: size)
        layer.contentsScale = scale
        layer.contentsGravity = .resize
        layer.isOpaque = true
        context.layer = layer
        // WallpaperAgent keeps the previous context until acquire replies; supply a completed first frame.
        try render(wait: true)
        updateIdleSkyTimer()
    }

    deinit {
        stopDisplayLink()
        frameWatchdog?.invalidate()
        slowdownTimer?.invalidate()
        idleSkyTimer?.invalidate()
    }

    func setRunning(_ state: Bool) {
        wantsAnimation = state
        // The lock request can precede display activation. Keep watching until unlock,
        // even if Quartz temporarily removes this screen and sends no further callback.
        if !state {
            frameWatchdog?.invalidate()
            frameWatchdog = nil
        } else if frameWatchdog == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self, self.wantsAnimation else { return }
                self.refreshDisplay()
                guard self.targetSpeed > 0 else { return }
                let now = CACurrentMediaTime()
                guard now - max(self.presentedAt, self.speedStart) >= 1,
                      CGDisplayIsAsleep(self.display) == 0 else { return }

                // A sleep cycle can stall the display link or leave IOSurfaces retained by the compositor.
                // Resume from the last visible frame with a fresh link and a reusable surface.
                self.generation += 1
                self.phase = self.presentedPhase
                if self.skyMode == .clock { self.clockSkyHour = self.presentedSkyHour ?? self.clockSkyHour }
                self.startSpeed = self.speed
                self.speedStart = now
                self.previousTime = now
                self.startDisplayLink()
                log.notice("Restarted stalled animation display=\(self.display) context=\(self.context.contextId)")
                if self.rendering.count < 2 {
                    do { try self.render(wait: false, replaceRetainedSurface: true) }
                    catch { log.error("Screen saver recovery frame failed on display=\(self.display)") }
                }
            }
            frameWatchdog = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        refreshDisplay()
    }

    func refreshDisplay() {
        // Quartz can return -1 for a removed display. Only a positive value is active.
        guard CGDisplayIsActive(display) > 0 else {
            freeze()
            idleSkyTimer?.invalidate()
            idleSkyTimer = nil
            return
        }
        let goal = wantsAnimation ? 1.0 : 0.0
        guard targetSpeed != goal else {
            if !wantsAnimation, idleSkyTimer == nil { updateIdleSkyTimer() }
            return
        }
        slowdownTimer?.invalidate()
        slowdownTimer = nil
        startSpeed = speed
        targetSpeed = goal
        speedStart = CACurrentMediaTime()
        previousTime = speedStart
        if wantsAnimation {
            if clock == nil { startDisplayLink() }
            log.notice("Starting display=\(self.display) context=\(self.context.contextId)")
        } else if clock != nil {
            log.notice("Slowing display=\(self.display) context=\(self.context.contextId) scene=\(self.presentedPhase)")
            // After sleep the display link can stop delivering frames before the slowdown completes.
            // Give the final GPU frame time to present, then restore idle updates if it never arrives.
            let timer = Timer(timeInterval: Self.slowdownDuration + 0.25, repeats: false) { [weak self] _ in
                guard let self, self.clock != nil, self.targetSpeed == 0 else { return }
                self.freeze()
                self.clockSkyHour = self.skyMode == .clock ? CanopySkyMode.localHour : nil
                do { try self.render(wait: true) }
                catch { log.error("Desktop redraw after stalled slowdown failed on display=\(self.display)") }
            }
            slowdownTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            freeze()
        }
        updateIdleSkyTimer()
    }

    private func startDisplayLink() {
        stopDisplayLink()
        sampleStart = 0
        sampleFrames = 0
        sampleLongestInterval = 0
        refreshCount = 0
        sampleRefreshStart = 0
        sampleGPUTime = 0
        nativeGPULoad = 0
        halfRate = false
        changeWindows = 0
        presentedAt = 0
        // NSScreen.screens may still list the old dock in a long-lived wallpaper extension.
        // Bind to the host's actual display ID and coalesce refreshes while the main queue is busy.
        var link: CVDisplayLink?
        guard CVDisplayLinkCreateWithCGDisplay(display, &link) == kCVReturnSuccess, let link else {
            log.error("Could not create display link for display=\(self.display)")
            return
        }
        let source = DispatchSource.makeUserDataAddSource(queue: .main)
        source.setEventHandler { [weak self, weak link] in
            guard let self, let link, self.clock === link else { return }
            // Count coalesced refreshes too. Skip before encoding and keep camera time continuous.
            self.refreshCount += Int(self.ticks?.data ?? 1)
            if self.halfRate && !self.refreshCount.isMultiple(of: 2) { return }
            self.tick()
        }
        source.activate()
        guard CVDisplayLinkSetOutputHandler(link, { _, _, _, _, _ in
            source.add(data: 1)
            return kCVReturnSuccess
        }) == kCVReturnSuccess, CVDisplayLinkStart(link) == kCVReturnSuccess else {
            source.cancel()
            log.error("Could not start display link for display=\(self.display)")
            return
        }
        clock = link
        ticks = source
    }

    private func stopDisplayLink() {
        if let clock { CVDisplayLinkStop(clock) }
        clock = nil
        ticks?.cancel()
        ticks = nil
    }

    func freeze() {
        guard clock != nil || speed != 0 || targetSpeed != 0 else { return }
        // A GPU frame still in flight belongs to the previous presentation and must not replace the visible frame.
        generation += 1
        slowdownTimer?.invalidate()
        slowdownTimer = nil
        stopDisplayLink()
        speed = 0
        targetSpeed = 0
        phase = presentedPhase
        if skyMode == .clock { clockSkyHour = presentedSkyHour ?? clockSkyHour }
        if let phaseKey { UserDefaults.standard.set(presentedPhase, forKey: phaseKey) }
        updateIdleSkyTimer()
        log.notice("Desktop holding display=\(self.display) context=\(self.context.contextId) scene=\(self.presentedPhase)")
    }

    func setDark(_ value: Bool) {
        guard value != dark else { return }
        dark = value
        if clock == nil, skyMode == .system { try? render(wait: true) }
    }

    func setSkyMode(_ value: CanopySkyMode) {
        guard value != skyMode else { return }
        // A frame queued for the previous palette must not appear after the picker changes.
        generation += 1
        clockSkyHour = value == .clock ? CanopySkyMode.localHour : nil
        skyMode = value
        if clock == nil { try? render(wait: true) }
        updateIdleSkyTimer()
        log.notice("Set sky display=\(self.display) skyMode=\(value.rawValue, privacy: .public)")
    }

    private func updateIdleSkyTimer() {
        idleSkyTimer?.invalidate()
        idleSkyTimer = nil
        guard skyMode == .clock, clock == nil, targetSpeed == 0, CGDisplayIsActive(display) > 0 else { return }
        // The desktop holds the exact camera phase. Refresh only clock-driven lighting when it changes.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.refreshClockSky(at: CanopySkyMode.localHour)
        }
        timer.tolerance = 4
        idleSkyTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func refreshClockSky(at hour: Double) {
        guard skyMode == .clock, clock == nil, targetSpeed == 0, CGDisplayIsActive(display) > 0 else { return }
        clockSkyHour = hour
        if let presentedSkyHour, !CanopyRenderer.clockSkyChanged(since: presentedSkyHour, at: hour) {
            self.presentedSkyHour = hour
            return
        }
        try? render(wait: true)
    }

    private func tick() {
        guard rendering.count < 2 else { return }
        let now = CACurrentMediaTime()
        let elapsed = max(0, now - speedStart)
        let duration = targetSpeed == 0 ? Self.slowdownDuration : 1.2
        let fraction = min(1, elapsed / duration)
        let previousSpeed = speed
        let eased = fraction * fraction * (3 - 2 * fraction)
        speed = startSpeed + (targetSpeed - startSpeed) * eased
        let step = max(0, min(0.06, now - previousTime))
        phase = (phase + step * (previousSpeed + speed) / 2)
            .truncatingRemainder(dividingBy: CanopyRenderer.loopDuration)
        if let shownHour = clockSkyHour, skyMode == .clock {
            // Catch up to the local clock from the held frame by the shortest path across midnight.
            let difference = (CanopySkyMode.localHour - shownHour + 36).truncatingRemainder(dividingBy: 24) - 12
            clockSkyHour = (shownHour + difference * min(1, step / 0.32) + 24).truncatingRemainder(dividingBy: 24)
        }
        previousTime = now
        do {
            try render(wait: false)
        } catch { log.error("Render failed on display=\(self.display)") }
    }

    private func render(wait: Bool, replaceRetainedSurface: Bool = false) throws {
        // The remote compositor can hold a surface for multiple refreshes. Skip it even after the ring wraps.
        let available = (0..<buffers.count).lazy.map { (self.cursor + $0) % self.buffers.count }.filter {
            let surface = self.buffers[$0].image
            return surface !== self.image && !self.rendering.contains(IOSurfaceGetID(surface))
        }
        let index: Int
        if let reusable = available.first(where: { !IOSurfaceIsInUse(buffers[$0].image) }) {
            index = reusable
        } else if wait || replaceRetainedSurface, let replacement = available.first {
            // Still frames and stall recovery must be able to present even while the compositor retains old surfaces.
            index = replacement
            let texture = buffers[index].texture
            buffers[index] = try Buffer(device: renderer.device, width: texture.width, height: texture.height)
        } else {
            return
        }
        let next = buffers[index]
        cursor = (index + 1) % buffers.count
        let pass = attachments.renderPass(for: next.texture)
        guard let command = renderer.queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { throw CanopyError.graphics }
        let framePhase = phase
        let frameSkyHour = clockSkyHour
        renderer.encode(encoder, attachments: attachments, time: framePhase, dark: dark, skyMode: skyMode, skyHour: frameSkyHour,
                        width: next.texture.width, height: next.texture.height)
        encoder.endEncoding()
        submittedFrame += 1
        let frame = submittedFrame
        if wait {
            command.commit()
            command.waitUntilCompleted()
            if let error = command.error { throw error }
            present(next.image, phase: framePhase, skyHour: frameSkyHour, frame: frame)
            CATransaction.flush()
        } else {
            let surfaceID = IOSurfaceGetID(next.image)
            rendering.insert(surfaceID)
            let renderGeneration = generation
            let stopAfterFrame = targetSpeed == 0 && speed == 0
            let rampStart = speedStart
            command.addCompletedHandler { [weak self] completed in
                let visible = completed.status == .completed
                let gpuTime = max(0, completed.gpuEndTime - completed.gpuStartTime)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.rendering.remove(surfaceID)
                    guard self.generation == renderGeneration, visible, frame > self.presentedFrame else { return }
                    self.sampleGPUTime += gpuTime
                    self.present(next.image, phase: framePhase, skyHour: frameSkyHour, frame: frame)
                    // Finish on the rendered end of this ramp, even with multiple GPU frames in flight.
                    if stopAfterFrame, self.speedStart == rampStart { self.freeze() }
                }
            }
            command.commit()
        }
    }

    private func present(_ next: IOSurfaceRef, phase: Double, skyHour: Double?, frame: Int) {
        image = next
        presentedPhase = phase
        presentedSkyHour = skyHour
        presentedFrame = frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = next
        CATransaction.commit()
        guard clock != nil else { return }
        let now = CACurrentMediaTime()
        if sampleStart == 0 { sampleStart = now }
        if presentedAt > 0 { sampleLongestInterval = max(sampleLongestInterval, now - presentedAt) }
        presentedAt = now
        sampleFrames += 1
        let elapsed = now - sampleStart
        if elapsed >= 2 {
            let fps = Int((Double(sampleFrames - 1) / elapsed).rounded())
            let gap = Int((sampleLongestInterval * 1000).rounded())
            let refreshes = refreshCount - sampleRefreshStart
            let hz = Double(refreshes) / elapsed
            // Estimate the cost at full refresh even when skipping frames. Otherwise the
            // savings from halving the rate would immediately trigger a return to full speed.
            nativeGPULoad = sampleGPUTime / elapsed * Double(refreshes) / Double(sampleFrames - 1)
            let demand = CanopyDesktop.shared.outputs.values.reduce(0.0) { total, output in
                guard output.targetSpeed > 0, now - output.presentedAt < 1 else { return total }
                return total + output.nativeGPULoad
            }
            if wantsAnimation {
                // Two busy windows to save power, five light ones to restore full refresh.
                // Only halve high-refresh displays: keep ordinary 60 Hz panels at native speed.
                let missed = Double(sampleFrames - 1) < Double(refreshes) * 0.90
                let change = halfRate ? demand < 0.10 : (demand > 0.16 || missed)
                changeWindows = change ? changeWindows + 1 : 0
                if hz < 115 {
                    halfRate = false
                    changeWindows = 0
                } else if changeWindows >= (halfRate ? 5 : 2) {
                    halfRate.toggle()
                    changeWindows = 0
                }
            }
            let divisor = halfRate ? 2 : 1
            let estimatedPercent = Int((demand * 100).rounded())
            log.notice("Rendered display=\(self.display) context=\(self.context.contextId) fps=\(fps) maxIntervalMs=\(gap) nativeGPUPercent=\(estimatedPercent) nextDivisor=\(divisor)")
            sampleStart = now
            sampleRefreshStart = refreshCount
            sampleGPUTime = 0
            sampleFrames = 1
            sampleLongestInterval = 0
        }
    }
}
