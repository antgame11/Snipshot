// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The pages of ShareX's application settings window, for the settings this port acts on.

import AppKit
import ServiceManagement
import SnipshotCore

@MainActor
final class ApplicationPages {
    private unowned let app: AppDelegate
    private var model: AppModel { app.model }
    weak var window: SettingsWindow?
    private var selectedFormat = 0
    private var exportSettings = true
    private var exportHistory = true
    private var status = ""

    init(app: AppDelegate) { self.app = app }

    private var settings: Property<ApplicationSettings> {
        let model = app.model
        return Property(get: { model.app }, set: { model.app = $0 })
    }

    private func jobCombo(_ label: String, _ property: Property<Job>) -> FormControl {
        Row(label, Combo(options: { Job.allCases.map { ($0.title, $0) } }, get: property.get, set: property.set))
    }

    func pages() -> [SettingsPage] {
        [
            SettingsPage(id: "general", title: "General", icon: "settings") { [unowned self] in general() },
            SettingsPage(id: "theme", title: "Theme", icon: "palette") { [unowned self] in theme() },
            SettingsPage(id: "integration", title: "Integration", icon: "toolbar") { [unowned self] in integration() },
            SettingsPage(id: "paths", title: "Paths", icon: "folder") { [unowned self] in paths() },
            SettingsPage(id: "settings", title: "Settings", icon: "save") { [unowned self] in backup() },
            SettingsPage(id: "mainwindow", title: "Main window", icon: "window") { [unowned self] in mainWindow() },
            SettingsPage(id: "clipboard", title: "Clipboard formats", icon: "clipboard-list") { [unowned self] in clipboard() },
            SettingsPage(id: "upload", title: "Upload", icon: "upload") { [unowned self] in upload() },
            SettingsPage(id: "history", title: "History", icon: "history") { [unowned self] in historyPage() },
            SettingsPage(id: "proxy", title: "Proxy", icon: "destinations") { [unowned self] in proxy() },
            SettingsPage(id: "advanced", title: "Advanced", icon: "sliders") { [unowned self] in advanced() }
        ]
    }

    private func general() -> [FormControl] {
        let s = settings
        return [
            Card("Application", [
                s.at(\.showTray).check("Show menu bar icon"),
                s.at(\.silentRun).check("Hide the main window on start").enabled { [model] in model.app.showTray },
                s.at(\.rememberMainFormPosition).check("Remember main window position"),
                s.at(\.rememberMainFormSize).check("Remember main window size")
            ]),
            Card("Menu bar icon actions", [
                jobCombo("On left click:", s.at(\.trayLeftClickAction)),
                jobCombo("On middle click:", s.at(\.trayMiddleClickAction)),
                Hint("A right click always opens the menu.")
            ]).enabled { [model] in model.app.showTray }
        ]
    }

    private func theme() -> [FormControl] {
        let s = settings
        let accent = Property<String>(get: { [model] in String(format: "#%06X", model.app.accentColor) }, set: { [model] text in
            let digits = text.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            if digits.count == 6, let value = Int(digits, radix: 16) { model.app.accentColor = value }
        })
        return [
            Card("Application theme", [s.at(\.theme).combo("Theme:"), s.at(\.compactMode).check("Compact mode")]),
            Card("Accent color", [
                s.at(\.useSystemAccentColor).check("Follow system accent color"),
                accent.input("Accent color:", placeholder: "#8C8C8C").enabled { [model] in !model.app.useSystemAccentColor },
                Buttons("Reset") { [model] in model.app.accentColor = ApplicationSettings.defaultAccentColor }
                    .enabled { [model] in !model.app.useSystemAccentColor }
            ])
        ]
    }

    private func integration() -> [FormControl] {
        let login = Check("Start Snipshot when you log in", get: { SMAppService.mainApp.status == .enabled }, set: { [unowned self] on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                status = SMAppService.mainApp.status == .requiresApproval
                    ? "Approve Snipshot under System Settings > General > Login Items." : ""
            } catch {
                status = "macOS did not change the login item: \(error.localizedDescription)"
            }
        })
        return [Card("macOS", [login, Hint(self.status)])]
    }

    private func paths() -> [FormControl] {
        let s = settings
        return [
            Card("Screenshots folder", [
                s.at(\.useCustomScreenshotsPath).check("Use custom screenshots folder"),
                s.at(\.customScreenshotsPath).input("Folder:").enabled { [model] in model.app.useCustomScreenshotsPath },
                Buttons("Browse...") { [unowned self] in
                    if let url = Dialogs.files(directories: true, multiple: false, title: "Choose the screenshots folder").first {
                        model.app.customScreenshotsPath = url.path
                        window?.rebuild()
                    }
                }.enabled { [model] in model.app.useCustomScreenshotsPath },
                s.at(\.saveImageSubFolderPattern).input("Sub folder pattern:"),
                s.at(\.saveImageSubFolderPatternWindow).input("Sub folder pattern for window:"),
                Hint("Preview: \(self.model.destinationFolder(for: self.model.tasks).path)"),
                Buttons("Open...") { [app] in app.openScreenshotsFolder() }
            ]),
            Card("Snipshot settings folder", [
                Hint(self.model.folder.path),
                Buttons("Open...") { [model] in NSWorkspace.shared.open(model.folder) }
            ])
        ]
    }

    private func backup() -> [FormControl] {
        [
            Card("Export and import", [
                Hint("Do not share an exported backup. It can contain private information such as passwords and sign in tokens."),
                Check("Settings", get: { [unowned self] in exportSettings }, set: { [unowned self] in exportSettings = $0 }),
                Check("History", get: { [unowned self] in exportHistory }, set: { [unowned self] in exportHistory = $0 }),
                Buttons([
                    Buttons.Button("Export...", enabled: { [unowned self] in exportSettings || exportHistory }) { [unowned self] in
                        export()
                    },
                    Buttons.Button("Import...") { [unowned self] in importBackup() }
                ]),
                Hint(self.status)
            ]),
            Card("Reset", [
                Buttons("Reset settings...") { [unowned self] in
                    guard Dialogs.confirm("Reset all settings?", detail: "Destinations, accounts, hotkeys and custom uploaders are removed. History is kept.",
                                          button: "Reset") else { return }
                    for name in AppModel.settingsFileNames {
                        try? FileManager.default.removeItem(at: model.folder.appendingPathComponent(name))
                    }
                    model.reload()
                    app.settingsReplaced()
                    window?.rebuild()
                }
            ])
        ]
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Snipshot-\(AppInfo.version)-backup.zip"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.save()
        var names = exportSettings ? AppModel.settingsFileNames : []
        if exportHistory { names.append("history.json") }
        do {
            try Backup.write(from: model.folder, names: names, to: url)
            status = "Exported to \(url.path)"
        } catch {
            status = "The export failed: \(error.localizedDescription)"
        }
        window?.rebuild()
    }

    private func importBackup() {
        guard let url = Dialogs.files(directories: false, multiple: false, title: "Choose a Snipshot backup").first else { return }
        guard Dialogs.confirm("Replace the current settings with this backup?", button: "Import") else { return }
        model.save()
        do {
            let restored = try Backup.read(url, into: model.folder)
            model.reload()
            if restored.contains("history.json") { app.reloadHistory() }
            app.settingsReplaced()
            status = "Imported \(restored.count) file(s)."
        } catch {
            status = "The import failed: \(error.localizedDescription)"
        }
        window?.rebuild()
    }

    private func mainWindow() -> [FormControl] {
        let s = settings
        return [
            Card("Task view", [s.at(\.taskViewMode).combo("Task view mode:")]),
            Card("List view", [
                s.at(\.showColumns).check("Show columns"),
                s.at(\.imagePreview).combo("Image preview visibility:"),
                s.at(\.imagePreviewLocation).combo("Image preview location:")
            ]),
            Card("Thumbnail view", [
                s.at(\.showThumbnailTitle).check("Show title"),
                s.at(\.thumbnailTitleLocation).combo("Title location:").enabled { [model] in model.app.showThumbnailTitle },
                s.at(\.thumbnailWidth).number("Thumbnail width:", 96...600, step: 10),
                s.at(\.thumbnailHeight).number("Thumbnail height:", 72...600, step: 10),
                Buttons("Reset") { [model] in
                    model.app.thumbnailWidth = 200
                    model.app.thumbnailHeight = 150
                },
                s.at(\.thumbnailClickAction).combo("Thumbnail click action:")
            ])
        ]
    }

    private func clipboard() -> [FormControl] {
        let model = self.model
        selectedFormat = min(selectedFormat, max(0, model.app.clipboardContentFormats.count - 1))
        func field(_ path: WritableKeyPath<ClipboardFormat, String>) -> Property<String> {
            Property(get: { [unowned self] in
                model.app.clipboardContentFormats.indices.contains(selectedFormat)
                    ? model.app.clipboardContentFormats[selectedFormat][keyPath: path] : ""
            }, set: { [unowned self] value in
                if model.app.clipboardContentFormats.indices.contains(selectedFormat) {
                    model.app.clipboardContentFormats[selectedFormat][keyPath: path] = value
                }
            })
        }
        let hasItems: () -> Bool = { !model.app.clipboardContentFormats.isEmpty }
        return [
            Card("Clipboard formats", [
                Hint("These formats appear under the Copy submenu in the main window context menu."),
                ListControl(rows: { model.app.clipboardContentFormats.map { "\($0.description.isEmpty ? "(no description)" : $0.description)  —  \($0.format)" } },
                            selected: { [unowned self] in selectedFormat }, select: { [unowned self] in selectedFormat = $0 }),
                field(\.description).input("Description:").enabled(when: hasItems),
                field(\.format).input("Format:").enabled(when: hasItems),
                Hint("Variables: $result, $url, $shorturl, $thumbnailurl, $deletionurl, $filepath, $filename, $filenamenoext, $folderpath, $foldername and name tokens such as %y-%mo-%d."),
                Buttons([
                    Buttons.Button("Add") { [unowned self] in
                        model.app.clipboardContentFormats.append(ClipboardFormat(description: "New format"))
                        selectedFormat = model.app.clipboardContentFormats.count - 1
                    },
                    Buttons.Button("Remove", enabled: hasItems) { [unowned self] in
                        model.app.clipboardContentFormats.remove(at: selectedFormat)
                        selectedFormat = max(0, selectedFormat - 1)
                    }
                ])
            ])
        ]
    }

    private func upload() -> [FormControl] {
        let s = settings
        return [Card("Upload", [
            s.at(\.uploadLimit).number("Simultaneous upload limit:", 0...25),
            Hint("0 disables the limit."),
            s.at(\.maxUploadFailRetry).number("Retries when the server cannot be reached:", 0...5)
        ])]
    }

    private func historyPage() -> [FormControl] {
        let s = settings
        return [
            Card("History", [
                s.at(\.historySaveTasks).check("Save tasks to history"),
                s.at(\.historyCheckURL).check("Only save uploads if the URL is not empty").enabled { [model] in model.app.historySaveTasks }
            ]),
            Card("Recent tasks", [
                s.at(\.recentTasksShowInMainWindow).check("Show recent tasks in main window on startup"),
                s.at(\.recentTasksMaxCount).number("Maximum tasks in the main window:", 0...100000, step: 10),
                Hint("0 shows every item."),
                s.at(\.recentTasksShowInTrayMenu).check("Show recent tasks in the menu bar menu"),
                s.at(\.recentTasksTrayMenuMostRecentFirst).check("In the menu show most recent tasks first")
                    .enabled { [model] in model.app.recentTasksShowInTrayMenu }
            ])
        ]
    }

    private func proxy() -> [FormControl] {
        let s = settings
        let manual: () -> Bool = { [model] in model.app.proxyMethod == .manual }
        return [Card("Proxy", [
            s.at(\.proxyMethod).combo("Proxy configuration:"),
            s.at(\.proxyHost).input("Host:").enabled(when: manual),
            s.at(\.proxyPort).number("Port:", 0...65535).enabled(when: manual),
            s.at(\.proxyUsername).input("Username:").enabled(when: manual),
            s.at(\.proxyPassword).input("Password:", secure: true).enabled(when: manual),
            Hint("The proxy applies to uploads over HTTP. FTP, SFTP and email connect directly.")
        ])]
    }

    private func advanced() -> [FormControl] {
        let s = settings
        return [
            Card("Application", [
                s.at(\.binaryUnits).check("Use binary units"),
                s.at(\.showMostRecentTaskFirst).check("Show the most recent task first"),
                s.at(\.workflowsOnlyShowEdited).check("Show only customized workflows"),
                s.at(\.trayAutoExpandCaptureMenu).check("Automatically expand the capture menu in the menu bar"),
                s.at(\.showFileDeleteConfirmation).check("Ask for confirmation before deleting files")
            ]),
            Card("Hotkeys", [s.at(\.disableHotkeys).check("Disable hotkeys")]),
            Card("Upload", [
                s.at(\.disableUpload).check("Disable uploads"),
                s.at(\.showMultiUploadWarning).check("Warn before uploading more than 10 files"),
                s.at(\.showLargeFileSizeWarning).number("Large file warning threshold (MB):", 0...100_000, step: 10),
                Hint("0 turns the warning off.")
            ])
        ]
    }
}

/// Settings backups are zip files holding the JSON files.
enum Backup {
    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw UploadError("The zip file could not be processed.") }
    }

    static func write(from folder: URL, names: [String], to url: URL) throws {
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appendingPathComponent("sharex-export-\(UUID().uuidString)")
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        for name in names where manager.fileExists(atPath: folder.appendingPathComponent(name).path) {
            try manager.copyItem(at: folder.appendingPathComponent(name), to: staging.appendingPathComponent(name))
        }
        try? manager.removeItem(at: url)
        try ditto(["-c", "-k", staging.path, url.path])
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Restores the files ShareX knows by name, after checking that each holds JSON.
    static func read(_ url: URL, into folder: URL) throws -> [String] {
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appendingPathComponent("sharex-import-\(UUID().uuidString)")
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        try ditto(["-x", "-k", url.path, staging.path])
        var found: [(String, Data)] = []
        for name in AppModel.settingsFileNames + ["history.json"] {
            let file = staging.appendingPathComponent(name)
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let data = try Data(contentsOf: file)
            guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                throw UploadError("\(name) in the backup is damaged.")
            }
            found.append((name, data))
        }
        if found.isEmpty { throw UploadError("This zip file holds no Snipshot settings.") }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in found {
            let target = folder.appendingPathComponent(name)
            try data.write(to: target, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        return found.map(\.0)
    }
}
