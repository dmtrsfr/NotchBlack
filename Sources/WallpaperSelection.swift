import AppKit
import AVFoundation
import Darwin
import ImageIO

/// The native wallpaper choice for one display in its current Space. An unknown provider
/// still yields a selection, with no source URL, so callers can leave that desktop intact.
struct WallpaperSelection: Codable {
    let displayKey: String
    let spaceID: String
    let provider: String
    let configuration: Data
    let options: Data?
    let sourceURL: URL?
    let variant: String

    var scopeKey: String { "\(displayKey):\(spaceID)" }
    /// Wallpapers that macOS draws live, such as Sequoia and Macintosh, have no picture to read.
    /// File-backed ones only wait for their file (a download, for example).
    var needsCapture: Bool {
        sourceURL == nil && !["com.apple.wallpaper.choice.image", "com.apple.wallpaper.choice.aerials",
                              "com.apple.wallpaper.choice.dynamic"].contains(provider)
    }
    var key: String {
        [scopeKey, provider, configuration.base64EncodedString(),
         options?.base64EncodedString() ?? "", variant].joined(separator: "|")
    }

    func isSameChoice(as other: WallpaperSelection) -> Bool {
        scopeKey == other.scopeKey && provider == other.provider &&
            configuration == other.configuration && options == other.options
    }

    private typealias Dictionary = [String: Any]
    private static let systemExtensions = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")
    private static let wallpaperSupport = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper")
    private static let legacySpace = "legacy-display"
    private static let desktopPictures = URL(fileURLWithPath: "/System/Library/Desktop Pictures")
    /// macOS downloads the full pictures behind `.madesktop` entries here.
    private static let downloadedPictures = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.mobileAssetDesktop")
    private static let aerialAssets: [[String: Any]] = {
        let url = systemExtensions.appendingPathComponent("WallpaperAerialsExtension.appex/Contents/Resources/entries.json")
        guard let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? Dictionary else { return [] }
        return root["assets"] as? [Dictionary] ?? []
    }()

    static func current(for screen: NSScreen) -> WallpaperSelection? {
        guard let (display, space) = scope(for: screen) else { return nil }
        let storeURL = wallpaperSupport.appendingPathComponent("Store/Index.plist")
        do {
            let data = try Data(contentsOf: storeURL)
            // A modern store can describe shuffled and managed providers. Its presence is
            // authoritative even when its active choice cannot be decoded.
            guard let space, let store = dictionary(data) else { return nil }
            return read(store: store, display: display, space: space, dark: isDark,
                        portrait: screen.frame.height > screen.frame.width)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return legacyImage(NSWorkspace.shared.desktopImageURL(for: screen),
                               display: display, space: space ?? legacySpace)
        } catch {
            return nil
        }
    }

    /// Older macOS versions expose a chosen desktop file through AppKit. The same API can
    /// return Apple's default picture for unrelated managed wallpapers. Exclude that alias,
    /// its target, and other provider resources before accepting an actual decodable image.
    static func legacyImage(_ desktopURL: URL?, display: String, space: String) -> WallpaperSelection? {
        guard let url = desktopURL, url.isFileURL else { return nil }
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        let path = file.path
        let appleDefaults = ["heic", "jpg", "png"].map {
            URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop." + $0).resolvingSymlinksInPath().path
        }
        let managedDirectories = ["/System/Library/Wallpapers/", "/System/Library/ExtensionKit/Extensions/",
                                  wallpaperSupport.standardizedFileURL.resolvingSymlinksInPath().path + "/"]
        guard !appleDefaults.contains(path), !managedDirectories.contains(where: { path.hasPrefix($0) }),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isReadableFile(atPath: path),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return nil }
        let choice: Dictionary = ["type": "imageFile", "url": ["relative": url.absoluteString]]
        guard let configuration = try? PropertyListSerialization.data(fromPropertyList: choice, format: .binary, options: 0) else { return nil }
        return WallpaperSelection(displayKey: display, spaceID: space, provider: "com.apple.wallpaper.choice.image",
                                  configuration: configuration, options: nil, sourceURL: url, variant: "")
    }

    /// An already applied file may also be explicitly selected on another Space.
    /// Only rebind its saved source when the caller has matched that exact generated path.
    func refreshed(for screen: NSScreen, currentCopy: WallpaperSelection? = nil) -> WallpaperSelection? {
        guard let (display, currentSpace) = Self.scope(for: screen) else { return nil }
        let space = currentSpace ?? Self.legacySpace
        if let currentCopy {
            guard currentCopy.displayKey == display, currentCopy.spaceID == space else { return nil }
        } else if display != displayKey || space != spaceID {
            return nil
        }
        return Self.resolve(display: display, space: space, provider: provider, configuration: configuration,
                            options: options, dark: Self.isDark, portrait: screen.frame.height > screen.frame.width)
    }

    static func configuredImagePaths() -> Set<String>? {
        let url = wallpaperSupport.appendingPathComponent("Store/Index.plist")
        guard let data = try? Data(contentsOf: url), let store = dictionary(data) else { return nil }
        var paths = Set<String>()
        func visit(_ value: Any) {
            if let record = value as? Dictionary {
                if record["Provider"] as? String == "com.apple.wallpaper.choice.image",
                   let bytes = record["Configuration"] as? Data, let config = dictionary(bytes),
                   let details = config["url"] as? Dictionary, let raw = details["relative"] as? String,
                   let url = URL(string: raw), url.isFileURL { paths.insert(url.standardizedFileURL.path) }
                for child in record.values { visit(child) }
            } else if let items = value as? [Any] {
                for child in items { visit(child) }
            }
        }
        visit(store)
        return paths
    }

    func renderedImage() async -> NSImage? {
        guard let sourceURL else { return nil }
        if sourceURL.pathExtension.lowercased() == "mov", provider == "com.apple.wallpaper.choice.aerials" {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: sourceURL))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            guard let frame = try? await generator.image(at: .zero) else { return nil }
            return NSImage(cgImage: frame.image, size: .zero)
        }
        return Self.still(at: sourceURL, dark: variant == "dark")
    }

    /// A dynamic `.heic` holds several pictures. Take the one macOS shows for the light or
    /// dark appearance; a single picture is returned as is.
    static func still(at url: URL, dark: Bool) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return NSImage(contentsOf: url) }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return NSImage(contentsOf: url) }
        var index = dark ? count - 1 : 0
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            func value(_ name: String) -> Dictionary? {
                guard let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:\(name)" as CFString),
                      let text = CGImageMetadataTagCopyValue(tag) as? String,
                      let data = Data(base64Encoded: text) else { return nil }
                return dictionary(data)
            }
            let solar = value("solar")
            if let pair = value("apr") ?? solar?["ap"] as? Dictionary, let i = pair[dark ? "d" : "l"] as? Int {
                index = i
            } else if let frames = solar?["si"] as? [Dictionary] {
                // Without a light and dark pair, take the frame with the sun highest or lowest.
                func altitude(_ frame: Dictionary) -> Double {
                    (frame["a"] as? NSNumber)?.doubleValue ?? Double(frame["a"] as? String ?? "") ?? 0
                }
                let sorted = frames.sorted { altitude($0) < altitude($1) }
                if let pick = dark ? sorted.first : sorted.last, let i = pick["i"] as? Int { index = i }
            }
        }
        guard index >= 0, index < count, let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    private static var isDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // WindowServer's live managed displays do not include the collapsed/historical Spaces
    // in com.apple.spaces preferences. Resolve these optional symbols only when available.
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let spacesAPI: (MainConnection, CopySpaces)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let main = dlsym(handle, "SLSMainConnectionID"),
              let spaces = dlsym(handle, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(main, to: MainConnection.self), unsafeBitCast(spaces, to: CopySpaces.self))
    }()

    private static func scope(for screen: NSScreen) -> (String, String?)? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        let display = CFUUIDCreateString(nil, uuid)! as String
        guard let (connection, spaces) = spacesAPI,
              let monitors = spaces(connection())?.takeRetainedValue() as? [Dictionary] else { return (display, nil) }
        let monitor = monitors.first { ($0["Display Identifier"] as? String)?.uppercased() == display } ??
            (number.uint32Value == CGMainDisplayID() ? monitors.first { $0["Display Identifier"] as? String == "Main" } : nil)
        let current = monitor?["Current Space"] as? Dictionary
        return (display, (current?["uuid"] as? String)?.uppercased())
    }

    static func read(store: [String: Any], display: String, space: String, dark: Bool, portrait: Bool) -> WallpaperSelection? {
        let spaces = store["Spaces"] as? [String: [String: Any]]
        let currentSpace = spaces?[space]
        let scopedDisplays = currentSpace?["Displays"] as? [String: [String: Any]]
        let displays = store["Displays"] as? [String: [String: Any]]
        // An explicitly scoped record takes precedence even if its provider is unknown.
        // Never scan other desktop records for a familiar provider or a matching filename.
        let record = scopedDisplays?[display] ?? (currentSpace?["Default"] as? Dictionary) ??
            displays?[display] ?? (store["AllSpacesAndDisplays"] as? Dictionary) ?? (store["SystemDefault"] as? Dictionary)
        guard let record, let desktop = (record["Desktop"] ?? record["Linked"]) as? Dictionary,
              let content = desktop["Content"] as? Dictionary,
              let choices = content["Choices"] as? [Dictionary], choices.count == 1,
              let choice = choices.first, let provider = choice["Provider"] as? String,
              let configuration = choice["Configuration"] as? Data else { return nil }
        // A shuffled choice's first entry is not necessarily the one being displayed.
        if let shuffle = content["Shuffle"], !(shuffle is NSNull), shuffle as? String != "$null" { return nil }
        return resolve(display: display, space: space, provider: provider, configuration: configuration,
                       options: content["EncodedOptionValues"] as? Data, dark: dark, portrait: portrait)
    }

    private static func dictionary(_ data: Data) -> Dictionary? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? Dictionary
    }

    private static func picker(_ id: String, in values: Dictionary?) -> String? {
        let option = values?[id] as? Dictionary
        let picker = option?["picker"] as? Dictionary
        return (picker?["_0"] as? Dictionary)?["id"] as? String
    }

    static func resolve(display: String, space: String, provider: String, configuration: Data, options: Data?,
                        dark: Bool, portrait: Bool) -> WallpaperSelection {
        let config = dictionary(configuration) ?? [:]
        let values = options.flatMap(dictionary)?["values"] as? Dictionary
        let selectedAppearance = (picker("appearance", in: values) ?? config["appearance"] as? String)?.lowercased()
        let appearance: String
        switch selectedAppearance {
        case "light": appearance = "light"
        case "dark": appearance = "dark"
        default: appearance = dark ? "dark" : "light"
        }
        let orientation = portrait ? "portrait" : "landscape"
        var variant = ""
        var url: URL?
        switch provider {
        case "com.apple.wallpaper.choice.image":
            if config["type"] as? String == "imageFile", let details = config["url"] as? Dictionary,
               let path = details["relative"] as? String, let file = URL(string: path), file.isFileURL {
                url = file
            }
        case "com.apple.wallpaper.choice.tahoe", "com.apple.NeptuneOneExtension":
            variant = appearance
            let file = appearance == "dark" ? "TahoeDark.heic" : "TahoeLight.heic"
            url = systemExtensions.appendingPathComponent("NeptuneOneWallpaper.appex/Contents/Resources/\(file)")
        case "com.apple.wallpaper.choice.dynamic":
            // A built-in picture: a `.heic` file, or a `.madesktop` entry whose picture is downloaded on demand.
            variant = appearance
            if let details = config["url"] as? Dictionary, let path = details["relative"] as? String,
               let file = URL(string: path), file.isFileURL {
                if file.pathExtension.lowercased() == "madesktop" {
                    let entry = (try? Data(contentsOf: file)).flatMap(dictionary)
                    let name = entry?["mobileAssetID"] as? String ?? file.deletingPathExtension().lastPathComponent
                    url = downloadedPictures.appendingPathComponent(name + ".heic")
                } else {
                    url = file
                }
            }
        case "com.apple.wallpaper.choice.sonoma":
            // The animated Sonoma has a matching light and dark still.
            variant = appearance
            url = desktopPictures.appendingPathComponent("Sonoma.heic")
        case "com.apple.wallpaper.choice.ventura", "com.apple.wallpaper.choice.monterey":
            // The animated graphics have matching stills once their dynamic versions are downloaded.
            variant = appearance
            let name = provider.hasSuffix("ventura") ? "Ventura Graphic" : "Monterey Graphic"
            url = downloadedPictures.appendingPathComponent(name + ".heic")
        case "com.apple.wallpaper.choice.aerials":
            if let rawID = config["assetID"] as? String, let id = UUID(uuidString: rawID)?.uuidString {
                let group = aerialAssets.filter { ($0["subcategories"] as? [String])?.contains(id) == true }
                let selectedID: String?
                if group.isEmpty {
                    selectedID = id
                } else {
                    // Golden Gate's Light/Dark picker stores a member UUID, whereas Tahoe
                    // stores a literal appearance. Resolve that member within this group.
                    let chosenID = picker("aerialVariant", in: values)?.uppercased()
                    let chosen = group.first { $0["id"] as? String == chosenID }
                    let chosenVariant = chosen?["variant"] as? [String: String]
                    let memberAppearance = chosenVariant?["appearance"] ?? appearance
                    variant = "\(memberAppearance)-\(orientation)"
                    let member = group.first { asset in
                        let variant = asset["variant"] as? [String: String]
                        return variant?["appearance"] == memberAppearance && variant?["orientation"] == orientation
                    }
                    selectedID = member?["id"] as? String
                }
                if let selectedID, let validatedID = UUID(uuidString: selectedID)?.uuidString {
                    url = wallpaperSupport.appendingPathComponent("aerials/videos/\(validatedID).mov")
                }
            }
        default:
            break
        }
        let readable = url.flatMap { FileManager.default.isReadableFile(atPath: $0.path) ? $0 : nil }
        return WallpaperSelection(displayKey: display, spaceID: space, provider: provider, configuration: configuration,
                                  options: options, sourceURL: readable, variant: variant)
    }
}
