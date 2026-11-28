// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's ApplicationConfig.cs, TaskSettings.cs and HotkeysConfig.cs, with ShareX's defaults.

import CoreGraphics
import Foundation

// MARK: Application settings

public struct ClipboardFormat: Codable, Equatable {
    public var description: String
    public var format: String
    public init(description: String = "", format: String = "$result") {
        self.description = description
        self.format = format
    }
}

public struct ApplicationSettings: Codable, Equatable {
    // General
    public var showTray = true
    public var silentRun = false
    public var rememberMainFormPosition = true
    public var rememberMainFormSize = true
    public var trayLeftClickAction = Job.toggleTrayMenu
    public var trayMiddleClickAction = Job.clipboardUpload
    public var alwaysOnTop = false
    // Theme
    public var theme = ThemeChoice.system
    public var compactMode = false
    public var useSystemAccentColor = true
    public static let defaultAccentColor = 0x8C8C8C
    public var accentColor = ApplicationSettings.defaultAccentColor
    /// Set once settings saved with ShareX's look have taken the Mac's.
    public var adoptedNativeLook = false
    // Paths
    public var useCustomScreenshotsPath = false
    public var customScreenshotsPath = ""
    public var saveImageSubFolderPattern = "%y-%mo"
    public var saveImageSubFolderPatternWindow = ""
    // Settings
    // Main window
    public var taskViewMode = TaskViewMode.thumbnails
    public var showColumns = true
    public var imagePreview = PreviewVisibility.automatic
    public var imagePreviewLocation = PreviewLocation.side
    public var imagePreviewWidth = 300.0
    public var imagePreviewHeight = 250.0
    public var showThumbnailTitle = true
    public var thumbnailTitleLocation = TitleLocation.top
    public var thumbnailWidth = 200
    public var thumbnailHeight = 150
    public var thumbnailClickAction = ThumbnailClickAction.standard
    public var columnWidths: [Double] = [150, 65, 125, 80, 55, 70]
    // Clipboard formats
    public var clipboardContentFormats: [ClipboardFormat] = []
    // Upload
    public var uploadLimit = 5
    public var maxUploadFailRetry = 1
    // History
    public var historySaveTasks = true
    public var historyCheckURL = false
    /// 0 lists every item; ShareX for Windows keeps the last 10.
    public var recentTasksMaxCount = 0
    public var recentTasksShowInMainWindow = true
    public var recentTasksShowInTrayMenu = true
    public var recentTasksTrayMenuMostRecentFirst = false
    // Proxy
    public var proxyMethod = ProxyMethod.automatic
    public var proxyHost = ""
    public var proxyPort = 0
    public var proxyUsername = ""
    public var proxyPassword = ""
    // Advanced
    public var binaryUnits = false
    public var showMostRecentTaskFirst = true
    public var workflowsOnlyShowEdited = false
    public var trayAutoExpandCaptureMenu = false
    public var showFileDeleteConfirmation = true
    public var disableHotkeys = false
    public var disableUpload = false
    public var showMultiUploadWarning = true
    public var showLargeFileSizeWarning = 100
    // State
    public var screenshotDelayJustOnce = false
    public var nameParserAutoIncrementNumber = 0
    public var lastRegion: [Double] = []
    /// The rectangles of a last region made of several.
    public var lastRegionParts: [[Double]] = []
    /// The area last recorded, kept apart from the last screenshot's as in ShareX.
    public var screenRecordRegion: [Double] = []
    public var mainWindowFrame: [Double] = []
    public var historySearch = ""
    public var historyRememberSearch = false
    public var imageHistoryHideMissing = true
    /// Set once hotkeys saved by a version without recording have been given the recording ones.
    public var addedRecordingHotkeys = false
    /// Set once settings saved before drawing tools have taken ShareX's middle click for them.
    public var addedDrawingTools = false
    /// Set once defaults saved under the app's earlier name have been replaced.
    public var renamedFromShareX = false
    /// The region capture's drawing tools, as they were last used.
    public var annotation = AnnotationOptions()

    public init() {}
}

// MARK: Task settings

public struct Destinations: Codable, Equatable {
    public var image = ImageDestination.imgur
    public var imageFile = FileDestination.dropbox
    public var text = TextDestination.pastebin
    public var textFile = FileDestination.dropbox
    public var file = FileDestination.dropbox
    public var shortener = URLShortenerDestination.isgd
    public var sharing = SharingDestination.email
    public init() {}
}

public struct GeneralTaskSettings: Codable, Equatable {
    public var playSoundAfterCapture = true
    /// ShareX's "Play sound after task is completed"; failures follow it too.
    public var playSoundAfterUpload = true
    public var playSoundAfterAction = true
    public var useCustomCaptureSound = false
    public var customCaptureSoundPath = ""
    public var useCustomTaskCompletedSound = false
    public var customTaskCompletedSoundPath = ""
    public var useCustomErrorSound = false
    public var customErrorSoundPath = ""
    public var useCustomActionSound = false
    public var customActionSoundPath = ""
    public var showToastNotificationAfterTaskCompleted = true
    public var toastWindowDuration = 3.0
    public var toastWindowPlacement = ToastPlacement.bottomRight
    public var toastWindowLeftClickAction = ToastClickAction.openURL
    public var toastWindowRightClickAction = ToastClickAction.closeNotification
    public var toastWindowAutoHide = true
    public init() {}
}

public struct ImageTaskSettings: Codable, Equatable {
    public var imageFormat = ImageFileFormat.png
    public var jpegQuality = 90
    public var autoUseJPEG = true
    public var autoUseJPEGSize = 2048
    public var fileExistAction = FileExistAction.ask
    public var thumbnailWidth = 200
    public var thumbnailHeight = 0
    public var thumbnailName = "-thumbnail"
    public var thumbnailCheckSize = false
    public init() {}
}

public struct RegionOptions: Codable, Equatable {
    public var detectWindows = true
    public var backgroundDimStrength = 20
    public var rightClickAction = RegionAction.removeShapeCancelCapture
    public var middleClickAction = RegionAction.swapToolType
    public var showInfo = true
    public var useCustomInfoText = false
    public var customInfoText = "X: $x, Y: $y$nR: $r, G: $g, B: $b$nHex: $hex"
    public var showMagnifier = true
    public var useSquareMagnifier = false
    public var magnifierSize = 150
    public var magnifierPixelCount = 15
    public var showCenterCrosshair = true
    public var showScreenCrosshair = false
    public var quickCapture = true
    public var multiRegion = false
    public var compactToolbar = false
    public var useCustomToolbarButtonSize = false
    public var toolbarButtonSize = 32
    /// The toolbar's arrangement and shortcuts; empty for ShareX's own.
    public var toolbarItems: [ToolbarItemOptions] = []
    public static let toolbarButtonSizes = 16...96
    public init() {}
}

/// ShareX's screen recording settings, with ShareX's defaults, for the system's own capture and
/// encoders.
public struct RecordingOptions: Codable, Equatable {
    public var systemAudio = true
    public var systemAudioGain = 1.0
    public var microphone = false
    /// The capture device's identifier; empty for the default microphone.
    public var microphoneDevice = ""
    public var microphoneGain = 1.0
    public var requireHardwareEncoder = true
    /// Kilobits per second.
    public var bitrate = 10000
    /// ShareX's recorder bar, shown to set up a recording before it starts.
    public var showBar = true
    public var framesPerSecond = 30
    public var gifFramesPerSecond = 15
    public var showCursor = true
    public var showTimer = true
    public var showButtonLabels = false
    public var startDelayEnabled = false
    public var startDelay = 3.0
    public var fixedDurationEnabled = false
    public var fixedDuration = 3.0
    public var confirmAbort = false
    public init() {}
}

public struct CaptureTaskSettings: Codable, Equatable {
    public var showCursor = true
    public var screenshotDelay = 0.0
    public var captureShadow = false
    /// x, y, width and height in points.
    public var customRegion: [Double] = [0, 0, 0, 0]
    public var customWindow = ""
    public var region = RegionOptions()
    public var recording = RecordingOptions()
    public init() {}
}

public struct UploaderFilter: Codable, Equatable {
    public enum Kind: String, Titled {
        case image, text, file
        public var title: String { rawValue.capitalized + " uploader" }
    }
    public var kind = Kind.file
    public var uploader = FileDestination.dropbox.rawValue
    public var extensions = ""
    public init(kind: Kind = .file, uploader: String = FileDestination.dropbox.rawValue, extensions: String = "") {
        self.kind = kind
        self.uploader = uploader
        self.extensions = extensions
    }

    public func matches(fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return extensions.lowercased().split(separator: ",").contains {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " .*")) == ext
        }
    }
}

public struct UploadTaskSettings: Codable, Equatable {
    public var namePattern = "%ra{10}"
    public var namePatternActiveWindow = "%pn_%ra{10}"
    public var fileUploadUseNamePattern = false
    public var fileUploadReplaceProblematicCharacters = false
    public var useCustomTimeZone = false
    public var customTimeZone = "UTC"
    public var urlRegexReplace = false
    public var urlRegexReplacePattern = "^https?://(.+)$"
    public var urlRegexReplaceReplacement = "https://$1"
    public var clipboardUploadURLContents = false
    public var clipboardUploadShortenURL = false
    public var clipboardUploadShareURL = false
    public var uploaderFilters: [UploaderFilter] = []
    public init() {}
}

public struct ExternalProgram: Codable, Equatable {
    public var isActive = false
    public var name = ""
    public var path = ""
    public var args = "\"%input\""
    public var outputExtension = ""
    public var extensions = ""
    public var hiddenWindow = false
    public var deleteInputFile = false
    public init() {}

    public func accepts(fileName: String) -> Bool {
        let wanted = extensions.lowercased().split(whereSeparator: { $0 == "," || $0 == " " })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".*")) }.filter { !$0.isEmpty }
        return wanted.isEmpty || wanted.contains((fileName as NSString).pathExtension.lowercased())
    }
}

public struct WatchFolder: Codable, Equatable {
    public var path = ""
    public var filter = ""
    public var includeSubdirectories = false
    public var moveToScreenshotsFolder = false
    public var enabled = true
    public init() {}
}

public struct AdvancedTaskSettings: Codable, Equatable {
    public var processImagesDuringFileUpload = false
    public var processImagesDuringClipboardUpload = false
    public var useAfterCaptureTasksDuringFileUpload = true
    public var textTaskSaveAsFile = true
    public var autoClearClipboard = false
    public var imageExtensions = "jpg, jpeg, png, gif, bmp, ico, tif, tiff, webp, heic"
    public var textExtensions = "txt, log, nfo, c, cpp, cc, cxx, h, hpp, hxx, cs, vb, html, htm, xhtml, xht, xml, css, js, php, bat, java, lua, py, pl, cfg, ini, dart, go, gohtml, swift, md, json, sh"
    public var textFileExtension = "txt"
    public var textFormat = "text"
    public var resultForceHTTPS = false
    public var clipboardContentFormat = "$result"
    public var balloonTipContentFormat = "$result"
    public var openURLFormat = "$result"
    public var autoShortenURLLength = 0
    public var autoCloseAfterUploadForm = false
    public var namePatternMaxLength = 100
    public var namePatternMaxTitleLength = 50
    public init() {}
}

public struct TaskSettings: Codable, Equatable {
    public var job = Job.none
    public var description = ""

    public var useDefaultAfterCaptureJob = true
    public var afterCapture: AfterCaptureTask = [.copyImageToClipboard, .saveImageToFile]
    public var useDefaultAfterUploadJob = true
    public var afterUpload: AfterUploadTask = [.copyURLToClipboard]
    public var useDefaultDestinations = true
    public var destinations = Destinations()

    public var overrideFTP = false
    public var ftpIndex = 0
    public var overrideCustomUploader = false
    public var customUploaderIndex = 0
    public var overrideScreenshotsFolder = false
    public var screenshotsFolder = ""

    public var useDefaultGeneralSettings = true
    public var general = GeneralTaskSettings()
    public var useDefaultImageSettings = true
    public var image = ImageTaskSettings()
    public var useDefaultCaptureSettings = true
    public var capture = CaptureTaskSettings()
    public var useDefaultUploadSettings = true
    public var upload = UploadTaskSettings()
    public var useDefaultActions = true
    public var actions: [ExternalProgram] = []
    public var useDefaultAdvancedSettings = true
    public var advanced = AdvancedTaskSettings()
    /// Used from the default task settings only.
    public var watchFolderEnabled = false
    public var watchFolders: [WatchFolder] = []

    public init(job: Job = .none) { self.job = job }

    public var displayName: String { description.isEmpty ? job.title : description }

    public var isUsingDefaultSettings: Bool {
        useDefaultAfterCaptureJob && useDefaultAfterUploadJob && useDefaultDestinations && !overrideFTP
            && !overrideCustomUploader && !overrideScreenshotsFolder && useDefaultGeneralSettings && useDefaultImageSettings
            && useDefaultCaptureSettings && useDefaultUploadSettings && useDefaultActions && useDefaultAdvancedSettings
    }

    /// The settings a task actually runs with: each part not overridden comes from the defaults.
    public func resolved(with defaults: TaskSettings) -> TaskSettings {
        var result = self
        if useDefaultAfterCaptureJob { result.afterCapture = defaults.afterCapture }
        if useDefaultAfterUploadJob { result.afterUpload = defaults.afterUpload }
        if useDefaultDestinations { result.destinations = defaults.destinations }
        if useDefaultGeneralSettings { result.general = defaults.general }
        if useDefaultImageSettings { result.image = defaults.image }
        if useDefaultCaptureSettings { result.capture = defaults.capture }
        if useDefaultUploadSettings { result.upload = defaults.upload }
        if useDefaultActions { result.actions = defaults.actions }
        if useDefaultAdvancedSettings { result.advanced = defaults.advanced }
        return result
    }
}

// MARK: Hotkeys

public struct KeyCombination: Codable, Equatable, Hashable {
    /// A macOS virtual key code, or -1 when no key is assigned.
    public var keyCode: Int
    /// Carbon modifier flags: command 256, shift 512, option 2048, control 4096.
    public var modifiers: Int

    public init(keyCode: Int = -1, modifiers: Int = 0) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let command = 256, shift = 512, option = 2048, control = 4096
    public var isValid: Bool { keyCode >= 0 }

    private static let names: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E",
        15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-",
        28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return", 37: "L", 38: "J", 39: "'",
        40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space", 50: "`",
        51: "Delete", 53: "Esc", 64: "F17", 65: "Num .", 67: "Num *", 69: "Num +", 71: "Clear", 75: "Num /", 76: "Enter",
        78: "Num -", 79: "F18", 80: "F19", 81: "Num =", 82: "Num 0", 83: "Num 1", 84: "Num 2", 85: "Num 3", 86: "Num 4",
        87: "Num 5", 88: "Num 6", 89: "Num 7", 90: "F20", 91: "Num 8", 92: "Num 9", 96: "F5", 97: "F6", 98: "F7", 99: "F3",
        100: "F8", 101: "F9", 103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
        114: "Help", 115: "Home", 116: "Page Up", 117: "Fwd Delete", 118: "F4", 119: "End", 120: "F2", 121: "Page Down",
        122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    /// Function keys can be a hotkey on their own; other keys need a modifier besides Shift.
    public var isUsable: Bool {
        let functionKeys: Set<Int> = [64, 79, 80, 90, 96, 97, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 118, 120, 122]
        return isValid && (functionKeys.contains(keyCode) || modifiers & (Self.command | Self.option | Self.control) != 0)
    }

    public var title: String {
        guard isValid else { return "None" }
        var text = ""
        if modifiers & Self.control != 0 { text += "⌃" }
        if modifiers & Self.option != 0 { text += "⌥" }
        if modifiers & Self.shift != 0 { text += "⇧" }
        if modifiers & Self.command != 0 { text += "⌘" }
        return text + (Self.names[keyCode] ?? "Key \(keyCode)")
    }
}

public struct HotkeyEntry: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var keys = KeyCombination()
    public var task = TaskSettings()
    public init(keys: KeyCombination = KeyCombination(), task: TaskSettings = TaskSettings()) {
        self.keys = keys
        self.task = task
    }
}

public struct HotkeysConfig: Codable, Equatable {
    public var hotkeys: [HotkeyEntry] = HotkeysConfig.defaults
    public init() {}

    /// ShareX's Print Screen shortcuts moved to Control+Option and number keys, which Mac keyboards have.
    public static var defaults: [HotkeyEntry] {
        let keys = KeyCombination.control | KeyCombination.option
        return [
            HotkeyEntry(keys: KeyCombination(keyCode: 21, modifiers: keys), task: TaskSettings(job: .rectangleRegion)),
            HotkeyEntry(keys: KeyCombination(keyCode: 20, modifiers: keys), task: TaskSettings(job: .printScreen)),
            HotkeyEntry(keys: KeyCombination(keyCode: 23, modifiers: keys), task: TaskSettings(job: .activeWindow))
        ] + recordingDefaults
    }

    /// ShareX's Shift+Print Screen and Control+Shift+Print Screen: Control+Option+6 and 7.
    public static var recordingDefaults: [HotkeyEntry] {
        let keys = KeyCombination.control | KeyCombination.option
        return [
            HotkeyEntry(keys: KeyCombination(keyCode: 22, modifiers: keys), task: TaskSettings(job: .screenRecorder)),
            HotkeyEntry(keys: KeyCombination(keyCode: 26, modifiers: keys), task: TaskSettings(job: .screenRecorderGIF))
        ]
    }

    /// Adds the recording hotkeys to a saved list that has none, leaving keys already taken alone.
    public mutating func addRecordingDefaults() {
        guard !hotkeys.contains(where: { $0.task.job.isRecording }) else { return }
        hotkeys += Self.recordingDefaults.filter { new in !hotkeys.contains { $0.keys == new.keys } }
    }
}
