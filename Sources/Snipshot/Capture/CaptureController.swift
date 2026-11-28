// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The capture flow of ShareX's CaptureHelpers/CaptureBase.cs.

import AppKit
import SnipshotCore

private struct Captured {
    var image: CGImage
    var processName = ""
    var windowTitle = ""
}

@MainActor
final class CaptureController {
    private unowned let app: AppDelegate
    private(set) var isCapturing = false
    private var session: RegionSession?

    private var model: AppModel { app.model }

    init(app: AppDelegate) {
        self.app = app
    }

    /// The default settings, for captures started from a menu.
    private func defaults(_ task: TaskSettings?) -> TaskSettings { task ?? model.tasks }

    // MARK: Capture kinds

    func fullscreen(_ task: TaskSettings? = nil, autoHide: Bool) {
        let task = defaults(task)
        run(task, autoHide: autoHide) { [self] in
            let front = frontWindow(containing: nil)
            let shots = try await ScreenGrabber.displays(showCursor: task.capture.showCursor)
            guard let image = Compositor.crop(CaptureGeometry.union(shots.map(\.frame)), from: shots) else {
                throw CaptureError.noDisplay
            }
            return Captured(image: image, processName: front?.appName ?? "", windowTitle: front?.title ?? "")
        }
    }

    /// The display with the given number, or the one under the pointer.
    func monitor(_ id: CGDirectDisplayID?, _ task: TaskSettings? = nil, autoHide: Bool) {
        let task = defaults(task)
        let pointer = ScreenSpace.mouseLocation
        run(task, autoHide: autoHide) { [self] in
            let shots = try await ScreenGrabber.displays(showCursor: task.capture.showCursor)
            guard let shot = shots.first(where: { id == nil ? $0.frame.contains(pointer) : $0.displayID == id }) else {
                throw CaptureError.noDisplay
            }
            let front = frontWindow(containing: shot.frame)
            return Captured(image: shot.image, processName: front?.appName ?? "", windowTitle: front?.title ?? "")
        }
    }

    func window(_ info: WindowInfo, _ task: TaskSettings? = nil, autoHide: Bool) {
        let task = defaults(task)
        run(task, autoHide: autoHide) {
            let image = try await ScreenGrabber.window(info.id, showCursor: task.capture.showCursor, shadow: task.capture.captureShadow)
            return Captured(image: image, processName: info.appName, windowTitle: info.title)
        }
    }

    func activeWindow(_ task: TaskSettings? = nil, autoHide: Bool) {
        let task = defaults(task)
        run(task, autoHide: autoHide) {
            // After hiding for a menu command, the active window is the one that was behind ShareX.
            guard let info = WindowList.windows(includingOwn: !autoHide).first else { throw CaptureError.windowGone }
            let image = try await ScreenGrabber.window(info.id, showCursor: task.capture.showCursor, shadow: task.capture.captureShadow)
            return Captured(image: image, processName: info.appName, windowTitle: info.title)
        }
    }

    func customWindow(_ task: TaskSettings, autoHide: Bool) {
        let wanted = task.capture.customWindow.trimmingCharacters(in: .whitespaces)
        if wanted.isEmpty { return app.main.showToast("Set the window to capture under Task settings > Capture.") }
        run(task, autoHide: autoHide) {
            guard let info = WindowList.windows(includingOwn: false).first(where: {
                $0.title.localizedCaseInsensitiveContains(wanted) || $0.appName.localizedCaseInsensitiveContains(wanted)
            }) else { throw CaptureError.windowGone }
            let image = try await ScreenGrabber.window(info.id, showCursor: task.capture.showCursor, shadow: task.capture.captureShadow)
            return Captured(image: image, processName: info.appName, windowTitle: info.title)
        }
    }

    private static func numbers(_ rect: CGRect) -> [Double] { [rect.minX, rect.minY, rect.width, rect.height].map(Double.init) }

    private static func rect(_ v: [Double]) -> CGRect? {
        v.count == 4 && v[2] > 0 && v[3] > 0 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : nil
    }

    private func rectangle(_ rect: CGRect, parts: [CGRect] = [], _ task: TaskSettings, autoHide: Bool) {
        run(task, autoHide: autoHide) { [self] in
            let front = frontWindow(containing: rect)
            let shots = try await ScreenGrabber.displays(showCursor: task.capture.showCursor)
            guard let cut = Compositor.crop(rect, from: shots),
                  let image = CaptureRegion.mask(cut, of: rect, to: parts.map { CaptureRegion(.rectangle, $0) })
            else { throw CaptureError.emptyRegion }
            return Captured(image: image, processName: front?.appName ?? "", windowTitle: front?.title ?? "")
        }
    }

    func customRegion(_ task: TaskSettings, autoHide: Bool) {
        let v = task.capture.customRegion
        guard v.count == 4, v[2] >= 1, v[3] >= 1 else {
            return app.main.showToast("Set the region to capture under Task settings > Capture.")
        }
        rectangle(CGRect(x: v[0], y: v[1], width: v[2], height: v[3]), task, autoHide: autoHide)
    }

    func lastRegion(_ task: TaskSettings? = nil, autoHide: Bool) {
        let task = defaults(task)
        guard let rect = Self.rect(model.app.lastRegion) else { return region(task, transparent: false, autoHide: autoHide) }
        rectangle(rect, parts: model.app.lastRegionParts.compactMap(Self.rect), task, autoHide: autoHide)
    }

    func region(_ task: TaskSettings? = nil, transparent: Bool, autoHide: Bool) {
        let task = defaults(task)
        run(task, autoHide: autoHide) { [self] in
            // As in ShareX, a capture of the live screen has no drawing tools.
            let choice = try await select(task, transparent: transparent, annotate: !transparent, multiple: true)
            guard let regions = choice.regions else { return nil }
            let rect = choice.bounds, shots = choice.shots, windows = choice.windows, annotator = choice.annotator
            model.app.lastRegion = Self.numbers(rect)
            model.app.lastRegionParts = regions.count > 1 ? regions.map { Self.numbers($0.bounds) } : []
            let owner = windows.first { $0.pid != ProcessInfo.processInfo.processIdentifier && $0.frame.contains(rect) }
            var pictures = shots
            if transparent {
                // Give the overlay time to leave the screen before taking the picture.
                try await Task.sleep(nanoseconds: 200_000_000)
                pictures = try await ScreenGrabber.displays(showCursor: task.capture.showCursor)
            }
            guard var image = Compositor.crop(rect, from: pictures) else { throw CaptureError.emptyRegion }
            if let editor = annotator?.editor, let drawn = editor.renderer.compose(image, of: rect, with: editor.annotations) {
                image = drawn
            }
            // Outside the shapes, and between several regions, the picture is see-through.
            guard let masked = CaptureRegion.mask(image, of: rect, to: regions) else { throw CaptureError.emptyRegion }
            image = masked
            return Captured(image: image, processName: owner?.appName ?? "", windowTitle: owner?.title ?? "")
        }
    }

    /// Lets the user pick a region without taking a picture of it.
    func selectRegion(_ done: @escaping (CGRect?) -> Void) {
        guard !isCapturing, ensurePermission() else { return done(nil) }
        isCapturing = true
        Task { @MainActor in
            defer { isCapturing = false }
            try? await Task.sleep(nanoseconds: 250_000_000)
            let choice = try? await select(model.tasks, transparent: false)
            done(choice?.regions == nil ? nil : choice?.bounds)
        }
    }

    private struct Choice {
        /// Nil when the user gave up.
        var regions: [CaptureRegion]?
        /// The rectangle around the regions.
        var bounds: CGRect
        var shots: [DisplayShot]
        var windows: [WindowInfo]
        var annotator: Annotator?
    }

    private func select(_ task: TaskSettings, transparent: Bool, annotate: Bool = false,
                        multiple: Bool = false) async throws -> Choice {
        let previous = NSWorkspace.shared.frontmostApplication
        let windows = WindowList.windows(includingOwn: true)
        let shots = transparent ? [] : try await ScreenGrabber.displays(showCursor: task.capture.showCursor)
        let screens = transparent
            ? NSScreen.screens.map { ScreenArea(frame: ScreenSpace.flip($0.frame), scale: $0.backingScaleFactor) }
            : shots.map { ScreenArea(frame: $0.frame, scale: $0.scale) }

        let session = RegionSession(screens: screens, windows: windows.map(\.frame), shots: shots, options: task.capture.region,
                                    allowsMultiple: multiple)
        session.onOptionsChange = { [weak self] options in
            guard let self else { return }
            // Only the magnifier changes here; the other options stay as saved.
            model.tasks.capture.region.magnifierSize = options.magnifierSize
            model.tasks.capture.region.magnifierPixelCount = options.magnifierPixelCount
        }
        let annotator = annotate ? Annotator(shots: shots, options: model.app.annotation, region: task.capture.region,
                                             pasteboard: app.tasks.pasteboard, onToolbarSize: { [weak self] size in
            self?.model.tasks.capture.region.useCustomToolbarButtonSize = true
            self?.model.tasks.capture.region.toolbarButtonSize = size
        }) { [weak self] options in
            self?.model.app.annotation = options
        } : nil
        session.annotator = annotator
        self.session = session
        let regions: [CaptureRegion]? = await withCheckedContinuation { continuation in
            session.start { continuation.resume(returning: $0) }
        }
        self.session = nil

        if let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            NSApp.yieldActivation(to: previous)
            previous.activate()
        }
        session.annotator = nil
        let bounds = regions.map { found in
            CaptureRegion.bounds(of: found, scale: session.selector.scale(of: CaptureGeometry.union(found.map(\.bounds))))
        } ?? .zero
        return Choice(regions: regions, bounds: bounds, shots: shots, windows: windows, annotator: annotator)
    }

    /// The area for a screen recording, or nil if the user gave up.
    func recordingChoice(_ kind: RecordingArea, _ task: TaskSettings, includingOwn: Bool) async throws -> RecordingChoice? {
        guard !isCapturing else { return nil }
        isCapturing = true
        defer { isCapturing = false }
        let displays = NSScreen.screens.map { ScreenSpace.flip($0.frame) }
        var rect: CGRect
        var window: WindowInfo?
        switch kind {
        case .activeWindow:
            guard let front = WindowList.windows(includingOwn: includingOwn).first else { throw CaptureError.windowGone }
            rect = front.frame
            window = front
        case .custom:
            let v = task.capture.customRegion
            guard v.count == 4, v[2] >= 1, v[3] >= 1 else {
                throw UploadError("Set the region to record under Task settings > Capture.")
            }
            rect = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
            window = frontWindow(containing: rect)
        case .last where model.app.screenRecordRegion.count == 4:
            let v = model.app.screenRecordRegion
            rect = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
            window = frontWindow(containing: rect)
        case .select, .last:
            // The screen stays live while choosing, since it is about to be recorded.
            let choice = try await select(task, transparent: true)
            guard choice.regions != nil else { return nil }
            rect = choice.bounds
            window = choice.windows.first { $0.pid != ProcessInfo.processInfo.processIdentifier && $0.frame.contains(rect) }
        }
        // Choosing every display records the one under the pointer.
        let pointer = ScreenSpace.mouseLocation
        if let under = displays.first(where: { $0.contains(pointer) }), rect.contains(under) { rect = under }
        guard let area = CaptureGeometry.recordingArea(rect, displays: displays)?.rect else {
            throw UploadError("The area is too small to record.")
        }
        return RecordingChoice(area: area, processName: window?.appName ?? "", windowTitle: window?.title ?? "")
    }

    // MARK: Flow

    /// The frontmost window of another app, used in file names as ShareX does.
    private func frontWindow(containing rect: CGRect?) -> WindowInfo? {
        guard let front = WindowList.windows(includingOwn: false).first,
              rect.map({ front.frame.contains($0) }) ?? true else { return nil }
        return front
    }

    private func run(_ task: TaskSettings, autoHide: Bool, _ body: @escaping @MainActor () async throws -> Captured?) {
        guard !isCapturing, ensurePermission() else { return }
        isCapturing = true

        Task { @MainActor in
            defer { isCapturing = false }
            app.notifications.close()
            let delay = task.capture.screenshotDelay
            if delay > 0 {
                if task.useDefaultCaptureSettings && model.app.screenshotDelayJustOnce { model.tasks.capture.screenshotDelay = 0 }
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }

            var restore = false
            if autoHide, app.main.window.isVisible {
                app.main.window.orderOut(nil)
                restore = true
                try? await Task.sleep(nanoseconds: 250_000_000)
            }

            var captured: Captured?
            var failure: Error?
            do {
                captured = try await body()
            } catch {
                failure = error
            }

            if restore { app.main.show() }
            if let failure {
                DebugLog.write("Capture failed: \(failure)")
                app.main.show()
                app.main.showToast(failure.localizedDescription)
            } else if let captured {
                app.tasks.captured(captured.image, task: task, processName: captured.processName, windowTitle: captured.windowTitle)
            }
        }
    }

    func ensurePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // Shows the system's own request the first time.
        if CGRequestScreenCaptureAccess() { return true }

        if Dialogs.confirm("Snipshot needs permission to record the screen",
                           detail: "Turn Snipshot on under System Settings > Privacy & Security > Screen & System Audio Recording, "
                               + "then quit and reopen Snipshot.", button: "Open System Settings") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
        return false
    }
}
