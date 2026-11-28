// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore

enum AppInfo {
    static let name = "Snipshot"
    /// 0.N, with N raised by one with each new build handed out.
    static let version = "0.17"
    static let title = "\(name) \(version)"
    /// The ShareX release this is based on.
    static let upstreamVersion = "22.5.0"
}

/// All of ShareX's settings, saved as JSON files shortly after they change.
@MainActor
final class AppModel {
    let folder: URL
    let defaultScreenshotsFolder: URL
    var app: ApplicationSettings { didSet { if app != oldValue { changed() } } }
    /// ShareX's "default task settings".
    var tasks: TaskSettings { didSet { if tasks != oldValue { changed() } } }
    var hotkeys: HotkeysConfig { didSet { if hotkeys != oldValue { changed() } } }
    var uploads: UploadersConfig { didSet { if uploads != oldValue { changed() } } }
    /// Messages about files that could not be read or written.
    private(set) var problems: [String] = []
    private var pendingSave: DispatchWorkItem?

    private var applicationURL: URL { folder.appendingPathComponent("ApplicationConfig.json") }
    private var tasksURL: URL { folder.appendingPathComponent("TaskSettings.json") }
    private var hotkeysURL: URL { folder.appendingPathComponent("HotkeysConfig.json") }
    private var uploadsURL: URL { folder.appendingPathComponent("UploadersConfig.json") }
    var historyURL: URL { folder.appendingPathComponent("history.json") }
    nonisolated static let settingsFileNames = ["ApplicationConfig.json", "TaskSettings.json", "HotkeysConfig.json", "UploadersConfig.json"]

    /// Where settings and screenshots go, under the Application Support and Pictures folders. What the
    /// app kept under its earlier name, ShareX, is carried on.
    nonisolated static func folders(support: URL, pictures: URL) -> (settings: URL, screenshots: URL) {
        let manager = FileManager.default
        var settings = support.appendingPathComponent(AppInfo.name)
        let earlier = support.appendingPathComponent("ShareXMac")
        if !manager.fileExists(atPath: settings.path), manager.fileExists(atPath: earlier.path) {
            do {
                try manager.moveItem(at: earlier, to: settings)
            } catch {
                settings = earlier
            }
        }
        // Screenshots already taken stay where they are, and new ones join them.
        let taken = pictures.appendingPathComponent("ShareX/Screenshots")
        let screenshots = manager.fileExists(atPath: taken.path)
            ? taken : pictures.appendingPathComponent("\(AppInfo.name)/Screenshots")
        return (settings, screenshots)
    }

    init(folder: URL, defaultScreenshotsFolder: URL, migrating defaults: UserDefaults? = nil) {
        self.folder = folder
        self.defaultScreenshotsFolder = defaultScreenshotsFolder
        var problems: [String] = []
        func load<T: Codable>(_ name: String, _ value: T) -> T {
            let result = JSONFile.load(folder.appendingPathComponent(name), default: value)
            if let problem = result.problem { problems.append(problem) }
            return result.value
        }
        var application = ApplicationSettings()
        var task = TaskSettings()
        // The first version of this port kept a few settings in user defaults.
        if let defaults, !FileManager.default.fileExists(atPath: folder.appendingPathComponent("ApplicationConfig.json").path) {
            Self.migrate(defaults, into: &application, &task)
        }
        app = load("ApplicationConfig.json", application)
        tasks = load("TaskSettings.json", task)
        hotkeys = load("HotkeysConfig.json", HotkeysConfig())
        uploads = load("UploadersConfig.json", UploadersConfig())
        self.problems = problems
        if !app.addedDrawingTools {
            // ShareX's default, in place of this port's earlier one.
            if tasks.capture.region.middleClickAction == .captureFullscreen { tasks.capture.region.middleClickAction = .swapToolType }
            app.addedDrawingTools = true
            changed()
        }
        if !app.renamedFromShareX {
            uploads.replaceShareXDefaults()
            app.renamedFromShareX = true
            changed()
        }
        if !app.adoptedNativeLook {
            // ShareX's dark theme and blue were the defaults; anything chosen instead is kept.
            if app.theme == .dark { app.theme = .system }
            if app.accentColor == 0x09AAFF {
                app.accentColor = ApplicationSettings.defaultAccentColor
                app.useSystemAccentColor = true
            }
            app.adoptedNativeLook = true
            changed()
        }
        // The blue that was the default for one version.
        if app.useSystemAccentColor && app.accentColor == 0x007AFF { app.accentColor = ApplicationSettings.defaultAccentColor }
        if !app.addedRecordingHotkeys {
            hotkeys.addRecordingDefaults()
            app.addedRecordingHotkeys = true
            changed()
        }
    }

    private static func migrate(_ defaults: UserDefaults, into app: inout ApplicationSettings, _ task: inout TaskSettings) {
        if let dark = defaults.object(forKey: "darkTheme") as? Bool { app.theme = dark ? .dark : .light }
        if let mode = defaults.string(forKey: "viewMode").flatMap(TaskViewMode.init) { app.taskViewMode = mode }
        if let value = defaults.object(forKey: "alwaysOnTop") as? Bool { app.alwaysOnTop = value }
        if let value = defaults.object(forKey: "showCursor") as? Bool { task.capture.showCursor = value }
        if let value = defaults.object(forKey: "screenshotDelay") as? Int { task.capture.screenshotDelay = Double(value) }
        if let value = defaults.object(forKey: "afterCapture") as? Int {
            let known = AfterCaptureTask.menu.reduce(into: AfterCaptureTask()) { $0.insert($1.task) }
            task.afterCapture = AfterCaptureTask(rawValue: value).intersection(known)
        }
    }

    private func changed() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try JSONFile.save(app, to: applicationURL, secret: true)
            try JSONFile.save(tasks, to: tasksURL)
            try JSONFile.save(hotkeys, to: hotkeysURL)
            try JSONFile.save(uploads, to: uploadsURL, secret: true)
        } catch {
            problems.append("Could not save the settings: \(error.localizedDescription)")
            DebugLog.write(problems.last!)
        }
    }

    /// Reads the files again, after an import or reset.
    func reload() {
        pendingSave?.cancel()
        pendingSave = nil
        app = JSONFile.load(applicationURL, default: ApplicationSettings()).value
        tasks = JSONFile.load(tasksURL, default: TaskSettings()).value
        hotkeys = JSONFile.load(hotkeysURL, default: HotkeysConfig()).value
        uploads = JSONFile.load(uploadsURL, default: UploadersConfig()).value
        pendingSave?.cancel()
        pendingSave = nil
    }

    var screenshotsFolder: URL {
        guard app.useCustomScreenshotsPath, !app.customScreenshotsPath.isEmpty else { return defaultScreenshotsFolder }
        var parser = NameParser(.text)
        let path = (parser.parse(app.customScreenshotsPath) as NSString).expandingTildeInPath
        return path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : defaultScreenshotsFolder
    }

    /// Where a task saves its files, including the dated sub folder.
    func destinationFolder(for task: TaskSettings, processName: String = "", windowTitle: String = "") -> URL {
        var root = screenshotsFolder
        if task.overrideScreenshotsFolder, !task.screenshotsFolder.isEmpty {
            root = URL(fileURLWithPath: (task.screenshotsFolder as NSString).expandingTildeInPath, isDirectory: true)
        }
        var pattern = app.saveImageSubFolderPattern
        if !processName.isEmpty, !app.saveImageSubFolderPatternWindow.isEmpty { pattern = app.saveImageSubFolderPatternWindow }
        var parser = NameParser(.filePath)
        parser.processName = processName
        parser.windowTitle = windowTitle
        let sub = parser.parse(pattern)
        return sub.isEmpty ? root : root.appendingPathComponent(sub, isDirectory: true)
    }

    /// A file name, without extension, from the task's name pattern.
    func fileName(for task: TaskSettings, processName: String = "", windowTitle: String = "", width: Int = 0,
                  height: Int = 0) -> String {
        var parser = NameParser(.fileName)
        parser.processName = processName
        parser.windowTitle = windowTitle
        parser.imageWidth = width
        parser.imageHeight = height
        parser.maxNameLength = task.advanced.namePatternMaxLength
        parser.maxTitleLength = task.advanced.namePatternMaxTitleLength
        if task.upload.useCustomTimeZone, let zone = TimeZone(identifier: task.upload.customTimeZone) { parser.timeZone = zone }
        parser.autoIncrement = app.nameParserAutoIncrementNumber
        let pattern = processName.isEmpty && windowTitle.isEmpty ? task.upload.namePattern : task.upload.namePatternActiveWindow
        let name = parser.parse(pattern)
        app.nameParserAutoIncrementNumber = parser.autoIncrement
        return name.isEmpty ? "Screenshot" : name
    }
}

/// Recent log lines, shown by Debug > Show debug log.
enum DebugLog {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: [String] = []

    static var lines: [String] { lock.withLock { stored } }

    static func write(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        lock.withLock {
            stored.append("\(formatter.string(from: Date())) - \(message)")
            if stored.count > 2000 { stored.removeFirst(stored.count - 2000) }
        }
    }
}
