// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Enumerations from ShareX's Enums.cs, limited to what this port carries out.

import Foundation

/// A job a hotkey or workflow can run.
public enum Job: String, Codable, CaseIterable {
    case none
    case fileUpload, folderUpload, clipboardUpload, uploadText, uploadURL, dragDropUpload, shortenURL, stopUploads
    case printScreen, activeWindow, customWindow, activeMonitor, rectangleRegion, rectangleTransparent, customRegion, lastRegion
    case screenRecorder, screenRecorderActiveWindow, screenRecorderCustomRegion, screenRecorderLastRegion
    case screenRecorderGIF, screenRecorderGIFActiveWindow, screenRecorderGIFCustomRegion, screenRecorderGIFLastRegion
    case stopScreenRecording, pauseScreenRecording, abortScreenRecording
    case disableHotkeys, openMainWindow, openScreenshotsFolder, openHistory, openImageHistory, toggleTrayMenu, exitShareX

    public var title: String {
        switch self {
        case .none: return "None"
        case .fileUpload: return "Upload file"
        case .folderUpload: return "Upload folder"
        case .clipboardUpload: return "Upload from clipboard"
        case .uploadText: return "Upload text"
        case .uploadURL: return "Upload from URL"
        case .dragDropUpload: return "Drag and drop upload"
        case .shortenURL: return "Shorten URL"
        case .stopUploads: return "Stop all active uploads"
        case .printScreen: return "Capture entire screen"
        case .activeWindow: return "Capture active window"
        case .customWindow: return "Capture pre configured window"
        case .activeMonitor: return "Capture active monitor"
        case .rectangleRegion: return "Capture region"
        case .rectangleTransparent: return "Capture region (Transparent)"
        case .customRegion: return "Capture pre configured region"
        case .lastRegion: return "Capture last region"
        case .screenRecorder: return "Start/Stop screen recording"
        case .screenRecorderActiveWindow: return "Start/Stop screen recording using active window region"
        case .screenRecorderCustomRegion: return "Start/Stop screen recording using pre configured region"
        case .screenRecorderLastRegion: return "Start/Stop screen recording using last region"
        case .screenRecorderGIF: return "Start/Stop screen recording (GIF)"
        case .screenRecorderGIFActiveWindow: return "Start/Stop screen recording (GIF) using active window region"
        case .screenRecorderGIFCustomRegion: return "Start/Stop screen recording (GIF) using pre configured region"
        case .screenRecorderGIFLastRegion: return "Start/Stop screen recording (GIF) using last region"
        case .stopScreenRecording: return "Stop screen recording"
        case .pauseScreenRecording: return "Pause screen recording"
        case .abortScreenRecording: return "Abort screen recording"
        case .disableHotkeys: return "Disable/Enable hotkeys"
        case .openMainWindow: return "Open main window"
        case .openScreenshotsFolder: return "Open screenshots folder"
        case .openHistory: return "Open history window"
        case .openImageHistory: return "Open image history window"
        case .toggleTrayMenu: return "Toggle tray menu"
        case .exitShareX: return "Exit Snipshot"
        }
    }

    public var icon: String {
        switch self {
        case .none: return "circle"
        case .fileUpload: return "file-upload"
        case .folderUpload: return "folder-upload"
        case .clipboardUpload: return "upload-clipboard"
        case .uploadText: return "file-text"
        case .uploadURL: return "link"
        case .dragDropUpload: return "drag-drop-upload"
        case .shortenURL: return "short-link"
        case .stopUploads: return "circle-stop"
        case .printScreen: return "fullscreen"
        case .activeWindow, .customWindow, .openMainWindow: return "window"
        case .activeMonitor: return "monitor"
        case .rectangleRegion, .customRegion: return "region"
        case .rectangleTransparent: return "region-transparent"
        case .lastRegion: return "last-region"
        case .screenRecorder: return "screen-recording"
        case .screenRecorderActiveWindow: return "window"
        case .screenRecorderCustomRegion, .screenRecorderGIFCustomRegion: return "crop"
        case .screenRecorderLastRegion, .screenRecorderGIFLastRegion: return "circle-play"
        case .screenRecorderGIF, .screenRecorderGIFActiveWindow: return "film"
        case .stopScreenRecording: return "circle-stop"
        case .pauseScreenRecording: return "circle-pause"
        case .abortScreenRecording: return "circle-x"
        case .disableHotkeys: return "keyboard-off"
        case .openScreenshotsFolder: return "screenshots-folder"
        case .openHistory: return "history"
        case .openImageHistory: return "image-history"
        case .toggleTrayMenu: return "menu"
        case .exitShareX: return "exit"
        }
    }

    /// Whether the job belongs to the screen recorder.
    public var isRecording: Bool { Self.recordingJobs.contains(self) }

    private static let recordingJobs: [Job] = [
        .screenRecorder, .screenRecorderActiveWindow, .screenRecorderCustomRegion, .screenRecorderLastRegion,
        .screenRecorderGIF, .screenRecorderGIFActiveWindow, .screenRecorderGIFCustomRegion, .screenRecorderGIFLastRegion,
        .stopScreenRecording, .pauseScreenRecording, .abortScreenRecording
    ]

    public static let categories: [(title: String, jobs: [Job])] = [
        ("Upload", [.fileUpload, .folderUpload, .clipboardUpload, .uploadText, .uploadURL, .dragDropUpload, .shortenURL, .stopUploads]),
        ("Screen capture", [.printScreen, .activeWindow, .customWindow, .activeMonitor, .rectangleRegion, .rectangleTransparent,
                            .customRegion, .lastRegion]),
        ("Screen record", recordingJobs),
        ("Other", [.disableHotkeys, .openMainWindow, .openScreenshotsFolder, .openHistory, .openImageHistory, .toggleTrayMenu,
                   .exitShareX])
    ]
}

/// ShareX's AfterCaptureTasks, with the same bit values.
public struct AfterCaptureTask: OptionSet, Hashable, Codable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let copyImageToClipboard = AfterCaptureTask(rawValue: 1 << 6)
    public static let saveImageToFile = AfterCaptureTask(rawValue: 1 << 9)
    public static let saveImageToFileWithDialog = AfterCaptureTask(rawValue: 1 << 10)
    public static let saveThumbnailImageToFile = AfterCaptureTask(rawValue: 1 << 11)
    public static let performActions = AfterCaptureTask(rawValue: 1 << 12)
    public static let copyFileToClipboard = AfterCaptureTask(rawValue: 1 << 13)
    public static let copyFilePathToClipboard = AfterCaptureTask(rawValue: 1 << 14)
    public static let copyFolderPathToClipboard = AfterCaptureTask(rawValue: 1 << 15)
    public static let showInExplorer = AfterCaptureTask(rawValue: 1 << 16)
    public static let scanQRCode = AfterCaptureTask(rawValue: 1 << 18)
    public static let uploadImageToHost = AfterCaptureTask(rawValue: 1 << 21)
    public static let deleteFile = AfterCaptureTask(rawValue: 1 << 22)

    public static let menu: [(task: AfterCaptureTask, title: String, icon: String)] = [
        (.copyImageToClipboard, "Copy image to clipboard", "clipboard-image"),
        (.saveImageToFile, "Save image to file", "save"),
        (.saveImageToFileWithDialog, "Save image to file as...", "save-as"),
        (.saveThumbnailImageToFile, "Save thumbnail image to file", "image-download"),
        (.performActions, "Perform actions", "terminal"),
        (.copyFileToClipboard, "Copy file to clipboard", "clipboard-copy"),
        (.copyFilePathToClipboard, "Copy file path to clipboard", "clipboard-list"),
        (.copyFolderPathToClipboard, "Copy folder path to clipboard", "folder-bookmark"),
        (.showInExplorer, "Show file in Finder", "folder-open"),
        (.scanQRCode, "Scan QR code", "qr-code"),
        (.uploadImageToHost, "Upload image to host", "cloud-upload"),
        (.deleteFile, "Delete file locally", "trash")
    ]
}

public struct AfterUploadTask: OptionSet, Hashable, Codable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let showAfterUploadWindow = AfterUploadTask(rawValue: 1)
    public static let useURLShortener = AfterUploadTask(rawValue: 1 << 1)
    public static let shareURL = AfterUploadTask(rawValue: 1 << 2)
    public static let copyURLToClipboard = AfterUploadTask(rawValue: 1 << 3)
    public static let openURL = AfterUploadTask(rawValue: 1 << 4)
    public static let showQRCode = AfterUploadTask(rawValue: 1 << 5)

    public static let menu: [(task: AfterUploadTask, title: String, icon: String)] = [
        (.showAfterUploadWindow, "Show \"After upload\" window", "window"),
        (.useURLShortener, "Shorten URL", "short-link"),
        (.shareURL, "Share URL", "share"),
        (.copyURLToClipboard, "Copy URL to clipboard", "clipboard-link"),
        (.openURL, "Open URL", "external-link"),
        (.showQRCode, "Show QR code window", "qr-code")
    ]
}

/// A choice with a name shown in menus.
public protocol Titled: CaseIterable, Hashable, Codable, RawRepresentable where RawValue == String {
    var title: String { get }
}

public enum ImageDestination: String, Titled {
    case imgur, chevereto, vgyme, custom, fileUploader
    public var title: String {
        switch self {
        case .imgur: return "Imgur"
        case .chevereto: return "Chevereto"
        case .vgyme: return "vgy.me"
        case .custom: return "Custom image uploader"
        case .fileUploader: return "File uploader"
        }
    }
}

public enum TextDestination: String, Titled {
    case pastebin, paste2, pasteEe, gist, hastebin, oneTimeSecret, custom, fileUploader
    public var title: String {
        switch self {
        case .pastebin: return "Pastebin"
        case .paste2: return "Paste2"
        case .pasteEe: return "Paste.ee"
        case .gist: return "GitHub Gist"
        case .hastebin: return "Hastebin"
        case .oneTimeSecret: return "OneTimeSecret"
        case .custom: return "Custom text uploader"
        case .fileUploader: return "File uploader"
        }
    }
}

public enum FileDestination: String, Titled {
    case dropbox, ftp, oneDrive, googleDrive, puush, box, amazonS3, azureStorage, backblazeB2, ownCloud, immich, pushbullet
    case lambda, imgFish, pomf, uguu, seafile, streamable, sul, lobFile, transfersh, plik, sharedFolder, email, custom
    public var title: String {
        switch self {
        case .dropbox: return "Dropbox"
        case .ftp: return "FTP"
        case .oneDrive: return "OneDrive"
        case .googleDrive: return "Google Drive"
        case .puush: return "puush"
        case .box: return "Box"
        case .amazonS3: return "Amazon S3"
        case .azureStorage: return "Azure Storage"
        case .backblazeB2: return "Backblaze B2"
        case .ownCloud: return "ownCloud / Nextcloud"
        case .immich: return "Immich"
        case .pushbullet: return "Pushbullet"
        case .lambda: return "Lambda"
        case .imgFish: return "img.fish"
        case .pomf: return "Pomf"
        case .uguu: return "Uguu"
        case .seafile: return "Seafile"
        case .streamable: return "Streamable"
        case .sul: return "s-ul"
        case .lobFile: return "LobFile"
        case .transfersh: return "transfer.sh"
        case .plik: return "Plik"
        case .sharedFolder: return "Shared folder"
        case .email: return "Email"
        case .custom: return "Custom file uploader"
        }
    }
}

public enum URLShortenerDestination: String, Titled {
    case bitly, isgd, vgd, tinyurl, yourls, qrnet, polr, kutt, zeroWidth, custom
    public var title: String {
        switch self {
        case .bitly: return "bit.ly"
        case .isgd: return "is.gd"
        case .vgd: return "v.gd"
        case .tinyurl: return "tinyurl.com"
        case .yourls: return "yourls.org"
        case .qrnet: return "qr.net"
        case .polr: return "Polr"
        case .kutt: return "Kutt"
        case .zeroWidth: return "Zero Width Shortener"
        case .custom: return "Custom URL shortener"
        }
    }
}

public enum SharingDestination: String, Titled {
    case email, facebook, reddit, pinterest, tumblr, linkedIn, vk, pushbullet, googleLens, bingVisualSearch, custom
    public var title: String {
        switch self {
        case .email: return "Email"
        case .facebook: return "Facebook"
        case .reddit: return "Reddit"
        case .pinterest: return "Pinterest"
        case .tumblr: return "Tumblr"
        case .linkedIn: return "LinkedIn"
        case .vk: return "VK"
        case .pushbullet: return "Pushbullet"
        case .googleLens: return "Google Lens"
        case .bingVisualSearch: return "Bing Visual Search"
        case .custom: return "Custom URL sharing service"
        }
    }
}

public enum ImageFileFormat: String, Titled {
    case png, jpeg, gif, bmp, tiff
    public var title: String { rawValue.uppercased() }
    public var pathExtension: String { self == .jpeg ? "jpg" : self == .tiff ? "tif" : rawValue }
}

public enum FileExistAction: String, Titled {
    case ask, overwrite, uniqueName, cancel
    public var title: String {
        switch self {
        case .ask: return "Ask what to do"
        case .overwrite: return "Overwrite file"
        case .uniqueName: return "Append number to file name"
        case .cancel: return "Don't save"
        }
    }
}

public enum ToastPlacement: String, Titled {
    case topLeft, topCenter, topRight, middleLeft, middleCenter, middleRight, bottomLeft, bottomCenter, bottomRight
    public var title: String {
        ["topLeft": "Top left", "topCenter": "Top center", "topRight": "Top right", "middleLeft": "Middle left",
         "middleCenter": "Middle center", "middleRight": "Middle right", "bottomLeft": "Bottom left",
         "bottomCenter": "Bottom center", "bottomRight": "Bottom right"][rawValue]!
    }
}

public enum ToastClickAction: String, Titled {
    case closeNotification, openURL, openFile, openFolder, copyURL, copyImage, copyFile, copyFilePath
    public var title: String {
        switch self {
        case .closeNotification: return "Close notification"
        case .openURL: return "Open URL"
        case .openFile: return "Open file"
        case .openFolder: return "Open folder"
        case .copyURL: return "Copy URL"
        case .copyImage: return "Copy image"
        case .copyFile: return "Copy file"
        case .copyFilePath: return "Copy file path"
        }
    }
}

public enum RegionAction: String, Titled {
    case nothing, cancelCapture, removeShapeCancelCapture, captureFullscreen, captureActiveMonitor, captureSelection, swapToolType
    public var title: String {
        switch self {
        case .nothing: return "Do nothing"
        case .cancelCapture: return "Cancel capture"
        case .removeShapeCancelCapture: return "Remove selection or cancel capture"
        case .captureFullscreen: return "Capture fullscreen"
        case .captureActiveMonitor: return "Capture active monitor"
        case .captureSelection: return "Capture selection"
        case .swapToolType: return "Swap tool type"
        }
    }
}

public enum ThumbnailClickAction: String, Titled {
    case standard, select, openImageViewer, openFile, openFolder, openURL
    public var title: String {
        switch self {
        case .standard: return "Default"
        case .select: return "Select"
        case .openImageViewer: return "Open image viewer"
        case .openFile: return "Open file"
        case .openFolder: return "Open folder"
        case .openURL: return "Open URL"
        }
    }
}

public enum PreviewVisibility: String, Titled {
    case show, hide, automatic
    public var title: String { rawValue.capitalized }
}

public enum PreviewLocation: String, Titled {
    case side, bottom
    public var title: String { rawValue.capitalized }
}

public enum TitleLocation: String, Titled {
    case top, bottom
    public var title: String { rawValue.capitalized }
}

public enum TaskViewMode: String, Titled {
    case thumbnails, list
    public var title: String { self == .list ? "List view" : "Thumbnail view" }
}

public enum ThemeChoice: String, Titled {
    case dark, light, system
    public var title: String { self == .system ? "Follow system theme" : rawValue.capitalized }
}

public enum ProxyMethod: String, Titled {
    case none, manual, automatic
    public var title: String { self == .none ? "No proxy" : self == .manual ? "Manual" : "System proxy" }
}
