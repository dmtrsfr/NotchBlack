import AppKit
import ScreenCaptureKit

enum WallpaperSnapshot {
    enum Failure: LocalizedError {
        case unsupported
        case permissionRequired
        case windowUnavailable

        var errorDescription: String? {
            switch self {
            case .unsupported:
                return "Wallpaper capture requires macOS 14.2 or later."
            case .permissionRequired:
                return "Allow NotchBlack screen recording access to use this wallpaper."
            case .windowUnavailable:
                return "Couldn’t identify the wallpaper window on this display."
            }
        }
    }

    /// Captures only the system's wallpaper surface, even when other windows cover it.
    @MainActor
    static func capture(for displayID: CGDirectDisplayID) async throws -> NSImage {
        guard #available(macOS 14.2, *) else { throw Failure.unsupported }
        guard CGPreflightScreenCaptureAccess() else { throw Failure.permissionRequired }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw Failure.windowUnavailable
        }
        let wallpaperWindows = content.windows.filter { window in
            guard let owner = window.owningApplication,
                  owner.bundleIdentifier == "com.apple.WindowManager",
                  window.title == "Wallpaper", window.isOnScreen,
                  window.frame == display.frame,
                  window.windowLayer < Int(CGWindowLevelForKey(.desktopIconWindow)) else { return false }
            let app = NSRunningApplication(processIdentifier: owner.processID)
            return app?.bundleURL?.standardizedFileURL.path == "/System/Library/CoreServices/WindowManager.app"
        }
        guard wallpaperWindows.count == 1, let window = wallpaperWindows.first else {
            throw Failure.windowUnavailable
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((filter.contentRect.width * CGFloat(filter.pointPixelScale)).rounded()))
        config.height = max(1, Int((filter.contentRect.height * CGFloat(filter.pointPixelScale)).rounded()))
        config.showsCursor = false
        config.capturesAudio = false
        config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return NSImage(cgImage: image, size: .zero)
    }
}
