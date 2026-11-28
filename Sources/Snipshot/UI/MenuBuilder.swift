// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Ported from ShareX's MainMenuBuilder.cs, without the Tools, donation and social entries.

import AppKit
import SnipshotCore

@MainActor
struct MenuBuilder {
    unowned let app: AppDelegate
    /// The menu bar menu, where captures do not hide the main window first.
    let tray: Bool

    private var model: AppModel { app.model }
    private var uploads: Bool { !app.model.app.disableUpload }

    /// The sidebar: a short form of ShareX's navigation. Stats is in the history windows and Debug in
    /// the app's menu.
    func navigation() -> [NavigationSection] {
        let builder = self
        let app = self.app
        // Entries for uploading stay in place when uploads are off, so the layout does not move.
        return [
            NavigationSection(title: "Capture", icon: "camera", children: { builder.capture() }),
            NavigationSection(title: "Upload", icon: "upload", children: { builder.upload() }),
            NavigationSection(title: "History...", icon: "history") { app.showHistory() },
            NavigationSection(title: "Image history...", icon: "image-history") { app.showImageHistory() },
            NavigationSection(title: "Screenshots folder...", icon: "screenshots-folder") { app.openScreenshotsFolder() },
            NavigationSection(title: "Workflows", icon: "workflows", children: { builder.workflows() }),
            NavigationSection(title: "After capture tasks", icon: "after-capture-tasks", children: { builder.afterCapture() }),
            NavigationSection(title: "After upload tasks", icon: "after-upload-tasks", children: { builder.afterUpload() }),
            NavigationSection(title: "Destinations", icon: "destinations", children: { builder.destinations() }),
            NavigationSection(title: "Settings", icon: "settings", children: { builder.settings() }),
            NavigationSection(title: "About...", icon: "info") { app.showAbout() }
        ]
    }

    /// ShareX's settings windows.
    func settings() -> [MenuEntry] {
        let app = self.app
        return [
            MenuEntry(title: "Application settings...", icon: "settings") { app.showApplicationSettings() },
            MenuEntry(title: "Task settings...", icon: "sliders") { app.showTaskSettings(hotkey: nil) },
            MenuEntry(title: "Hotkey settings...", icon: "keyboard") { app.showHotkeySettings() },
            MenuEntry(title: "Destination settings...", icon: "destination-settings") { app.showDestinationSettings() },
            MenuEntry(title: "Custom uploader settings...", icon: "custom-uploader-settings") { app.showCustomUploaders() }
        ]
    }

    /// The menu bar menu, cut down from ShareX's to what is reached for often. Everything about how
    /// captures are handled is under Settings; Workflows and Image history are in the main window.
    func trayMenu() -> [MenuEntry] {
        let builder = self
        let app = self.app
        let model = self.model
        var entries: [MenuEntry] = []
        if model.app.trayAutoExpandCaptureMenu {
            entries += capture()
        } else {
            entries.append(MenuEntry(title: "Capture", icon: "camera", children: { builder.capture() }))
        }
        if uploads { entries.append(MenuEntry(title: "Upload", icon: "upload", children: { builder.upload() })) }
        entries.append(.separator)
        if model.app.recentTasksShowInTrayMenu, !recent().isEmpty {
            entries.append(MenuEntry(title: "Recent items", icon: "images", children: { builder.recent() }))
        }
        entries += [
            MenuEntry(title: "History...", icon: "history") { app.showHistory() },
            MenuEntry(title: "Screenshots folder...", icon: "screenshots-folder") { app.openScreenshotsFolder() },
            .separator,
            MenuEntry(title: "Settings", icon: "settings", children: { builder.traySettings() }),
            .separator
        ]
        if app.tasks.isUploading {
            entries.append(MenuEntry(title: "Stop all active uploads", icon: "circle-stop") { app.tasks.stopAll() })
        }
        entries.append(MenuEntry(title: "Show Snipshot", icon: "window") { app.main.show() })
        entries.append(MenuEntry(title: "Quit Snipshot", icon: "exit") { NSApp.terminate(nil) })
        return entries
    }

    /// The Settings submenu of the menu bar menu.
    func traySettings() -> [MenuEntry] {
        let builder = self
        let app = self.app
        let model = self.model
        var entries = [MenuEntry(title: "After capture tasks", icon: "after-capture-tasks", children: { builder.afterCapture() })]
        if uploads {
            entries.append(MenuEntry(title: "After upload tasks", icon: "after-upload-tasks", children: { builder.afterUpload() }))
            entries.append(MenuEntry(title: "Destinations", icon: "destinations", children: { builder.destinations() }))
        }
        entries.append(.separator)
        // The last two settings windows are only about uploading.
        entries += settings().prefix(uploads ? 5 : 3)
        entries.append(.separator)
        entries.append(MenuEntry(title: model.app.disableHotkeys ? "Enable hotkeys" : "Disable hotkeys",
                                 icon: model.app.disableHotkeys ? "keyboard" : "keyboard-off") { app.toggleHotkeys() })
        return entries
    }

    /// The last ten items, to open or copy.
    private func recent() -> [MenuEntry] {
        var items = Array(app.history.items.filter { $0.inMainWindow && ($0.filePath != nil || !$0.link.isEmpty) }.prefix(10))
        if !model.app.recentTasksTrayMenuMostRecentFirst { items.reverse() }
        let app = self.app
        return items.map { item in
            let title = item.link.isEmpty ? item.name : item.link
            return MenuEntry(title: title.count > 60 ? String(title.prefix(57)) + "..." : title,
                             icon: item.link.isEmpty ? "file-image" : "link", children: { [
                MenuEntry(title: "Copy", icon: "copy") {
                    ItemActions(app: app, selected: [item]).copy([item.link.isEmpty ? item.filePath ?? "" : item.link])
                },
                MenuEntry(title: "Open", icon: "external-link") { ItemActions(app: app, selected: [item]).openDefault() }
            ] })
        }
    }

    func capture() -> [MenuEntry] {
        let app = self.app
        let model = self.model
        let hide = !tray
        let builder = self
        let delay = Int(model.tasks.capture.screenshotDelay)
        return [
            MenuEntry(title: "Fullscreen", icon: "fullscreen") { app.capture.fullscreen(autoHide: hide) },
            MenuEntry(title: "Window", icon: "window", children: { builder.windows() }),
            MenuEntry(title: "Monitor", icon: "monitor", children: { builder.monitors() }),
            MenuEntry(title: "Region...", icon: "region") { app.capture.region(transparent: false, autoHide: hide) },
            MenuEntry(title: "Region (Transparent)...", icon: "region-transparent") {
                app.capture.region(transparent: true, autoHide: hide)
            },
            MenuEntry(title: "Last region", icon: "last-region") { app.capture.lastRegion(autoHide: hide) },
            // Choosing either again while recording stops it, as in ShareX.
            MenuEntry(title: "Screen recording...", icon: "screen-recording") {
                app.recording.toggle(.select, gif: false, autoHide: hide)
            },
            MenuEntry(title: "Screen recording (GIF)...", icon: "film") {
                app.recording.toggle(.select, gif: true, autoHide: hide)
            },
            .separator,
            MenuEntry(title: "Show cursor", icon: "pointer", isChecked: model.tasks.capture.showCursor, toggle: .checkBox) {
                model.tasks.capture.showCursor.toggle()
            },
            MenuEntry(title: "Screenshot delay: \(delay)s", icon: "timer", children: { builder.delays() })
        ]
    }

    private func windows() -> [MenuEntry] {
        let app = self.app
        let hide = !tray
        let entries = WindowList.windows(includingOwn: false).map { window in
            var title = window.title.isEmpty ? window.appName : window.title
            if title.count > 50 { title = String(title.prefix(47)) + "..." }
            return MenuEntry(title: title, icon: "window",
                             image: NSRunningApplication(processIdentifier: window.pid)?.icon) {
                app.capture.window(window, autoHide: hide)
            }
        }
        return entries.isEmpty ? [MenuEntry(title: "No windows found", icon: "window", isEnabled: false)] : entries
    }

    private func monitors() -> [MenuEntry] {
        let app = self.app
        let hide = !tray
        return NSScreen.screens.enumerated().map { index, screen in
            let size = screen.convertRectToBacking(screen.frame).size
            let id = screen.displayID
            return MenuEntry(title: "\(index + 1). \(Int(size.width))x\(Int(size.height))", icon: "monitor") {
                app.capture.monitor(id, autoHide: hide)
            }
        }
    }

    private func delays() -> [MenuEntry] {
        let model = self.model
        var entries = (0...5).map { delay in
            MenuEntry(title: "Screenshot delay: \(delay)s", icon: delay == 0 ? "timer-off" : "timer",
                      isChecked: Int(model.tasks.capture.screenshotDelay) == delay, toggle: .radio) {
                model.tasks.capture.screenshotDelay = Double(delay)
            }
        }
        entries.append(.separator)
        entries.append(MenuEntry(title: "Just once", icon: "timer", isChecked: model.app.screenshotDelayJustOnce, toggle: .checkBox) {
            model.app.screenshotDelayJustOnce.toggle()
        })
        return entries
    }

    func upload() -> [MenuEntry] {
        if !uploads { return [MenuEntry(title: "Uploads are disabled", icon: "cloud-off", isEnabled: false)] }
        let app = self.app
        return [Job.fileUpload, .folderUpload, .clipboardUpload, .uploadText, .uploadURL, .dragDropUpload, .shortenURL].map { job in
            MenuEntry(title: job == .clipboardUpload ? "Upload clipboard..." : job == .uploadURL ? "Upload URL..." : "\(job.title)...",
                      icon: job.icon) { app.perform(app.model.tasks.resolved(with: app.model.tasks), job: job, fromMenu: true) }
        }
    }

    func workflows() -> [MenuEntry] {
        let app = self.app
        let model = self.model
        var entries: [MenuEntry] = model.hotkeys.hotkeys.compactMap { entry in
            if entry.task.job == .none || (model.app.workflowsOnlyShowEdited && entry.task.isUsingDefaultSettings) { return nil }
            let title = entry.task.displayName + (entry.task.isUsingDefaultSettings ? "" : "*")
            return MenuEntry(title: title, icon: entry.task.job.icon, shortcut: entry.keys.isValid ? entry.keys.title : "") {
                app.perform(entry.task.resolved(with: app.model.tasks), job: entry.task.job, fromMenu: false)
            }
        }
        if !tray {
            if !entries.isEmpty { entries.append(.separator) }
            entries.append(MenuEntry(title: "Add workflows from Hotkey settings...", icon: "keyboard") { app.showHotkeySettings() })
        }
        return entries
    }

    func afterCapture() -> [MenuEntry] {
        let model = self.model
        return AfterCaptureTask.menu.filter { uploads || $0.task != .uploadImageToHost }.map { option in
            MenuEntry(title: option.title, icon: option.icon, isChecked: model.tasks.afterCapture.contains(option.task),
                      toggle: .checkBox) {
                model.tasks.afterCapture.formSymmetricDifference(option.task)
            }
        }
    }

    func afterUpload() -> [MenuEntry] {
        if !uploads { return [MenuEntry(title: "Uploads are disabled", icon: "cloud-off", isEnabled: false)] }
        let model = self.model
        return AfterUploadTask.menu.map { option in
            MenuEntry(title: option.title, icon: option.icon, isChecked: model.tasks.afterUpload.contains(option.task),
                      toggle: .checkBox) {
                model.tasks.afterUpload.formSymmetricDifference(option.task)
            }
        }
    }

    private func choices<Value: Titled>(_ path: WritableKeyPath<Destinations, Value>) -> [MenuEntry] {
        let model = self.model
        return Value.allCases.map { value in
            MenuEntry(title: value.title, isChecked: model.tasks.destinations[keyPath: path] == value, toggle: .radio) {
                model.tasks.destinations[keyPath: path] = value
            }
        }
    }

    /// Image and text destinations: choosing "File uploader" also asks which one.
    private func choices<Value: Titled>(_ path: WritableKeyPath<Destinations, Value>, fileValue: Value,
                                        file: WritableKeyPath<Destinations, FileDestination>) -> [MenuEntry] {
        let model = self.model
        return choices(path).enumerated().map { index, entry in
            var entry = entry
            if Array(Value.allCases)[index] == fileValue {
                entry.children = {
                    FileDestination.allCases.map { destination in
                        MenuEntry(title: destination.title,
                                  isChecked: model.tasks.destinations[keyPath: file] == destination
                                      && model.tasks.destinations[keyPath: path] == fileValue,
                                  toggle: .radio, action: {
                            model.tasks.destinations[keyPath: path] = fileValue
                            model.tasks.destinations[keyPath: file] = destination
                        })
                    }
                }
            }
            return entry
        }
    }

    func destinations() -> [MenuEntry] {
        if !uploads { return [MenuEntry(title: "Uploads are disabled", icon: "cloud-off", isEnabled: false)] }
        let current = model.tasks.destinations
        let builder = self
        let image = current.image == .fileUploader ? current.imageFile.title : current.image.title
        let text = current.text == .fileUploader ? current.textFile.title : current.text.title
        return [
            MenuEntry(title: "Image uploader: \(image)", icon: "image",
                      children: { builder.choices(\.image, fileValue: .fileUploader, file: \.imageFile) }),
            MenuEntry(title: "Text uploader: \(text)", icon: "file-text",
                      children: { builder.choices(\.text, fileValue: .fileUploader, file: \.textFile) }),
            MenuEntry(title: "File uploader: \(current.file.title)", icon: "file-upload", children: { builder.choices(\.file) }),
            MenuEntry(title: "URL shortener: \(current.shortener.title)", icon: "short-link",
                      children: { builder.choices(\.shortener) }),
            MenuEntry(title: "URL sharing service: \(current.sharing.title)", icon: "share",
                      children: { builder.choices(\.sharing) })
        ]
    }

    func debug() -> [MenuEntry] {
        let app = self.app
        var entries = [MenuEntry(title: "Show debug log...", icon: "file-text") { app.showDebugLog() }]
        if uploads {
            entries += [
                MenuEntry(title: "Test image upload", icon: "image-upload") { app.testUpload(.fileUpload, kind: "image") },
                MenuEntry(title: "Test text upload", icon: "file-upload") { app.testUpload(.uploadText, kind: "text") },
                MenuEntry(title: "Test file upload", icon: "upload") { app.testUpload(.fileUpload, kind: "file") },
                MenuEntry(title: "Test URL shortener", icon: "short-link") { app.testUpload(.shortenURL, kind: "shorten") },
                MenuEntry(title: "Test URL sharing", icon: "share") { app.testUpload(.shortenURL, kind: "share") }
            ]
        }
        return entries
    }

    /// Icons used outside menus, so a check can confirm each one exists.
    static let chromeIcons = ["caption-moon", "caption-sun", "caption-pin", "caption-unpin", "caption-minimize",
                              "caption-maximize", "caption-restore", "caption-close", "chevron-right", "chevron-down",
                              "chevron-up", "check", "edit", "info", "image", "history", "circle-check", "circle-x", "keyboard",
                              "heart", "timer", "upload", "circle-stop", "warning", "link", "file-text", "file", "settings",
                              "palette", "toolbar", "folder", "save", "window", "clipboard-list", "destinations", "sliders",
                              "bell", "images", "camera", "region", "upload-clipboard", "list-view", "terminal", "folder-tree",
                              "short-link", "file-upload", "custom-uploader-settings", "trash"]
}
