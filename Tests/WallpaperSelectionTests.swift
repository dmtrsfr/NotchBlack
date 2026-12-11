import Foundation

@main
enum WallpaperSelectionTests {
    typealias Record = [String: Any]
    static let display = "built-in"
    static let space = "current"
    static let tahoe = "com.apple.NeptuneOneExtension"

    static func plist(_ record: Record) -> Data {
        try! PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
    }

    static func desktop(_ provider: String, config: Record = [:], picker: [String: String] = [:],
                        shuffled: Bool = false) -> Record {
        let choice: Record = ["Provider": provider, "Configuration": plist(config)]
        var content: Record = ["Choices": [choice]]
        if !picker.isEmpty {
            let values = picker.mapValues { ["picker": ["_0": ["id": $0]]] }
            content["EncodedOptionValues"] = plist(["values": values])
        }
        if shuffled { content["Shuffle"] = ["order": "random"] }
        return ["Desktop": ["Content": content]]
    }

    static func read(_ record: Record, dark: Bool = false, portrait: Bool = false) -> WallpaperSelection? {
        WallpaperSelection.read(store: ["Displays": [display: record]], display: display, space: space,
                                dark: dark, portrait: portrait)
    }

    static func testScope() {
        let other = desktop(tahoe)
        let current = desktop("example.unknown")
        let store: Record = [
            "Spaces": [
                space: ["Displays": [display: current, "external": other], "Default": other],
                "previous": ["Displays": [display: other]],
            ],
            "Displays": [display: other],
            "SystemDefault": other,
        ]
        let selected = WallpaperSelection.read(store: store, display: display, space: space, dark: false, portrait: false)!
        precondition(selected.provider == "example.unknown" && selected.sourceURL == nil,
                     "An unknown active provider must take precedence over known historical or default choices")
        let previous = WallpaperSelection.read(store: store, display: display, space: "previous", dark: false, portrait: false)!
        let external = WallpaperSelection.read(store: store, display: "external", space: space, dark: false, portrait: false)!
        precondition(previous.provider == tahoe && external.provider == tahoe)
        precondition(!selected.isSameChoice(as: previous) && !previous.isSameChoice(as: external))
        precondition(read(desktop(tahoe, shuffled: true)) == nil, "A shuffled choice must not resolve to its first image")
    }

    static func testTahoe() {
        let automatic = desktop(tahoe)
        let light = read(automatic)!
        let dark = read(automatic, dark: true)!
        precondition(light.variant == "light" && dark.variant == "dark" && light.key != dark.key)
        precondition(light.isSameChoice(as: dark), "The same Automatic selection can render different variants")
        let forced = read(desktop(tahoe, picker: ["appearance": "light"]), dark: true)!
        precondition(forced.variant == "light" && !forced.isSameChoice(as: dark))
        for selection in [light, dark, forced] {
            let name = selection.variant == "light" ? "TahoeLight.heic" : "TahoeDark.heic"
            let url = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions/NeptuneOneWallpaper.appex/Contents/Resources")
                .appendingPathComponent(name)
            let expected = FileManager.default.isReadableFile(atPath: url.path) ? url : nil
            precondition(selection.sourceURL == expected, "Resolve the selected Tahoe variant or leave its source unavailable")
        }
    }

    static func testGoldenGateCatalog() throws {
        let group = "17647EAB-8357-48B0-BCD6-B892194267C5"
        let url = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/entries.json")
        guard FileManager.default.isReadableFile(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        let catalog = try JSONSerialization.jsonObject(with: data) as? Record
        let members = (catalog?["assets"] as? [Record] ?? []).filter { ($0["subcategories"] as? [String])?.contains(group) == true }
        guard !members.isEmpty else { return } // Earlier macOS catalogs omit Golden Gate.
        let provider = "com.apple.wallpaper.choice.aerials"
        for appearance in ["light", "dark"] {
            for orientation in ["portrait", "landscape"] {
                let variant = ["appearance": appearance, "orientation": orientation]
                let member = members.first { $0["variant"] as? [String: String] == variant }
                guard let id = member?["id"] as? String else { preconditionFailure("Missing Golden Gate catalog variant") }
                let automatic = desktop(provider, config: ["assetID": group])
                let forced = desktop(provider, config: ["assetID": group], picker: ["aerialVariant": id])
                let portrait = orientation == "portrait"
                // Check availability only. The test never opens a movie or the user's wallpaper store.
                let movie = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Application Support/com.apple.wallpaper/aerials/videos")
                    .appendingPathComponent(id + ".mov")
                let expected = FileManager.default.isReadableFile(atPath: movie.path) ? movie : nil
                for selection in [read(automatic, dark: appearance == "dark", portrait: portrait)!,
                                  read(forced, dark: appearance != "dark", portrait: portrait)!] {
                    precondition(selection.variant == "\(appearance)-\(orientation)")
                    precondition(selection.sourceURL == expected, "Use the matching locally available catalog movie")
                }
            }
        }
    }

    static func main() throws {
        testScope()
        testTahoe()
        try testGoldenGateCatalog()
        print("Wallpaper selection tests passed")
    }
}
