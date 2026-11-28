// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The pages of ShareX's task settings window, for the settings this port acts on. The window edits
// either the default task settings or one hotkey's.

import AppKit
import SnipshotCore

@MainActor
final class TaskPages {
    private unowned let app: AppDelegate
    private var model: AppModel { app.model }
    weak var window: SettingsWindow?
    /// Nil when editing the default task settings.
    private let hotkey: UUID?
    private var selectedFilter = 0
    private var selectedAction = 0
    private var selectedWatch = 0

    init(app: AppDelegate, hotkey: UUID? = nil) {
        self.app = app
        self.hotkey = hotkey
    }

    private var isDefault: Bool { hotkey == nil }

    var task: Property<TaskSettings> {
        let model = app.model
        guard let hotkey else { return Property(get: { model.tasks }, set: { model.tasks = $0 }) }
        return Property(get: { model.hotkeys.hotkeys.first { $0.id == hotkey }?.task ?? TaskSettings() }, set: { value in
            if let index = model.hotkeys.hotkeys.firstIndex(where: { $0.id == hotkey }) { model.hotkeys.hotkeys[index].task = value }
        })
    }

    /// For a hotkey, a check box that turns a part of the settings from "default" into its own.
    private func section(_ title: String, _ path: WritableKeyPath<TaskSettings, Bool>, _ controls: [FormControl]) -> [FormControl] {
        if isDefault { return [Card(title, controls)] }
        let task = self.task
        let override = Check("Override \(title.lowercased()) settings", get: { !task.get()[keyPath: path] },
                             set: { task.at(path).set(!$0) })
        return [Card("", [override]), Card(title, controls).enabled { !task.get()[keyPath: path] }]
    }

    func pages() -> [SettingsPage] {
        var pages: [SettingsPage] = []
        func page(_ id: String, _ title: String, _ icon: String, depth: Int = 0, _ build: @escaping () -> [FormControl]) {
            pages.append(SettingsPage(id: id, title: title, icon: icon, depth: depth, build: build))
        }
        if !isDefault { page("task", "Task", "keyboard") { [unowned self] in taskPage() } }
        page("notifications", "Notifications", "bell") { [unowned self] in notifications() }
        page("image", "Image", "image") { [unowned self] in image() }
        page("thumbnail", "Thumbnail", "images", depth: 1) { [unowned self] in thumbnail() }
        page("capture", "Capture", "camera") { [unowned self] in capture() }
        page("region", "Region capture", "region", depth: 1) { [unowned self] in region() }
        page("recorder", "Screen recorder", "video", depth: 1) { [unowned self] in recorder() }
        page("naming", "File naming", "file-text") { [unowned self] in naming() }
        page("clipboardupload", "Clipboard upload", "upload-clipboard", depth: 1) { [unowned self] in clipboardUpload() }
        page("filters", "Uploader filters", "list-view", depth: 1) { [unowned self] in filters() }
        page("actions", "Actions", "terminal") { [unowned self] in actions() }
        if isDefault { page("watch", "Watch folders", "folder-tree") { [unowned self] in watchFolders() } }
        page("advanced", "Advanced", "sliders") { [unowned self] in advanced() }
        return pages
    }

    private func taskPage() -> [FormControl] {
        let task = self.task
        let model = self.model
        func flags<Flags: OptionSet>(_ options: [(Flags, String)], _ property: Property<Flags>) -> [FormControl]
        where Flags.Element == Flags {
            options.map { flag, title in
                Check(title, get: { property.get().contains(flag) }, set: { on in
                    var value = property.get()
                    if on { value.insert(flag) } else { value.remove(flag) }
                    property.set(value)
                })
            }
        }
        func override(_ title: String, _ path: WritableKeyPath<TaskSettings, Bool>) -> Check {
            Check(title, get: { !task.get()[keyPath: path] }, set: { task.at(path).set(!$0) })
        }
        let destinations = task.at(\.destinations)
        return [
            Card("Task", [
                Row("Task:", Combo(options: { Job.allCases.map { ($0.title, $0) } }, get: task.at(\.job).get, set: task.at(\.job).set)),
                task.at(\.description).input("Description:", placeholder: task.get().job.title)
            ]),
            Card("After capture tasks", [override("Override after capture tasks", \.useDefaultAfterCaptureJob)]
                 + [Columns(stride(from: 0, to: AfterCaptureTask.menu.count, by: 6).map { start in
                     Card("", flags(AfterCaptureTask.menu[start..<min(start + 6, AfterCaptureTask.menu.count)].map { ($0.task, $0.title) },
                                    task.at(\.afterCapture)))
                 }).enabled { !task.get().useDefaultAfterCaptureJob }]),
            Card("After upload tasks", [override("Override after upload tasks", \.useDefaultAfterUploadJob),
                                        Card("", flags(AfterUploadTask.menu.map { ($0.task, $0.title) }, task.at(\.afterUpload)))
                                            .enabled { !task.get().useDefaultAfterUploadJob }]),
            Card("Destinations", [
                override("Override destinations", \.useDefaultDestinations),
                Card("", [
                    destinations.at(\.image).combo("Image uploader:"), destinations.at(\.imageFile).combo("Image file uploader:"),
                    destinations.at(\.text).combo("Text uploader:"), destinations.at(\.textFile).combo("Text file uploader:"),
                    destinations.at(\.file).combo("File uploader:"), destinations.at(\.shortener).combo("URL shortener:"),
                    destinations.at(\.sharing).combo("URL sharing service:")
                ]).enabled { !task.get().useDefaultDestinations }
            ]),
            Card("Uploader accounts", [
                task.at(\.overrideFTP).check("Override FTP account"),
                Row("FTP account:", Combo(options: { model.uploads.ftpAccounts.enumerated().map { ($0.element.name, $0.offset) } },
                                          get: task.at(\.ftpIndex).get, set: task.at(\.ftpIndex).set))
                    .enabled { task.get().overrideFTP },
                task.at(\.overrideCustomUploader).check("Override custom uploader"),
                Row("Custom uploader:", Combo(options: { model.uploads.customUploaders.enumerated().map { ($0.element.title, $0.offset) } },
                                              get: task.at(\.customUploaderIndex).get, set: task.at(\.customUploaderIndex).set))
                    .enabled { task.get().overrideCustomUploader }
            ]),
            Card("Screenshots folder", [
                task.at(\.overrideScreenshotsFolder).check("Override screenshots folder"),
                task.at(\.screenshotsFolder).input("Folder:").enabled { task.get().overrideScreenshotsFolder },
                Buttons("Browse...") { [unowned self] in
                    if let url = Dialogs.files(directories: true, multiple: false, title: "Choose a folder").first {
                        task.at(\.screenshotsFolder).set(url.path)
                        window?.rebuild()
                    }
                }.enabled { task.get().overrideScreenshotsFolder }
            ])
        ]
    }

    private func notifications() -> [FormControl] {
        let general = task.at(\.general)
        func sound(_ title: String, _ use: Property<Bool>, _ path: Property<String>) -> [FormControl] {
            [use.check(title), path.input("Sound file:").enabled(when: use.get),
             Buttons("Browse...") { [unowned self] in
                 if let url = Dialogs.files(directories: false, multiple: false, title: "Choose a sound").first {
                     path.set(url.path)
                     window?.rebuild()
                 }
             }.enabled(when: use.get)]
        }
        let shown = general.at(\.showToastNotificationAfterTaskCompleted).get
        return section("General", \.useDefaultGeneralSettings, [
            general.at(\.playSoundAfterCapture).check("Play sound after capture is made"),
            general.at(\.playSoundAfterUpload).check("Play sound after task is completed"),
            general.at(\.playSoundAfterAction).check("Play sound after action is completed"),
            Card("Toast notification", [
                general.at(\.showToastNotificationAfterTaskCompleted).check("Show a notification after a task completes"),
                Row("Duration (seconds):", NumberInput(1...60, get: { Int(general.get().toastWindowDuration) },
                                                       set: { general.at(\.toastWindowDuration).set(Double($0)) })).enabled(when: shown),
                general.at(\.toastWindowPlacement).combo("Placement:").enabled(when: shown),
                general.at(\.toastWindowLeftClickAction).combo("Left click action:").enabled(when: shown),
                general.at(\.toastWindowRightClickAction).combo("Right click action:").enabled(when: shown),
                general.at(\.toastWindowAutoHide).check("Hide the notification automatically").enabled(when: shown)
            ]),
            Card("Custom sounds",
                 sound("Use custom capture sound", general.at(\.useCustomCaptureSound), general.at(\.customCaptureSoundPath))
                 + sound("Use custom task completed sound", general.at(\.useCustomTaskCompletedSound), general.at(\.customTaskCompletedSoundPath))
                 + sound("Use custom action completed sound", general.at(\.useCustomActionSound), general.at(\.customActionSoundPath))
                 + sound("Use custom error sound", general.at(\.useCustomErrorSound), general.at(\.customErrorSoundPath)))
        ])
    }

    private func image() -> [FormControl] {
        let image = task.at(\.image)
        return section("Image", \.useDefaultImageSettings, [
            image.at(\.imageFormat).combo("Image format:"),
            image.at(\.jpegQuality).number("JPEG quality:", 0...100, step: 5),
            image.at(\.autoUseJPEG).check("Automatically use JPEG when the image is large"),
            image.at(\.autoUseJPEGSize).number("Size limit (KiB):", 0...100_000, step: 256).enabled { image.get().autoUseJPEG },
            image.at(\.fileExistAction).combo("If the file already exists:")
        ])
    }

    private func thumbnail() -> [FormControl] {
        let image = task.at(\.image)
        return section("Image", \.useDefaultImageSettings, [
            Hint("Used by the after capture task \"Save thumbnail image to file\"."),
            image.at(\.thumbnailWidth).number("Width:", 0...10000, step: 10),
            image.at(\.thumbnailHeight).number("Height:", 0...10000, step: 10),
            Hint("A side set to 0 follows the other."),
            image.at(\.thumbnailName).input("File name suffix:"),
            image.at(\.thumbnailCheckSize).check("Only when the picture is larger than the thumbnail")
        ])
    }

    private func capture() -> [FormControl] {
        let capture = task.at(\.capture)
        func side(_ label: String, _ index: Int) -> FormControl {
            Row(label, NumberInput(-100_000...100_000, get: {
                let values = capture.get().customRegion
                return values.indices.contains(index) ? Int(values[index]) : 0
            }, set: { value in
                var values = capture.get().customRegion
                while values.count < 4 { values.append(0) }
                values[index] = Double(value)
                capture.at(\.customRegion).set(values)
            }))
        }
        return section("Capture", \.useDefaultCaptureSettings, [
            capture.at(\.showCursor).check("Show cursor in screenshots"),
            Row("Screenshot delay (seconds):", NumberInput(0...300, get: { Int(capture.get().screenshotDelay) },
                                                           set: { capture.at(\.screenshotDelay).set(Double($0)) })),
            capture.at(\.captureShadow).check("Capture the window shadow"),
            Card("Pre configured region (points)", [
                Columns([side("X:", 0), side("Y:", 1)].map { Card("", [$0]) }),
                Columns([side("Width:", 2), side("Height:", 3)].map { Card("", [$0]) }),
                Buttons("Select region...") { [unowned self] in
                    window?.window.orderOut(nil)
                    app.capture.selectRegion { rect in
                        if let rect {
                            capture.at(\.customRegion).set([rect.minX, rect.minY, rect.width, rect.height].map { Double($0.rounded()) })
                        }
                        self.window?.rebuild()
                        self.window?.show()
                    }
                }
            ]),
            Card("Pre configured window", [
                capture.at(\.customWindow).input("Window title or app name:"),
                Hint("The frontmost window whose title or app name contains this text is captured.")
            ])
        ])
    }

    private func customizeToolbar(_ saved: Property<[ToolbarItemOptions]>) {
        window?.present(ToolbarCustomizationView(items: ToolbarItem.items(saved.get())) { [weak self] options in
            saved.set(options)
            self?.window?.onChange?()
        })
    }

    private func region() -> [FormControl] {
        let region = task.at(\.capture).at(\.region)
        let info = region.at(\.showInfo).get, magnifier = region.at(\.showMagnifier).get
        return section("Capture", \.useDefaultCaptureSettings, [
            Card("Selection", [
                // Regions added one after another wait to be taken, so quick capture does not apply.
                region.at(\.quickCapture).check("Quick capture").enabled { !region.get().multiRegion },
                region.at(\.multiRegion).check("Multi region mode"),
                region.at(\.detectWindows).check("Detect windows under the pointer"),
                region.at(\.backgroundDimStrength).number("Background dim strength (%):", 0...100, step: 5),
                region.at(\.showCenterCrosshair).check("Show a crosshair in the middle of the selection"),
                region.at(\.showScreenCrosshair).check("Show a crosshair across the screen"),
                region.at(\.compactToolbar).check("Compact region capture toolbar"),
                region.at(\.useCustomToolbarButtonSize).check("Use custom toolbar button size"),
                region.at(\.toolbarButtonSize).number("Toolbar button size (pixels):", RegionOptions.toolbarButtonSizes)
                    .enabled { region.get().useCustomToolbarButtonSize },
                Buttons("Customize toolbar...") { [unowned self] in customizeToolbar(region.at(\.toolbarItems)) }
            ]),
            Card("Mouse actions", [
                region.at(\.rightClickAction).combo("Right click:"), region.at(\.middleClickAction).combo("Middle click:")
            ]),
            Card("Information and magnifier", [
                region.at(\.showInfo).check("Show position and size information"),
                region.at(\.useCustomInfoText).check("Use custom information text").enabled(when: info),
                region.at(\.customInfoText).input("Text:").enabled { info() && region.get().useCustomInfoText },
                Hint("Variables: $x, $y, $r, $g, $b, $hex, $HEX, $n"),
                region.at(\.showMagnifier).check("Show magnifier"),
                region.at(\.useSquareMagnifier).check("Square magnifier").enabled(when: magnifier),
                region.at(\.magnifierSize).number("Magnifier size:", 50...500, step: 10).enabled(when: magnifier),
                Row("Magnifier pixel count:", NumberInput(3...35, step: 2, get: { region.get().magnifierPixelCount },
                                                          set: { region.at(\.magnifierPixelCount).set($0 | 1) })).enabled(when: magnifier)
            ])
        ])
    }

    private func recorder() -> [FormControl] {
        let recording = task.at(\.capture).at(\.recording)
        func seconds(_ label: String, _ path: WritableKeyPath<RecordingOptions, Double>, _ range: ClosedRange<Double>) -> Row {
            Row(label, NumberInput(range, step: 0.1, get: { recording.get()[keyPath: path] },
                                   set: { recording.at(path).set($0) }))
        }
        let microphone = { recording.get().microphone }
        let cards: [FormControl] = [
            Card("Built-in screen recorder", [
                recording.at(\.systemAudio).check("Record system audio"),
                recording.at(\.microphone).check("Record microphone").enabled { ScreenRecorder.microphoneSupported },
                Row("Microphone:", Combo(options: { MicrophoneDevices.choices(selected: recording.get().microphoneDevice) },
                                         get: recording.at(\.microphoneDevice).get,
                                         set: recording.at(\.microphoneDevice).set)).enabled(when: microphone),
                recording.at(\.requireHardwareEncoder).check("Require hardware video encoding"),
                recording.at(\.bitrate).number("Video bitrate (kbps):", 100...200_000, step: 100)
            ]),
            Card("Recording", [
                recording.at(\.showBar).check("Show recorder bar before recording"),
                recording.at(\.framesPerSecond).number("Screen recording FPS:", 1...120),
                recording.at(\.gifFramesPerSecond).number("GIF FPS:", 1...30),
                recording.at(\.showCursor).check("Show cursor in recording"),
                recording.at(\.showTimer).check("Show recording timer"),
                recording.at(\.showButtonLabels).check("Show recording toolbar button labels"),
                recording.at(\.startDelayEnabled).check("Use start delay"),
                seconds("Start delay (seconds):", \.startDelay, 0...3600).enabled { recording.get().startDelayEnabled },
                recording.at(\.fixedDurationEnabled).check("Use fixed duration"),
                seconds("Duration (seconds):", \.fixedDuration, 0...86400).enabled { recording.get().fixedDurationEnabled }
            ]),
            Card("Encoding and capture", [
                recording.at(\.confirmAbort).check("Ask for confirmation when aborting")
            ])
        ]
        // ShareX shows these cards on the page itself, after a hotkey's override check box.
        if isDefault { return cards }
        let task = self.task
        let override = Check("Override capture settings", get: { !task.get().useDefaultCaptureSettings },
                             set: { task.at(\.useDefaultCaptureSettings).set(!$0) })
        return [Card("", [override])] + cards.map { $0.enabled { !task.get().useDefaultCaptureSettings } }
    }

    private func naming() -> [FormControl] {
        let upload = task.at(\.upload)
        let model = self.model
        let task = self.task
        func preview(_ pattern: String, window: Bool) -> String {
            var parser = NameParser(.fileName)
            parser.imageWidth = 1920
            parser.imageHeight = 1080
            parser.autoIncrement = model.app.nameParserAutoIncrementNumber
            parser.maxNameLength = task.get().advanced.namePatternMaxLength
            parser.maxTitleLength = task.get().advanced.namePatternMaxTitleLength
            if upload.get().useCustomTimeZone, let zone = TimeZone(identifier: upload.get().customTimeZone) { parser.timeZone = zone }
            if window {
                parser.windowTitle = "Task settings"
                parser.processName = "Snipshot"
            }
            return parser.parse(pattern)
        }
        let number = Property<Int>(get: { model.app.nameParserAutoIncrementNumber }, set: { model.app.nameParserAutoIncrementNumber = $0 })
        return section("Upload", \.useDefaultUploadSettings, [
            Card("Name patterns", [
                upload.at(\.namePattern).input("Capture or clipboard upload:"),
                Hint("Preview: \(preview(upload.get().namePattern, window: false))"),
                upload.at(\.namePatternActiveWindow).input("Window capture:"),
                Hint("Preview: \(preview(upload.get().namePatternActiveWindow, window: true))"),
                Hint("%y year, %mo month, %d day, %h hour, %mi minute, %s second, %ms millisecond, %pn app name, %t window title, %ra{10} random characters, %rn{4} random digits, %i increment, %unix time, %guid, %width, %height, %un user, %cn computer"),
                upload.at(\.fileUploadUseNamePattern).check("Use name pattern for file uploads"),
                upload.at(\.fileUploadReplaceProblematicCharacters).check("Replace URL problematic characters with underscores"),
                number.number("Auto increment number:", 0...1_000_000_000)
            ]),
            Card("Time zone", [
                upload.at(\.useCustomTimeZone).check("Use custom time zone"),
                Row("Time zone:", Combo(options: { TimeZone.knownTimeZoneIdentifiers.map { ($0, $0) } + [("UTC", "UTC")] },
                                        get: upload.at(\.customTimeZone).get, set: upload.at(\.customTimeZone).set))
                    .enabled { upload.get().useCustomTimeZone }
            ]),
            Card("URL replacement", [
                upload.at(\.urlRegexReplace).check("Replace result URL using a regular expression"),
                upload.at(\.urlRegexReplacePattern).input("Pattern:").enabled { upload.get().urlRegexReplace },
                upload.at(\.urlRegexReplaceReplacement).input("Replacement:").enabled { upload.get().urlRegexReplace }
            ])
        ])
    }

    private func clipboardUpload() -> [FormControl] {
        let upload = task.at(\.upload)
        return section("Upload", \.useDefaultUploadSettings, [
            upload.at(\.clipboardUploadURLContents).check("If the clipboard contains a file URL, download and upload it"),
            upload.at(\.clipboardUploadShortenURL).check("If the clipboard contains a URL, use the URL shortener"),
            upload.at(\.clipboardUploadShareURL).check("If the clipboard contains a URL, share it with the URL sharing service")
        ])
    }

    private func filters() -> [FormControl] {
        let list = task.at(\.upload).at(\.uploaderFilters)
        selectedFilter = min(selectedFilter, max(0, list.get().count - 1))
        let has: () -> Bool = { !list.get().isEmpty }
        func current() -> UploaderFilter { list.get().indices.contains(selectedFilter) ? list.get()[selectedFilter] : UploaderFilter() }
        func edit(_ change: (inout UploaderFilter) -> Void) {
            var all = list.get()
            guard all.indices.contains(selectedFilter) else { return }
            change(&all[selectedFilter])
            list.set(all)
        }
        func uploaders(_ kind: UploaderFilter.Kind) -> [(String, String)] {
            switch kind {
            case .file: return FileDestination.allCases.map { ($0.title, $0.rawValue) }
            case .image: return ImageDestination.allCases.filter { $0 != .fileUploader }.map { ($0.title, $0.rawValue) }
            case .text: return TextDestination.allCases.filter { $0 != .fileUploader }.map { ($0.title, $0.rawValue) }
            }
        }
        return section("Upload", \.useDefaultUploadSettings, [
            Hint("Files with these extensions go to the chosen uploader."),
            ListControl(rows: { list.get().map { filter in
                let name = uploaders(filter.kind).first { $0.1 == filter.uploader }?.0 ?? filter.uploader
                return "\(name)  —  \(filter.extensions)"
            } }, selected: { [unowned self] in selectedFilter }, select: { [unowned self] in selectedFilter = $0 }),
            Row("Uploader type:", Combo<UploaderFilter.Kind>.all(get: { current().kind }, set: { kind in
                edit { $0.kind = kind; $0.uploader = uploaders(kind)[0].1 }
            })).enabled(when: has),
            Row("Uploader:", Combo(options: { uploaders(current().kind) }, get: { current().uploader },
                                   set: { value in edit { $0.uploader = value } })).enabled(when: has),
            Row("Extensions:", Input(placeholder: "png, jpg", get: { current().extensions },
                                     set: { value in edit { $0.extensions = value } })).enabled(when: has),
            Buttons([
                Buttons.Button("Add") { [unowned self] in
                    list.set(list.get() + [UploaderFilter()])
                    selectedFilter = list.get().count - 1
                },
                Buttons.Button("Remove", enabled: has) { [unowned self] in
                    var all = list.get()
                    all.remove(at: selectedFilter)
                    list.set(all)
                }
            ])
        ])
    }

    private func actions() -> [FormControl] {
        let list = task.at(\.actions)
        selectedAction = min(selectedAction, max(0, list.get().count - 1))
        let has: () -> Bool = { !list.get().isEmpty }
        func field<Value>(_ path: WritableKeyPath<ExternalProgram, Value>) -> Property<Value> {
            Property(get: { [unowned self] in
                list.get().indices.contains(selectedAction) ? list.get()[selectedAction][keyPath: path] : ExternalProgram()[keyPath: path]
            }, set: { [unowned self] value in
                var all = list.get()
                guard all.indices.contains(selectedAction) else { return }
                all[selectedAction][keyPath: path] = value
                list.set(all)
            })
        }
        let rows = ListControl(rows: { list.get().map { "\($0.name.isEmpty ? "(unnamed)" : $0.name)  —  \($0.path)" } },
                               selected: { [unowned self] in selectedAction }, select: { [unowned self] in selectedAction = $0 })
        rows.checked = { list.get().indices.contains($0) && list.get()[$0].isActive }
        rows.toggle = { index in
            var all = list.get()
            all[index].isActive.toggle()
            list.set(all)
        }
        return section("Actions", \.useDefaultActions, [
            Hint("Checked actions run, in order, when the after capture task \"Perform actions\" is on."),
            rows,
            Buttons([
                Buttons.Button("Add") { [unowned self] in
                    var action = ExternalProgram()
                    action.name = "New action"
                    action.isActive = true
                    list.set(list.get() + [action])
                    selectedAction = list.get().count - 1
                },
                Buttons.Button("Duplicate", enabled: has) { [unowned self] in
                    list.set(list.get() + [list.get()[selectedAction]])
                    selectedAction = list.get().count - 1
                },
                Buttons.Button("Remove", enabled: has) { [unowned self] in
                    var all = list.get()
                    all.remove(at: selectedAction)
                    list.set(all)
                }
            ]),
            Card("Action", [
                field(\.name).input("Name:"),
                field(\.path).input("Program or app:", placeholder: "/usr/bin/sips"),
                Buttons("Browse...") { [unowned self] in
                    if let url = Dialogs.files(directories: false, multiple: false, title: "Choose a program").first {
                        field(\.path).set(url.path)
                        window?.rebuild()
                    }
                },
                field(\.args).input("Arguments:"),
                Hint("%input is the captured file and %output the file the action writes."),
                field(\.outputExtension).input("Output file extension:"),
                field(\.extensions).input("Only for extensions:", placeholder: "png, jpg"),
                field(\.deleteInputFile).check("Move the input file to the Trash when there is an output file")
            ]).enabled(when: has)
        ])
    }

    private func watchFolders() -> [FormControl] {
        let task = self.task
        let list = task.at(\.watchFolders)
        selectedWatch = min(selectedWatch, max(0, list.get().count - 1))
        let has: () -> Bool = { !list.get().isEmpty }
        func field<Value>(_ path: WritableKeyPath<WatchFolder, Value>) -> Property<Value> {
            Property(get: { [unowned self] in
                list.get().indices.contains(selectedWatch) ? list.get()[selectedWatch][keyPath: path] : WatchFolder()[keyPath: path]
            }, set: { [unowned self] value in
                var all = list.get()
                guard all.indices.contains(selectedWatch) else { return }
                all[selectedWatch][keyPath: path] = value
                list.set(all)
            })
        }
        let rows = ListControl(rows: { list.get().map { $0.path.isEmpty ? "(no folder)" : $0.path } },
                               selected: { [unowned self] in selectedWatch }, select: { [unowned self] in selectedWatch = $0 })
        rows.checked = { list.get().indices.contains($0) && list.get()[$0].enabled }
        rows.toggle = { index in
            var all = list.get()
            all[index].enabled.toggle()
            list.set(all)
        }
        return [Card("Watch folders", [
            task.at(\.watchFolderEnabled).check("Upload new files that appear in watched folders"),
            rows,
            Buttons([
                Buttons.Button("Add folder...") { [unowned self] in
                    guard let url = Dialogs.files(directories: true, multiple: false, title: "Choose a folder to watch").first else { return }
                    var folder = WatchFolder()
                    folder.path = url.path
                    list.set(list.get() + [folder])
                    selectedWatch = list.get().count - 1
                    window?.rebuild()
                },
                Buttons.Button("Remove", enabled: has) { [unowned self] in
                    var all = list.get()
                    all.remove(at: selectedWatch)
                    list.set(all)
                }
            ]),
            field(\.filter).input("File name filter:", placeholder: "*.png").enabled(when: has),
            field(\.includeSubdirectories).check("Include subfolders").enabled(when: has),
            field(\.moveToScreenshotsFolder).check("Move files to the screenshots folder before upload").enabled(when: has)
        ])]
    }

    private func advanced() -> [FormControl] {
        let a = task.at(\.advanced)
        return section("Advanced", \.useDefaultAdvancedSettings, [
            Card("General", [
                a.at(\.processImagesDuringFileUpload).check("Run after capture tasks on image files being uploaded"),
                a.at(\.processImagesDuringClipboardUpload).check("Run after capture tasks on clipboard image uploads"),
                a.at(\.useAfterCaptureTasksDuringFileUpload).check("Use \"Copy file path\" during file uploads"),
                a.at(\.textTaskSaveAsFile).check("Save uploaded text as a file"),
                a.at(\.autoClearClipboard).check("Clear the clipboard when an upload starts")
            ]),
            Card("Upload", [
                a.at(\.imageExtensions).input("Image extensions:"), a.at(\.textExtensions).input("Text extensions:"),
                a.at(\.textFileExtension).input("Text file extension:"), a.at(\.textFormat).input("Text format:")
            ]),
            Card("After upload", [
                a.at(\.resultForceHTTPS).check("Change http:// results to https://"),
                a.at(\.clipboardContentFormat).input("Clipboard content format:"),
                a.at(\.balloonTipContentFormat).input("Notification text format:"),
                a.at(\.openURLFormat).input("Open URL format:"),
                a.at(\.autoShortenURLLength).number("Shorten URLs longer than:", 0...10000, step: 10),
                Hint("0 turns automatic shortening off."),
                a.at(\.autoCloseAfterUploadForm).check("Close the After upload window after 60 seconds")
            ]),
            Card("Name pattern", [
                a.at(\.namePatternMaxLength).number("Maximum name length:", 1...200, step: 10),
                a.at(\.namePatternMaxTitleLength).number("Maximum window title length:", 1...200, step: 10)
            ])
        ])
    }
}
