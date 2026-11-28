// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The system's symbols standing in for ShareX's icons in menus, toolbars and sidebars.

import AppKit

enum Symbol {
    /// The symbol for each of the interface's icon names.
    static let names: [String: String] = [
        "after-capture-tasks": "photo.badge.checkmark", "after-upload-tasks": "checkmark.icloud",
        "bar-chart": "chart.bar", "bell": "bell", "bold": "bold", "braces": "curlybraces", "bug": "ladybug",
        "camera": "camera", "check": "checkmark", "chevron-down": "chevron.down", "chevron-up": "chevron.up",
        "circle": "circle", "circle-check": "checkmark.circle",
        "circle-pause": "pause.circle", "circle-play": "play.circle", "circle-stop": "stop.circle", "circle-x": "xmark.circle",
        "clear-list": "rectangle.stack.badge.minus", "clipboard": "clipboard", "clipboard-check": "checkmark.rectangle.portrait",
        "clipboard-copy": "doc.on.clipboard", "clipboard-image": "photo.on.rectangle", "clipboard-link": "paperclip", "clipboard-list": "list.clipboard",
        "close": "xmark", "cloud-off": "icloud.slash", "cloud-upload": "icloud.and.arrow.up",
        "code": "chevron.left.forwardslash.chevron.right", "copy": "doc.on.doc", "crop": "crop",
        "custom-uploader-settings": "puzzlepiece.extension", "destination-settings": "network",
        "destinations": "globe", "download": "arrow.down.circle", "drag-drop-upload": "square.and.arrow.down.on.square",
        "edit": "pencil", "exit": "power", "external-link": "arrow.up.forward.square", "eye": "eye", "file": "doc",
        "file-code": "doc.badge.gearshape", "file-delete": "xmark.bin", "file-image": "photo", "file-path": "point.topleft.down.to.point.bottomright.curvepath",
        "file-text": "doc.text", "file-upload": "arrow.up.doc", "file-video": "video", "files": "doc.on.doc", "film": "film",
        "folder": "folder", "folder-bookmark": "folder.badge.gearshape", "folder-open": "folder", "folder-path": "folder.badge.questionmark", "folder-tree": "folder.badge.gearshape",
        "folder-upload": "folder.badge.plus", "fullscreen": "arrow.up.left.and.arrow.down.right", "grid": "square.grid.2x2",
        "heart": "heart", "history": "clock.arrow.circlepath", "image": "photo", "image-history": "photo.stack",
        "image-upload": "photo.badge.plus", "images": "photo.on.rectangle.angled", "info": "info.circle", "italic": "italic",
        "keyboard": "keyboard", "keyboard-off": "keyboard.badge.ellipsis", "last-region": "arrow.counterclockwise",
        "link": "link", "list-view": "list.bullet", "menu": "filemenu.and.selection", "message": "bubble.left",
        "message-check": "checkmark.bubble", "message-share": "arrowshape.turn.up.right", "messages": "bubble.left.and.bubble.right",
        "monitor": "display", "palette": "paintpalette", "pause": "pause", "play": "play", "pointer": "cursorarrow",
        "qr-code": "qrcode", "region": "rectangle.dashed", "region-transparent": "square.dashed", "reset": "arrow.counterclockwise",
        "ruler": "ruler", "save": "square.and.arrow.down", "save-as": "square.and.arrow.down.on.square",
        "scan": "qrcode.viewfinder", "screen-recording": "record.circle", "screenshots-folder": "folder", "settings": "gearshape",
        "share": "square.and.arrow.up", "short-link": "link.badge.plus", "shrink": "arrow.down.right.and.arrow.up.left",
        "sliders": "slider.horizontal.3", "stop": "stop", "tag": "tag", "terminal": "terminal", "theme": "circle.lefthalf.filled",
        "timer": "timer", "timer-off": "clock.badge.xmark", "toolbar": "menubar.rectangle", "trash": "trash",
        "upload": "arrow.up.circle", "upload-clipboard": "list.clipboard", "video": "video", "video-off": "video.slash",
        "warning": "exclamationmark.triangle", "window": "macwindow", "workflows": "point.3.connected.trianglepath.dotted"
    ]

    static func image(_ icon: String, size: CGFloat? = nil, weight: NSFont.Weight = .regular) -> NSImage? {
        guard let name = names[icon], let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        guard let size else { return image }
        return image.withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
}
