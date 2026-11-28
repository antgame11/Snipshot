// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore

@MainActor
func launch() {
    let arguments = CommandLine.arguments
    let application = NSApplication.shared

    if let flag = arguments.firstIndex(of: "--snapshot"), arguments.count > flag + 1 {
        // Renders the interface to PNG files with sample data, touching no user files or settings.
        let output = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
        application.setActivationPolicy(.prohibited)
        Task { @MainActor in exit(await Snapshot.run(output: output)) }
        application.run()
    }

    if arguments.contains("--capture-test") {
        captureTest()
        application.run()
    }

    let manager = FileManager.default
    let folders = AppModel.folders(support: manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                                   pictures: manager.urls(for: .picturesDirectory, in: .userDomainMask)[0])
    let model = AppModel(folder: folders.settings, defaultScreenshotsFolder: folders.screenshots, migrating: .standard)
    let delegate = AppDelegate(model: model)
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    // `delegate` stays alive because this call returns only when the app exits.
    withExtendedLifetime(delegate) { application.run() }
}

/// Takes a picture of each display and of one window and reports their sizes. Nothing is saved or
/// shown, and it only runs when screen recording is already permitted.
@MainActor
func captureTest() {
    guard CGPreflightScreenCaptureAccess() else {
        print("skipped: this process has no screen recording permission")
        exit(2)
    }
    Task { @MainActor in
        do {
            let shots = try await ScreenGrabber.displays(showCursor: true)
            for shot in shots {
                print("display \(shot.displayID): \(shot.image.width)x\(shot.image.height) at scale \(shot.scale)")
            }
            let all = CaptureGeometry.union(shots.map(\.frame))
            let full = Compositor.crop(all, from: shots)
            print("fullscreen: \(full?.width ?? 0)x\(full?.height ?? 0)")
            let part = Compositor.crop(CGRect(x: all.minX + 10, y: all.minY + 10, width: 200, height: 100), from: shots)
            print("200x100 point region: \(part?.width ?? 0)x\(part?.height ?? 0)")
            if let window = WindowList.windows(includingOwn: false).first {
                let image = try await ScreenGrabber.window(window.id, showCursor: false)
                print("window \(Int(window.frame.width))x\(Int(window.frame.height)) points: \(image.width)x\(image.height) pixels")
            }
            exit(0)
        } catch {
            print("capture failed: \(error.localizedDescription)")
            exit(1)
        }
    }
}

MainActor.assumeIsolated { launch() }
