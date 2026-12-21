// NotchBlack — a tiny TopNotch-style app.
// Copies your wallpaper with a black strip the height of the menu bar and sets
// that copy as your desktop picture, so the notch blends into a black menu bar.

import AppKit
import ApplicationServices
import CryptoKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let toggleItem = NSMenuItem(title: "Hide Notch", action: #selector(toggleHide), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private let infoItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let cornersItem = NSMenuItem(title: "Round Corners", action: nil, keyEquivalent: "")
    private let cornerSizes: [(String, CGFloat)] = [("Off", 0), ("Small", 8), ("Medium", 12), ("Large", 18)]
    private var cornerWindows: [NSWindow] = []
    private var cornerSignature = ""
    private let menusItem = NSMenuItem(title: "Hide App Menus", action: #selector(toggleMenus), keyEquivalent: "")
    private let axItem = NSMenuItem(title: "", action: #selector(openAccessibility), keyEquivalent: "")
    private var lastIconCount = -1
    private let iconsItem = NSMenuItem(title: "Hide Menu Bar Icons", action: #selector(toggleIcons), keyEquivalent: "")
    private var menuCovers: [(window: NSWindow, bar: NSRect, screen: NSScreen, side: Side)] = []
    private var menuCoverSignature = ""
    private var hoverTimer: Timer?
    private let fadeItem = NSMenuItem(title: "Fade Menu Bar in Full Screen", action: #selector(toggleFade), keyEquivalent: "")
    private var fullScreenCovers: [(window: NSWindow, bar: NSRect, screen: NSScreen)] = []
    private var fullScreenSignature = ""
    private var fullScreenTimer: Timer?
    private let ownIconItem = NSMenuItem(title: "Hide This Icon After 30 Seconds", action: #selector(toggleOwnIcon), keyEquivalent: "")
    private var ownIconTimer: Timer?
    private var inFullScreen = false
    private var stripScreens = Set<String>() // notched screens whose desktop already shows the black strip
    private var storeChecked: Date?
    private var fullScreenChecked = Date.distantPast
    private var menuBarOwnerObservation: NSKeyValueObservation?
    private var timer: Timer?
    private let defaults = UserDefaults.standard
    private var observed: [String: (key: String, time: Date)] = [:]
    private var inFlight = Set<String>()
    private var retryAfter: [String: Date] = [:]
    private var statusText = "Reading wallpaper selection…"
    private var askedForCapture = false
    private let captureItem = NSMenuItem(title: "Allow wallpaper capture…", action: #selector(allowCapture), keyEquivalent: "")

    private struct SavedPicture: Codable {
        let selection: WallpaperSelection
        let cleanURL: URL
        let decorated: Bool
        let renderKey: String
    }

    private var saved: [String: SavedPicture] {
        get { defaults.data(forKey: "savedPictures").flatMap { try? JSONDecoder().decode([String: SavedPicture].self, from: $0) } ?? [:] }
        set { if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: "savedPictures") } }
    }

    private var enabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    private var cornerRadius: CGFloat {
        get { CGFloat(defaults.object(forKey: "cornerRadius") as? Double ?? 12) }
        set { defaults.set(Double(newValue), forKey: "cornerRadius") }
    }

    private var hideMenus: Bool {
        get { defaults.bool(forKey: "hideMenus") }
        set { defaults.set(newValue, forKey: "hideMenus") }
    }

    private var hideIcons: Bool {
        get { defaults.bool(forKey: "hideIcons") }
        set { defaults.set(newValue, forKey: "hideIcons") }
    }

    private var fadeFullScreen: Bool {
        get { defaults.object(forKey: "fadeFullScreen") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "fadeFullScreen") }
    }

    private var hideOwnIcon: Bool {
        get { defaults.bool(forKey: "hideOwnIcon") }
        set { defaults.set(newValue, forKey: "hideOwnIcon") }
    }

    private let outputDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("NotchBlack", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "rectangle.tophalf.filled", accessibilityDescription: "NotchBlack") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "▀"
            }
        }

        let menu = NSMenu()
        menu.delegate = self
        toggleItem.target = self
        loginItem.target = self
        infoItem.isEnabled = false
        let cornersMenu = NSMenu()
        for (i, (title, _)) in cornerSizes.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(pickCorners(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            cornersMenu.addItem(item)
        }
        cornersItem.submenu = cornersMenu

        menu.addItem(toggleItem)
        menu.addItem(cornersItem)
        menusItem.target = self
        menu.addItem(menusItem)
        iconsItem.target = self
        menu.addItem(iconsItem)
        fadeItem.target = self
        menu.addItem(fadeItem)
        axItem.target = self
        menu.addItem(axItem)
        menu.addItem(loginItem)
        ownIconItem.target = self
        menu.addItem(ownIconItem)
        menu.addItem(.separator())
        menu.addItem(infoItem)
        captureItem.target = self
        captureItem.isHidden = true
        menu.addItem(captureItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit NotchBlack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        showOwnIcon()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(somethingChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        ws.addObserver(self, selector: #selector(somethingChanged(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(frontAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(somethingChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Catch wallpaper changes made in System Settings.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        // A new choice in System Settings shows Apple's own wallpaper at once. Notice it quickly,
        // so the corners and covers don't sit on a menu bar that isn't black yet.
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkStore() }

        refresh()

        menuBarOwnerObservation = NSWorkspace.shared.observe(\.menuBarOwningApplication) { [weak self] _, _ in
            DispatchQueue.main.async { self?.frontAppChanged(Notification(name: .init("menuBarOwner"))) }
        }

        if hideMenus || hideIcons { askForAccessibility() }
    }

    /// Opening NotchBlack again (Finder, Spotlight, Launchpad) brings a hidden icon back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showOwnIcon()
        return false
    }

    func menuDidClose(_ menu: NSMenu) {
        showOwnIcon() // start counting again once the menu is closed
    }

    /// Shows the menu bar icon and, if asked to, hides it again after a while.
    private func showOwnIcon() {
        ownIconTimer?.invalidate()
        ownIconTimer = nil
        // macOS remembers a hidden status item across launches: always start visible.
        statusItem.isVisible = true
        guard hideOwnIcon else { return }
        ownIconTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            self?.statusItem.isVisible = false
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        ownIconTimer?.invalidate() // never hide the icon under an open menu
        ownIconItem.state = hideOwnIcon ? .on : .off
        toggleItem.state = enabled ? .on : .off
        cornersItem.isEnabled = enabled
        menusItem.isEnabled = enabled
        menusItem.state = hideMenus ? .on : .off
        iconsItem.isEnabled = enabled
        iconsItem.state = hideIcons ? .on : .off
        fadeItem.isEnabled = enabled
        fadeItem.state = fadeFullScreen ? .on : .off
        if AXIsProcessTrusted() {
            axItem.title = lastIconCount >= 0 ? "Accessibility: on · \(lastIconCount) icons found" : "Accessibility: on"
        } else {
            axItem.title = "Accessibility: off, click to fix"
        }
        for item in cornersItem.submenu?.items ?? [] {
            item.state = cornerSizes[item.tag].1 == cornerRadius ? .on : .off
        }
        let status = SMAppService.mainApp.status
        loginItem.state = status == .enabled ? .on : .off
        loginItem.title = status == .requiresApproval ? "Launch at Login (approve in System Settings)" : "Launch at Login"
    }

    @objc private func somethingChanged(_ n: Notification) {
        // Give macOS a moment to settle after a space switch / display change.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
    }

    // MARK: - Menu actions

    @objc private func toggleHide() {
        enabled.toggle()
        observed.removeAll()
        retryAfter.removeAll()
        refresh()
    }

    @objc private func toggleMenus() {
        hideMenus.toggle()
        if hideMenus { askForAccessibility() }
        updateMenuCovers()
    }

    @objc private func toggleIcons() {
        hideIcons.toggle()
        if hideIcons { askForAccessibility() }
        updateMenuCovers()
    }

    @objc private func toggleFade() {
        fadeFullScreen.toggle()
        if fadeFullScreen { askForAccessibility() }
        updateFullScreenCovers()
    }

    @objc private func toggleOwnIcon() {
        hideOwnIcon.toggle()
        showOwnIcon()
        guard hideOwnIcon else { return }
        let alert = NSAlert()
        alert.messageText = "The icon will hide after 30 seconds"
        alert.informativeText = "NotchBlack keeps running. To get the icon back, open NotchBlack again from Applications or Spotlight."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func pickCorners(_ sender: NSMenuItem) {
        cornerRadius = cornerSizes[sender.tag].1
        updateCorners()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "Move NotchBlack to your Applications folder and try again.\n\n\(error.localizedDescription)"
            alert.runModal()
        }
    }

    // MARK: - Core

    private func refresh() {
        for screen in NSScreen.screens where screen.safeAreaInsets.top > 0 {
            updateWallpaper(on: screen)
        }
        updateOverlays()
        fullScreenChecked = .distantPast // a space or app change: look again now
        layoutMenuCovers() // catches menus that change while an app is open
        infoItem.title = statusText
    }

    /// Corners and covers only make sense on a black menu bar: draw them only on screens
    /// whose desktop is already the picture with the strip.
    private func updateOverlays() {
        stripScreens = Set(NSScreen.screens.filter(hasStrip).map(screenID))
        updateCorners()
        updateMenuCovers()
        updateFullScreenCovers()
    }

    private func hasStrip(_ screen: NSScreen) -> Bool {
        guard enabled, screen.safeAreaInsets.top > 0,
              let url = WallpaperSelection.current(for: screen)?.sourceURL, isGenerated(url) else { return false }
        return saved[url.path]?.decorated == true
    }

    private func stripped(_ screens: [NSScreen]) -> [NSScreen] {
        screens.filter { stripScreens.contains(screenID($0)) }
    }

    @objc private func allowCapture() {
        if !CGRequestScreenCaptureAccess(), let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(settings)
        }
        retryAfter.removeAll()
        refresh()
    }

    private func checkStore() {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard let date, date != storeChecked else { return }
        let first = storeChecked == nil
        storeChecked = date
        if !first { updateOverlays() }
    }

    private func updateWallpaper(on screen: NSScreen) {
        guard let current = WallpaperSelection.current(for: screen) else {
            statusText = "Waiting for the current wallpaper"
            return
        }
        let scope = current.scopeKey
        guard !inFlight.contains(scope) else { return }
        let currentURL = current.sourceURL
        let generated = currentURL.map(isGenerated) ?? false
        let previous = currentURL.flatMap { generated ? saved[$0.path] : nil }
        if !enabled && !generated {
            statusText = "Off"
            return
        }

        let source: WallpaperSelection
        if let previous, let original = previous.selection.refreshed(for: screen, currentCopy: current) {
            source = original
        } else if generated {
            // Migrate old records only when their source was a real picture. Version 1.0
            // recorded a fallback desktop URL for many unrelated native wallpapers.
            guard let path = currentURL?.path,
                  let originalPath = defaults.dictionary(forKey: "originals")?[path] as? String,
                  let original = WallpaperSelection.legacyImage(URL(fileURLWithPath: originalPath),
                                                               display: current.displayKey, space: current.spaceID) else {
                statusText = "Select your original wallpaper in System Settings"
                return
            }
            source = original
        } else {
            source = current
        }
        if !enabled, source.provider == "com.apple.wallpaper.choice.image", let url = source.sourceURL {
            statusText = setWallpaper(url, on: screen) ? "Off" : "Couldn’t restore the wallpaper"
            updateOverlays()
            return
        }

        let size = pixelSize(screen)
        let fileDate = source.sourceURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        let identity = [source.key, String(size.w), String(size.h), String(Double(menuBarHeight(screen))),
                        String(fileDate?.timeIntervalSince1970 ?? 0)].joined(separator: "|")
        let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        if let previous, previous.decorated == enabled, previous.renderKey == digest {
            statusText = enabled ? "Menu bar is black" : "Off"
            return
        }
        let wanted = current.key + "|" + digest + "|" + String(enabled)
        if observed[scope]?.key != wanted {
            observed[scope] = (wanted, Date())
            retryAfter[scope] = nil
            captureItem.isHidden = true
            return
        }
        guard let sample = observed[scope], Date().timeIntervalSince(sample.time) >= 1,
              Date() >= (retryAfter[scope] ?? .distantPast) else { return }

        let decorate = enabled
        inFlight.insert(scope)
        Task { @MainActor in
            defer { self.inFlight.remove(scope) }
            func stillSelected() -> Bool {
                guard self.enabled == decorate, let latest = WallpaperSelection.current(for: screen) else { return false }
                return latest.isSameChoice(as: current) && source.refreshed(for: screen)?.key == source.key
            }
            do {
                let clean = self.outputDir.appendingPathComponent("wallpaper-" + digest + ".png")
                let output = decorate ? self.outputDir.appendingPathComponent("notch-" + digest + ".png") : clean
                if !FileManager.default.fileExists(atPath: output.path) || !FileManager.default.fileExists(atPath: clean.path) {
                    let image: NSImage
                    if let fromProvider = await source.renderedImage() {
                        image = fromProvider
                    } else if let previous, previous.selection.variant == source.variant, let storedImage = NSImage(contentsOf: previous.cleanURL) {
                        image = storedImage
                    } else {
                        // A missing image or downloading aerial leaves the previous picture visible.
                        // Only snapshot a wallpaper that macOS draws live and has no picture of.
                        guard !generated, source.needsCapture,
                              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                            throw CocoaError(.fileReadUnknown)
                        }
                        if !CGPreflightScreenCaptureAccess() {
                            // Ask once, only when such a wallpaper is chosen; the menu item asks again later.
                            if !self.askedForCapture {
                                self.askedForCapture = true
                                CGRequestScreenCaptureAccess()
                            }
                            throw WallpaperSnapshot.Failure.permissionRequired
                        }
                        guard stillSelected() else { return }
                        image = try await WallpaperSnapshot.capture(for: id.uint32Value)
                    }
                    // The selection can change during decoding or capture. Never cache
                    // the new wallpaper's pixels under the previous wallpaper's key.
                    guard stillSelected() else { return }
                    guard self.render(image: image, screen: screen, to: clean, decorate: false,
                                      stretch: source.provider == "com.apple.wallpaper.choice.aerials") else { throw CocoaError(.fileWriteUnknown) }
                    if decorate {
                        guard self.render(image: image, screen: screen, to: output, decorate: true,
                                          stretch: source.provider == "com.apple.wallpaper.choice.aerials") else { throw CocoaError(.fileWriteUnknown) }
                    }
                }
                // Rendering can outlive the selection.
                guard stillSelected() else { return }
                var records = self.saved
                records[clean.path] = SavedPicture(selection: source, cleanURL: clean, decorated: false, renderKey: digest)
                records[output.path] = SavedPicture(selection: source, cleanURL: clean, decorated: decorate, renderKey: digest)
                self.saved = records
                guard self.setWallpaper(output, on: screen) else { throw CocoaError(.fileWriteUnknown) }
                self.prunePictures(keeping: [output.path, clean.path])
                self.retryAfter[scope] = Date(timeIntervalSinceNow: 5)
                self.captureItem.isHidden = true
                self.statusText = decorate ? "Menu bar is black" : "Off"
                self.updateOverlays()
            } catch {
                let missingPermission = (error as? WallpaperSnapshot.Failure) == .permissionRequired
                self.captureItem.isHidden = !missingPermission
                self.statusText = missingPermission ? "This wallpaper needs screen recording access" : "Couldn’t apply the notch strip"
                self.retryAfter[scope] = Date(timeIntervalSinceNow: 15)
            }
            self.infoItem.title = self.statusText
        }
    }

    // Store at most thirty recent image pairs in addition to pictures still in use
    // by other displays or Spaces. Clean images also serve as the off-state desktop.
    private func prunePictures(keeping current: Set<String>) {
        var records = saved
        let groups = Dictionary(grouping: records.keys, by: { records[$0]!.cleanURL.path })
        guard groups.count > 30, let configured = WallpaperSelection.configuredImagePaths() else { return }
        let protected = configured.union(current)
        func modified(_ path: String) -> Date {
            (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        let byRecency = groups.keys.sorted { modified($0) > modified($1) }
        for clean in byRecency.dropFirst(30) {
            guard let paths = groups[clean], protected.isDisjoint(with: paths) else { continue }
            for path in paths {
                let url = URL(fileURLWithPath: path)
                guard isGenerated(url), url.pathExtension == "png" else { continue }
                if !FileManager.default.fileExists(atPath: path) || (try? FileManager.default.removeItem(at: url)) != nil {
                    records.removeValue(forKey: path)
                }
            }
        }
        saved = records
    }

    private func render(image src: NSImage, screen: NSScreen, to output: URL, decorate: Bool, stretch: Bool) -> Bool {
        // Use the image's real pixel size, not its point size.
        var sw = src.size.width, sh = src.size.height
        if let best = src.representations.max(by: { $0.pixelsWide < $1.pixelsWide }), best.pixelsWide > 0 {
            sw = CGFloat(best.pixelsWide); sh = CGFloat(best.pixelsHigh)
        }
        guard sw > 0, sh > 0 else { return false }

        let (w, h) = pixelSize(screen)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        rep.size = NSSize(width: w, height: h) // draw in pixel units

        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high

        let canvas = NSRect(x: 0, y: 0, width: w, height: h)
        NSColor.black.setFill()
        canvas.fill()

        // Fill the screen like macOS does by default (scale to fill, centered).
        let s = max(CGFloat(w) / sw, CGFloat(h) / sh)
        let dw = stretch ? CGFloat(w) : sw * s, dh = stretch ? CGFloat(h) : sh * s
        src.draw(in: NSRect(x: (CGFloat(w) - dw) / 2, y: (CGFloat(h) - dh) / 2, width: dw, height: dh),
                 from: .zero, operation: .copy, fraction: 1)

        // The black strip. +1pt so there's never a hairline of wallpaper showing.
        let bar = (menuBarHeight(screen) + 1) * screen.backingScaleFactor
        if decorate {
            NSColor.black.setFill()
            NSRect(x: 0, y: CGFloat(h) - bar, width: CGFloat(w), height: bar).fill()
        }

        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do { try data.write(to: output, options: .atomic); return true } catch { return false }
    }

    private func setWallpaper(_ url: URL, on screen: NSScreen) -> Bool {
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: true,
        ]
        do {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Rounded corners

    /// Small click-through black windows that round off the area just below the menu bar.
    private func updateCorners() {
        let r = enabled ? cornerRadius : 0
        let screens = stripped(NSScreen.screens)
        let sig = "\(r)|" + screens.map { "\($0.frame)|\(menuBarHeight($0))" }.joined(separator: ";")
        guard sig != cornerSignature else { return }
        cornerSignature = sig

        cornerWindows.forEach { $0.orderOut(nil) }
        cornerWindows.removeAll()
        guard r > 0 else { return }

        for screen in screens {
            let top = screen.frame.maxY - menuBarHeight(screen)
            for left in [true, false] {
                let x = left ? screen.frame.minX : screen.frame.maxX - r
                let w = NSWindow(contentRect: NSRect(x: x, y: top - r, width: r, height: r),
                                 styleMask: .borderless, backing: .buffered, defer: false)
                w.isOpaque = false
                w.backgroundColor = .clear
                w.hasShadow = false
                w.ignoresMouseEvents = true
                w.isReleasedWhenClosed = false
                w.level = .statusBar
                // All desktops, but not inside full-screen apps (no menu bar there).
                w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                w.contentView = CornerView(radius: r, left: left)
                w.orderFrontRegardless()
                cornerWindows.append(w)
            }
        }
    }

    // MARK: - Hide app menus and menu bar icons

    private enum Side { case left, right }

    /// Black, click-through strips in the menu bar:
    /// left  = over the app menus (File, Edit…), between the app name and the notch;
    /// right = over the menu bar icons, between the notch and Control Center/clock.
    /// Each one fades out while the pointer is in the menu bar on its side of the notch.
    private func updateMenuCovers() {
        var sides: [Side] = []
        if enabled && hideMenus { sides.append(.left) }
        if enabled && hideIcons { sides.append(.right) }
        let screens = stripped(NSScreen.screens)
        let sig = "\(sides)|" + screens.map { "\($0.frame)|\(menuBarHeight($0))" }.joined(separator: ";")
        guard sig != menuCoverSignature else { return }
        menuCoverSignature = sig

        menuCovers.forEach { $0.window.orderOut(nil) }
        menuCovers.removeAll()
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard !sides.isEmpty else { return }

        for screen in screens {
            let h = menuBarHeight(screen)
            let bar = NSRect(x: screen.frame.minX, y: screen.frame.maxY - h, width: screen.frame.width, height: h)
            for side in sides {
                let rect = menuCoverRect(screen: screen, bar: bar, side: side)
                let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
                w.isOpaque = true
                w.backgroundColor = .black
                w.hasShadow = false
                w.ignoresMouseEvents = true // clicks still reach what's underneath
                w.isReleasedWhenClosed = false
                // Just above the menu bar; open menus draw higher still, so they stay visible.
                w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
                w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                w.orderFrontRegardless()
                menuCovers.append((w, bar, screen, side))
            }
        }

        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let p = NSEvent.mouseLocation
            for cover in self.menuCovers {
                let inBar = cover.bar.insetBy(dx: 0, dy: -2).contains(p)
                let onSide: Bool
                switch cover.side {
                case .left:
                    onSide = p.x < (cover.screen.auxiliaryTopLeftArea?.maxX ?? cover.bar.midX)
                case .right:
                    onSide = p.x > (cover.screen.auxiliaryTopRightArea?.minX ?? cover.bar.midX)
                }
                let target: CGFloat = (inBar && onSide) ? 0 : 1
                if cover.window.alphaValue != target {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.15
                        cover.window.animator().alphaValue = target
                    }
                }
            }
        }
    }

    // MARK: - Fade the menu bar in full screen

    /// In a full-screen app the whole menu bar (Apple logo, app name, menus, icons) goes black,
    /// and fades back in while the pointer is in it. On desktops this cover stays invisible.
    private func updateFullScreenCovers() {
        let on = enabled && fadeFullScreen
        let screens = stripped(NSScreen.screens)
        let sig = "\(on)|" + screens.map { "\($0.frame)|\(menuBarHeight($0))" }.joined(separator: ";")
        guard sig != fullScreenSignature else { return }
        fullScreenSignature = sig

        fullScreenCovers.forEach { $0.window.orderOut(nil) }
        fullScreenCovers.removeAll()
        fullScreenTimer?.invalidate()
        fullScreenTimer = nil
        guard on else { return }

        for screen in screens {
            let h = menuBarHeight(screen)
            let bar = NSRect(x: screen.frame.minX, y: screen.frame.maxY - h, width: screen.frame.width, height: h)
            let w = NSWindow(contentRect: bar, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = true
            w.backgroundColor = .black
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            // Unlike the other covers, this one also goes into full-screen spaces.
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.alphaValue = 0
            w.orderFrontRegardless()
            fullScreenCovers.append((w, bar, screen))
        }

        fullScreenTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Asking the front app costs more than reading the pointer: twice a second is enough.
            if Date().timeIntervalSince(self.fullScreenChecked) > 0.5 {
                self.inFullScreen = self.frontWindowIsFullScreen()
                self.fullScreenChecked = Date()
            }
            let p = NSEvent.mouseLocation
            for cover in self.fullScreenCovers {
                let inBar = cover.bar.insetBy(dx: 0, dy: -2).contains(p)
                let target: CGFloat = self.inFullScreen && !inBar ? 1 : 0
                if cover.window.alphaValue != target {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.2
                        cover.window.animator().alphaValue = target
                    }
                }
            }
        }
    }

    /// Whether the front app's window is in full screen, read via Accessibility.
    private func frontWindowIsFullScreen() -> Bool {
        guard AXIsProcessTrusted(), let app = menuBarApp() else { return false }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.2)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef, CFGetTypeID(winRef) == AXUIElementGetTypeID() else { return false }
        var full: CFTypeRef?
        guard AXUIElementCopyAttributeValue(winRef as! AXUIElement, "AXFullScreen" as CFString, &full) == .success else { return false }
        return (full as? Bool) ?? false
    }

    private func axFrame(_ el: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        guard size.width > 0 else { return nil }
        return CGRect(origin: pos, size: size)
    }

    private func axChildren(_ el: AXUIElement, _ attr: String) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return [] }
        var kidsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ref as! AXUIElement, kAXChildrenAttribute as CFString, &kidsRef) == .success
        else { return [] }
        return kidsRef as? [AXUIElement] ?? []
    }

    /// Where the first real menu (File, etc.) begins, read from the frontmost app via Accessibility.
    /// Returns nil without Accessibility permission.
    private func firstMenuX() -> CGFloat? {
        guard AXIsProcessTrusted(), let app = menuBarApp() else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.2)
        let items = axChildren(el, kAXMenuBarAttribute)
        // items[0] = Apple menu, items[1] = app name menu. Cover from the end of the app name menu.
        guard items.count > 1, let f = axFrame(items[1]) else { return nil }
        return f.maxX
    }

    /// Left edge of the Control Center and clock icons, read via Accessibility.
    private func keepIconsX(bar: NSRect) -> CGFloat? {
        guard AXIsProcessTrusted(),
              let cc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first
        else { return nil }
        let el = AXUIElementCreateApplication(cc.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.2)
        let frames = axChildren(el, "AXExtrasMenuBar")
            .compactMap { axFrame($0) }
            .filter { $0.midX > bar.minX && $0.midX < bar.maxX }
        // The clock is always rightmost and Control Center sits just left of it: keep exactly those two.
        lastIconCount = frames.count
        let keep = frames.sorted { $0.minX > $1.minX }.prefix(2)
        return keep.map(\.minX).min()
    }

    private func menuCoverRect(screen: NSScreen, bar: NSRect, side: Side) -> NSRect {
        switch side {
        case .left:
            // Estimate from the app name's text width; never start the strip before this,
            // so the app name can't be covered.
            let nameStart: CGFloat = 53 // where the app name begins, after the Apple logo
            let name = menuBarApp()?.localizedName ?? ""
            let base = NSFont.menuBarFont(ofSize: 0)
            let bold = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
            let nameWidth = ceil((name as NSString).size(withAttributes: [.font: bold]).width)
            let estimate = bar.minX + nameStart + nameWidth + 10
            var start = estimate
            if let x = firstMenuX(), x > bar.minX, x < bar.maxX {
                start = max(x, bar.minX + nameStart + nameWidth + 2)
            }
            let notchLeft = screen.auxiliaryTopLeftArea?.maxX ?? screen.frame.midX
            return NSRect(x: start, y: bar.minY, width: max(0, notchLeft - start), height: bar.height)
        case .right:
            let notchRight = screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX
            // Fallback without Accessibility: leave just Control Center and the clock showing.
            let end = (keepIconsX(bar: bar) ?? (bar.maxX - 80)) - 2
            return NSRect(x: notchRight, y: bar.minY, width: max(0, end - notchRight), height: bar.height)
        }
    }

    @objc private func frontAppChanged(_ n: Notification) {
        layoutMenuCovers()
        // The new app's menus can take a moment to appear; measure again shortly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.layoutMenuCovers() }
    }

    private func layoutMenuCovers() {
        for cover in menuCovers {
            let r = menuCoverRect(screen: cover.screen, bar: cover.bar, side: cover.side)
            if cover.window.frame != r { cover.window.setFrame(r, display: true) }
        }
    }

    @objc private func openAccessibility() {
        // An ad-hoc signed rebuild keeps its switch on in System Settings, but macOS no longer
        // applies it to the new binary. Drop that stale entry so the prompt adds a fresh one.
        if !AXIsProcessTrusted(), let id = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", id]
            try? reset.run()
            reset.waitUntilExit()
        }
        askForAccessibility()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The app whose name and menus are in the menu bar. Screen recorders and other
    /// background apps can be "active" without owning the menu bar.
    private func menuBarApp() -> NSRunningApplication? {
        NSWorkspace.shared.menuBarOwningApplication ?? NSWorkspace.shared.frontmostApplication
    }

    private func askForAccessibility() {
        guard !AXIsProcessTrusted() else { return }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: - Helpers

    private func isGenerated(_ url: URL) -> Bool {
        url.standardizedFileURL.deletingLastPathComponent() == outputDir.standardizedFileURL
    }

    private func screenID(_ screen: NSScreen) -> String {
        let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return "display\(n?.uint32Value ?? 0)"
    }

    private func menuBarHeight(_ screen: NSScreen) -> CGFloat {
        max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
    }

    private func pixelSize(_ screen: NSScreen) -> (w: Int, h: Int) {
        let s = screen.backingScaleFactor
        return (Int((screen.frame.width * s).rounded()), Int((screen.frame.height * s).rounded()))
    }


}

/// Draws the black fillet for one corner (the square minus a quarter circle).
final class CornerView: NSView {
    private let radius: CGFloat
    private let left: Bool

    init(radius: CGFloat, left: Bool) {
        self.radius = radius
        self.left = left
        super.init(frame: NSRect(x: 0, y: 0, width: radius, height: radius))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = radius
        let p = NSBezierPath()
        if left {
            p.move(to: NSPoint(x: 0, y: 0))
            p.line(to: NSPoint(x: 0, y: r))
            p.line(to: NSPoint(x: r, y: r))
            p.appendArc(withCenter: NSPoint(x: r, y: 0), radius: r, startAngle: 90, endAngle: 180, clockwise: false)
        } else {
            p.move(to: NSPoint(x: r, y: 0))
            p.line(to: NSPoint(x: r, y: r))
            p.line(to: NSPoint(x: 0, y: r))
            p.appendArc(withCenter: NSPoint(x: 0, y: 0), radius: r, startAngle: 90, endAngle: 0, clockwise: true)
        }
        p.close()
        NSColor.black.setFill()
        p.fill()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
