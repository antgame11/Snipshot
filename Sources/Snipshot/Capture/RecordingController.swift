// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The flow of ShareX's ScreenRecordManager.cs and the commands of its ScreenRecordWindow: pick an
// area, set up on the recorder bar, wait, record, then save.

import AppKit
import AVFoundation
import SnipshotCore

/// Which area a recording job records.
enum RecordingArea {
    case select, activeWindow, custom, last
}

/// What was picked to record.
struct RecordingChoice {
    var area: CGRect
    var processName = ""
    var windowTitle = ""
}

@MainActor
final class RecordingController {
    enum State: CaseIterable {
        case idle
        /// Picking the area.
        case preparing
        /// The recorder bar is open.
        case setup
        case countdown
        /// The capture is starting.
        case working
        case recording, paused
        /// Writing the file.
        case finishing

        var status: RecorderStatus {
            switch self {
            case .recording: return .recording
            case .paused: return .paused
            case .working: return .working
            default: return .waiting
            }
        }
    }

    private unowned let app: AppDelegate
    private var model: AppModel { app.model }
    private(set) var state = State.idle { didSet { if state != oldValue { refresh() } } }
    private var recorder: ScreenRecorder?
    private var setupBar: RecorderSetupBar?
    private var overlay: RecordingOverlay?
    private var statusItem: RecordingStatusItem?
    private var task = TaskSettings()
    private var choice = RecordingChoice(area: .zero)
    private var gif = false
    private var microphone = false
    private var url: URL?
    private var unfinished = ""
    private var ticker: Timer?
    private var countdownEnd = Date()
    /// Time recorded before the current stretch, and when that stretch began.
    private var recorded = 0.0
    private var since = Date()
    private var cancelled = false
    private var startNow = false
    private var resuming = false
    private var restoreWindow = false

    init(app: AppDelegate) { self.app = app }

    var isActive: Bool { state != .idle }

    private var options: RecordingOptions { task.capture.recording }
    private var elapsed: Double { recorded + (state == .recording ? Date().timeIntervalSince(since) : 0) }

    // MARK: Commands

    /// A recording job: starts one, or, while one is under way, does what ShareX's Start/Stop does.
    func toggle(_ area: RecordingArea, gif: Bool, task: TaskSettings? = nil, autoHide: Bool) {
        if state == .idle {
            start(area, gif: gif, task: task ?? model.tasks, autoHide: autoHide)
        } else {
            startStop()
        }
    }

    /// Records from the bar, skips the countdown, or stops.
    func startStop() {
        switch state {
        case .setup: setupBar?.requestRecord()
        case .countdown: startNow = true
        case .working: abort()
        case .recording, .paused: finish()
        case .idle, .preparing, .finishing: break
        }
    }

    /// "Stop screen recording".
    func stop() {
        switch state {
        case .setup: setupBar?.cancel()
        case .recording, .paused: finish()
        default: break
        }
    }

    func pauseResume() {
        switch state {
        case .countdown: startNow = true
        case .recording:
            recorded = elapsed
            state = .paused
            recorder?.pause()
        case .paused: resume()
        default: break
        }
    }

    private func resume() {
        guard !resuming, let recorder, let overlay else { return }
        resuming = true
        Task { @MainActor in
            defer { resuming = false }
            // The area may have been dragged elsewhere while paused.
            if overlay.area != recorder.area {
                do {
                    try await recorder.move(to: overlay.area)
                    // Time for pictures of the new place to arrive.
                    try await Task.sleep(for: .milliseconds(150))
                } catch {
                    report("The recorded area could not be moved", error)
                }
            }
            guard state == .paused, recorder === self.recorder else { return }
            since = Date()
            state = .recording
            recorder.resume()
        }
    }

    /// Throws away what was recorded and begins again.
    func restart() {
        guard state == .recording || state == .paused, let old = recorder else { return }
        recorder = nil
        state = .working
        cancelled = false
        recorded = 0
        Task { @MainActor in
            await old.cancel()
            do {
                try await begin()
            } catch {
                report("The recording could not restart", error)
                reset()
            }
        }
    }

    /// The toolbar's and menu bar's Abort, which asks first when set to.
    func requestAbort() {
        if options.confirmAbort, let overlay { overlay.toolbar.showConfirmation(true) } else { abort() }
    }

    /// Stops and throws the recording away.
    func abort() {
        switch state {
        case .setup: setupBar?.cancel()
        case .preparing, .countdown, .working: cancelled = true
        case .recording, .paused:
            guard let recorder else { return }
            state = .finishing
            removeOverlay()
            Task { @MainActor in
                await recorder.cancel()
                app.tasks.play(.action, task: task)
                reset()
            }
        case .idle, .finishing: break
        }
    }

    // MARK: Flow

    private func start(_ area: RecordingArea, gif: Bool, task: TaskSettings, autoHide: Bool) {
        guard !app.capture.isCapturing, app.capture.ensurePermission() else { return }
        self.task = task
        self.gif = gif
        cancelled = false
        restoreWindow = false
        state = .preparing
        Task { @MainActor in
            do {
                app.notifications.close()
                if autoHide, app.main.window.isVisible {
                    app.main.window.orderOut(nil)
                    restoreWindow = true
                    try await Task.sleep(for: .milliseconds(250))
                }
                guard let choice = try await app.capture.recordingChoice(area, task, includingOwn: !autoHide), !cancelled else {
                    return reset()
                }
                self.choice = choice
                if options.showBar, !(await setUp()) { return reset() }
                try await record()
            } catch {
                report("The recording could not start", error)
                reset()
            }
        }
    }

    /// Shows the recorder bar, keeps what was changed on it, and returns whether to record.
    private func setUp() async -> Bool {
        let bar = RecorderSetupBar(area: choice.area, options: options, gif: gif)
        setupBar = bar
        state = .setup
        let (record, chosen) = await withCheckedContinuation { continuation in
            bar.show { continuation.resume(returning: ($0, $1)) }
        }
        setupBar = nil
        commit(chosen)
        state = .preparing
        return record
    }

    /// The bar's settings are saved where the task took them from, whether or not it recorded.
    func commit(_ chosen: RecordingOptions) {
        if task.useDefaultCaptureSettings {
            model.tasks.capture.recording = chosen
        } else if let index = model.hotkeys.hotkeys.firstIndex(where: {
            $0.task.job == task.job && !$0.task.useDefaultCaptureSettings && $0.task.capture == task.capture
        }) {
            model.hotkeys.hotkeys[index].task.capture.recording = chosen
        }
        task.capture.recording = chosen
    }

    /// Uses `task` for the next `commit`, for checks.
    func prepare(_ task: TaskSettings) { self.task = task }

    private func record() async throws {
        model.app.screenRecordRegion = [choice.area.minX, choice.area.minY, choice.area.width, choice.area.height].map(Double.init)
        microphone = !gif && options.microphone ? await microphoneAllowed() : false

        let overlay = RecordingOverlay(area: choice.area, showTimer: options.showTimer, showLabels: options.showButtonLabels)
        overlay.toolbar.onStartStop = { [weak self] in self?.startStop() }
        overlay.toolbar.onPause = { [weak self] in self?.pauseResume() }
        overlay.toolbar.onRestart = { [weak self] in self?.restart() }
        overlay.toolbar.onAbort = { [weak self] in self?.requestAbort() }
        overlay.toolbar.onConfirmAbort = { [weak self] in self?.abort() }
        self.overlay = overlay

        let item = RecordingStatusItem()
        item.onClick = { [weak self] in self?.startStop() }
        item.menu = { [weak self] in self?.menu() ?? [] }
        statusItem = item

        let url = try newFile()
        self.url = url
        // Not listed until it is finished.
        unfinished = HistoryStore.normalized(url.deletingLastPathComponent().path) + "/" + url.lastPathComponent
        app.history.unfinished.insert(unfinished)

        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Keeps counting while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        try await begin()
    }

    /// Counts down if asked to, then starts capturing. Used again by Restart.
    private func begin() async throws {
        guard let url else { return }
        startNow = false
        if options.startDelayEnabled, options.startDelay > 0 {
            countdownEnd = Date().addingTimeInterval(options.startDelay)
            state = .countdown
            while !cancelled, !startNow, countdownEnd > Date() {
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        if cancelled { return reset() }
        guard let overlay else { return reset() }
        recorded = 0
        state = .working
        refresh()

        let recorder = ScreenRecorder(setup: .init(area: overlay.area, gif: gif, options: options, url: url,
                                                   excludedWindows: overlay.windowIDs, microphone: microphone))
        recorder.onInterrupted = { [weak self, weak recorder] error in
            MainActor.assumeIsolated {
                guard let self, let recorder, recorder === self.recorder else { return }
                if let error { self.report("The recording stopped", error) }
                self.finish()
            }
        }
        self.recorder = recorder
        try await recorder.start()
        if cancelled {
            await recorder.cancel()
            return reset()
        }
        since = Date()
        state = .recording
        DebugLog.write("Recording \(url.lastPathComponent)")
    }

    private func microphoneAllowed() async -> Bool {
        guard ScreenRecorder.microphoneSupported else {
            app.main.showToast("Recording the microphone needs macOS 15 or later.")
            return false
        }
        if await AVCaptureDevice.requestAccess(for: .audio) { return true }
        app.main.showToast("Recording without the microphone. Allow Snipshot under System Settings > Privacy & Security > Microphone.")
        return false
    }

    /// The new file, named by the task's name pattern in the screenshots folder.
    private func newFile() throws -> URL {
        let scale = gif ? 1 : NSScreen.screens.first { ScreenSpace.flip($0.frame).intersects(choice.area) }?.backingScaleFactor ?? 1
        let size = CaptureGeometry.recordingPixels(choice.area.size, scale: scale, even: !gif)
        let name = model.fileName(for: task, processName: choice.processName, windowTitle: choice.windowTitle,
                                  width: size.width, height: size.height)
        let folder = model.destinationFolder(for: task, processName: choice.processName, windowTitle: choice.windowTitle)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return FileNames.unique(folder.appendingPathComponent("\(name).\(gif ? "gif" : "mp4")"))
    }

    private func finish() {
        guard state == .recording || state == .paused, let recorder, let url else { return }
        state = .finishing
        removeOverlay()
        Task { @MainActor in
            do {
                try await recorder.finish()
                app.tasks.play(.action, task: task)
                app.tasks.recorded(url, task: task, processName: choice.processName, windowTitle: choice.windowTitle)
            } catch {
                // Whatever was written is kept, unless there is nothing in it.
                if ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 100 {
                    try? FileManager.default.removeItem(at: url)
                }
                app.tasks.play(.error, task: task)
                report("The recording could not be saved", error)
            }
            reset()
        }
    }

    // MARK: Showing

    /// The time left while counting down or recording for a fixed duration, else the time recorded.
    private var timerText: String {
        switch state {
        case .countdown: return Self.clock(countdownEnd.timeIntervalSinceNow)
        case .recording, .paused:
            return Self.clock(options.fixedDurationEnabled && options.fixedDuration > 0 ? options.fixedDuration - elapsed : elapsed)
        default: return "00:00:00"
        }
    }

    private func tick() {
        overlay?.update(status: state.status, timer: timerText)
        if state == .recording, options.fixedDurationEnabled, options.fixedDuration > 0, elapsed >= options.fixedDuration { finish() }
    }

    private func refresh() {
        overlay?.update(status: state.status, timer: timerText)
        guard let statusItem else { return }
        switch state {
        case .countdown:
            statusItem.show("video-off", color: RecorderColors.gold, tooltip: "Snipshot - Click to start recording.")
        case .paused:
            statusItem.show("video-off", color: RecorderColors.gold, tooltip: "Snipshot - Click to stop recording.")
        case .working, .recording:
            statusItem.show("video", color: RecorderColors.red, tooltip: "Snipshot - Click to stop recording.")
        case .finishing:
            statusItem.show("file-video", color: nil, tooltip: "Snipshot - Encoding...")
        case .idle, .preparing, .setup:
            statusItem.show("video-off", color: RecorderColors.gold, tooltip: "Snipshot - Waiting...")
        }
    }

    /// The menu of the recorder's menu bar icon.
    func menu() -> [MenuEntry] {
        let status = state.status
        let enabled = [State.countdown, .working, .recording, .paused].contains(state)
        let waiting = status == .waiting, paused = status == .waiting || status == .paused
        return [
            MenuEntry(title: waiting ? "Start" : "Stop", icon: waiting ? "circle-play" : "stop", isEnabled: enabled) { [weak self] in
                self?.startStop()
            },
            MenuEntry(title: paused ? "Resume" : "Pause", icon: paused ? "play" : "pause", isEnabled: enabled) { [weak self] in
                self?.pauseResume()
            },
            MenuEntry(title: "Restart", icon: "reset", isEnabled: state == .recording || state == .paused) { [weak self] in
                self?.restart()
            },
            MenuEntry(title: "Abort", icon: "close", isEnabled: enabled) { [weak self] in self?.requestAbort() }
        ]
    }

    private func removeOverlay() {
        ticker?.invalidate()
        ticker = nil
        overlay?.close()
        overlay = nil
    }

    private func reset() {
        removeOverlay()
        statusItem?.remove()
        statusItem = nil
        recorder = nil
        url = nil
        app.history.unfinished.remove(unfinished)
        if restoreWindow { app.main.show() }
        restoreWindow = false
        state = .idle
    }

    private func report(_ title: String, _ error: Error) {
        DebugLog.write("\(title): \(error)")
        app.main.show()
        app.main.showToast("\(title): \(error.localizedDescription)")
    }

    /// Minutes, seconds and hundredths, as ShareX's timer reads.
    nonisolated static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds * 100))
        return String(format: "%02d:%02d:%02d", total / 6000, total / 100 % 60, total % 100)
    }
}
