// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import ScreenCaptureKit
import SnipshotCore

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// Conversion between AppKit screen coordinates (origin bottom left) and the CoreGraphics display space.
enum ScreenSpace {
    private static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static var mouseLocation: CGPoint {
        CGEvent(source: nil)?.location ?? CGPoint(x: NSEvent.mouseLocation.x, y: primaryHeight - NSEvent.mouseLocation.y)
    }
}

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String
    let frame: CGRect
}

enum WindowList {
    /// Ordinary windows on screen, front to back. Titles need the Screen Recording permission.
    static func windows(includingOwn: Bool) -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let own = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  includingOwn || pid != own,
                  let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0.01,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 40, frame.height >= 40 else { return nil }
            return WindowInfo(id: id, pid: pid,
                              appName: info[kCGWindowOwnerName as String] as? String ?? "",
                              title: info[kCGWindowName as String] as? String ?? "",
                              frame: frame)
        }
    }
}

enum CaptureError: LocalizedError {
    case noDisplay, windowGone, emptyRegion

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "The display could not be captured."
        case .windowGone: return "The window is no longer on screen."
        case .emptyRegion: return "The region is outside every display."
        }
    }
}

enum ScreenGrabber {
    static func displays(showCursor: Bool) async throws -> [DisplayShot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var shots: [DisplayShot] = []
        for display in content.displays {
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let scale = CGFloat(filter.pointPixelScale)
            let image = try await picture(filter, width: Int((display.frame.width * scale).rounded()),
                                          height: Int((display.frame.height * scale).rounded()), showCursor: showCursor)
            shots.append(DisplayShot(displayID: display.displayID, frame: display.frame, scale: scale, image: image))
        }
        if shots.isEmpty { throw CaptureError.noDisplay }
        return shots
    }

    /// One display's picture with the windows' shadows, which the older call leaves out.
    private static func picture(_ filter: SCContentFilter, width: Int, height: Int, showCursor: Bool) async throws -> CGImage {
        if #available(macOS 26.0, *) {
            let configuration = SCScreenshotConfiguration()
            configuration.width = width
            configuration.height = height
            configuration.showsCursor = showCursor
            configuration.ignoreShadows = false
            configuration.dynamicRange = .sdr
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: configuration)
            guard let image = output.sdrImage else { throw CaptureError.noDisplay }
            return image
        }
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.showsCursor = showCursor
        configuration.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// The window's own picture, unobscured and with transparent corners.
    static func window(_ id: CGWindowID, showCursor: Bool, shadow: Bool = false) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowGone }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        var size = filter.contentRect.size
        // A shadow reaches beyond the window, so the picture is made larger to hold it.
        if shadow { size = CGSize(width: size.width + 112, height: size.height + 112) }
        configuration.width = Int((size.width * scale).rounded())
        configuration.height = Int((size.height * scale).rounded())
        if shadow { configuration.scalesToFit = false }
        configuration.showsCursor = showCursor
        configuration.captureResolution = .best
        configuration.ignoreShadowsSingleWindow = !shadow
        configuration.shouldBeOpaque = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
