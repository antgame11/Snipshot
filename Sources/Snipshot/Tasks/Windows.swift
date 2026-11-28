// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The notification shown after a task, the drag and drop upload window and watch folders.

import AppKit
import SnipshotCore

/// What a notification shows, laid out as a macOS banner: the picture with rounded corners, its
/// name and what happened under it, and a close button that appears under the pointer.
final class ToastContent: FlippedView {
    static let width: CGFloat = 340
    static let radius: CGFloat = 20
    private static let margin: CGFloat = 10

    private(set) var closeButton: NSButton!
    private(set) var pictureView: NSImageView?
    let titleLabel: NSTextField
    let detailLabel: NSTextField
    /// A left click, or with true a right click.
    var onClick: ((Bool) -> Void)?
    var onHover: ((Bool) -> Void)?
    var onClose: (() -> Void)?

    /// How large the picture is shown: as wide as the banner allows, and neither a sliver nor too
    /// tall.
    static func pictureSize(_ width: CGFloat, _ height: CGFloat) -> NSSize {
        let room = Self.width - margin * 2
        guard width > 0, height > 0 else { return NSSize(width: room, height: 120) }
        let fitted = min(room / width, 200 / height)
        return NSSize(width: max(1, (width * fitted).rounded()), height: max(1, (height * fitted).rounded()))
    }

    init(picture: CGImage?, title: String, detail: String) {
        titleLabel = NSTextField(labelWithString: title)
        detailLabel = NSTextField(labelWithString: detail)
        super.init(frame: .zero)
        let margin = Self.margin, width = Self.width
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingMiddle

        let textLeft: CGFloat, textTop: CGFloat, height: CGFloat
        if let picture {
            let size = Self.pictureSize(CGFloat(picture.width), CGFloat(picture.height))
            // A very wide picture leaves a strip at least this tall to sit in.
            let area = max(size.height, 64)
            let view = NSImageView(frame: NSRect(x: ((width - size.width) / 2).rounded(),
                                                 y: margin + ((area - size.height) / 2).rounded(),
                                                 width: size.width, height: size.height))
            view.image = NSImage(cgImage: picture, size: size)
            view.imageScaling = .scaleProportionallyUpOrDown
            view.wantsLayer = true
            view.layer?.cornerRadius = Self.radius - margin
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            addSubview(view)
            pictureView = view
            textLeft = margin + 4
            textTop = margin + area + 8
            height = textTop + 33 + margin
        } else {
            let icon = NSImageView(frame: NSRect(x: 14, y: 14, width: 36, height: 36))
            icon.image = NSImage(contentsOf: Resources.folder.appendingPathComponent("AppMark.png"))
            icon.imageScaling = .scaleProportionallyUpOrDown
            addSubview(icon)
            textLeft = 60
            textTop = 15
            height = 64
        }
        titleLabel.frame = NSRect(x: textLeft, y: textTop, width: width - textLeft - 14, height: 17)
        detailLabel.frame = NSRect(x: textLeft, y: textTop + 18, width: width - textLeft - 14, height: 16)
        addSubview(titleLabel)
        addSubview(detailLabel)

        let symbol = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
                .applying(.init(paletteColors: [.white, NSColor(white: 0.15, alpha: 0.75)])))
        closeButton = NSButton(image: symbol ?? NSImage(), target: self, action: #selector(closed))
        closeButton.isBordered = false
        closeButton.setAccessibilityLabel("Close")
        closeButton.frame = NSRect(x: 5, y: 5, width: 24, height: 24)
        closeButton.isHidden = true
        addSubview(closeButton)

        frame = NSRect(x: 0, y: 0, width: width, height: height)
        setAccessibilityLabel("\(title). \(detail)")
        trackMouse()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func closed() { onClose?() }

    /// Clicks anywhere but the close button are the notification's.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return !closeButton.isHidden && closeButton.frame.contains(local) ? super.hitTest(point) : self
    }

    override func mouseEntered(with event: NSEvent) {
        closeButton.isHidden = false
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        closeButton.isHidden = true
        onHover?(false)
    }

    override func mouseUp(with event: NSEvent) { onClick?(false) }
    override func rightMouseUp(with event: NSEvent) { onClick?(true) }
}

/// ShareX's toast notification, as a pane of Liquid Glass.
@MainActor
final class Notifications {
    private unowned let app: AppDelegate
    private var panel: NSPanel?
    /// Notifications on their way out.
    private var fading: [NSPanel] = []
    private var timer: Timer?

    init(app: AppDelegate) { self.app = app }

    /// Where a notification of a size goes on a screen, and how far it slides in from.
    nonisolated static func place(_ placement: String, size: NSSize, screen: NSRect) -> (origin: NSPoint, from: CGSize) {
        var origin = NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        var from = CGSize.zero
        if placement.hasPrefix("top") { origin.y = screen.maxY - size.height - 12; from.height = 16 }
        if placement.hasPrefix("bottom") { origin.y = screen.minY + 12; from.height = -16 }
        // At a side it comes in from that side, as macOS's own do.
        if placement.hasSuffix("Left") { origin.x = screen.minX + 12; from = CGSize(width: -40, height: 0) }
        if placement.hasSuffix("Right") { origin.x = screen.maxX - size.width - 12; from = CGSize(width: 40, height: 0) }
        return (origin, from)
    }

    static func panel(for content: ToastContent) -> NSPanel {
        let panel = NSPanel(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.appearance = NSAppearance(named: Theme.current.isDark ? .darkAqua : .aqua)
        panel.contentView = Glass.pane(radius: ToastContent.radius, content: content, tint: 0.35)
        return panel
    }

    func show(item: HistoryItem, text: String, settings: GeneralTaskSettings) {
        guard !app.isSnapshot else { return }
        close()
        let picture = app.main.thumbnails.memoryImage(for: item.id)
            ?? item.filePath.flatMap { ThumbnailCache.decode(path: $0, fitting: CGSize(width: 720, height: 480)) }
        let content = ToastContent(picture: picture, title: item.name, detail: text)
        let panel = Self.panel(for: content)
        let place = Self.place(settings.toastWindowPlacement.rawValue, size: content.frame.size,
                               screen: NSScreen.main?.visibleFrame ?? .zero)
        content.onClick = { [weak self] right in
            self?.perform(right ? settings.toastWindowRightClickAction : settings.toastWindowLeftClickAction, item: item)
            self?.close(animated: true)
        }
        content.onClose = { [weak self] in self?.close(animated: true) }
        let schedule = { [weak self] in
            guard settings.toastWindowAutoHide else { return }
            self?.timer = Timer.scheduledTimer(withTimeInterval: max(0.5, settings.toastWindowDuration), repeats: false) { _ in
                MainActor.assumeIsolated { self?.close(animated: true) }
            }
        }
        content.onHover = { [weak self] inside in
            self?.timer?.invalidate()
            if !inside { schedule() }
        }
        let final = NSRect(origin: place.origin, size: content.frame.size)
        panel.alphaValue = 0
        panel.setFrame(final.offsetBy(dx: place.from.width, dy: place.from.height), display: true)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(final, display: true)
        }
        self.panel = panel
        schedule()
    }

    private func perform(_ action: ToastClickAction, item: HistoryItem) {
        let file = item.filePath.map(URL.init(fileURLWithPath:))
        switch action {
        case .closeNotification: break
        case .openURL:
            if let url = URL(string: item.link), !item.link.isEmpty { NSWorkspace.shared.open(url) }
            else if let file { NSWorkspace.shared.open(file) }
        case .openFile: if let file { NSWorkspace.shared.open(file) }
        case .openFolder: if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        case .copyURL: AfterCapture.copy(item.link, to: .general)
        case .copyImage:
            if let path = item.filePath, let image = ThumbnailCache.decodeFull(path: path) { AfterCapture.copyImage(image, to: .general) }
        case .copyFile:
            if let file {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([file as NSURL])
            }
        case .copyFilePath: if let path = item.filePath { AfterCapture.copy(path, to: .general) }
        }
    }

    /// Closed before captures, so it is not in the picture: then it goes at once.
    func close(animated: Bool = false) {
        timer?.invalidate()
        timer = nil
        if !animated {
            fading.forEach { $0.orderOut(nil) }
            fading = []
        }
        guard let old = panel else { return }
        panel = nil
        guard animated else { return old.orderOut(nil) }
        fading.append(old)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            old.animator().alphaValue = 0
        }
        let gone = Timer(timeInterval: 0.22, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                old.orderOut(nil)
                self?.fading.removeAll { $0 === old }
            }
        }
        RunLoop.main.add(gone, forMode: .common)
    }
}

private final class DropView: FlippedView {
    var onDrop: (([URL], String?) -> Void)?
    private var isOver = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .string])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        (isOver ? theme.controlHover : theme.panel).setFill()
        bounds.fill()
        theme.accent.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1)).stroke()
        Icon.draw("upload", in: NSRect(x: bounds.midX - 20, y: bounds.midY - 32, width: 40, height: 40), color: theme.text)
        Text.draw("Drop to upload", in: NSRect(x: 0, y: bounds.midY + 14, width: bounds.width, height: 22), alignment: .center)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isOver = true
        needsDisplay = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isOver = false
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isOver = false
        needsDisplay = true
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let text = sender.draggingPasteboard.string(forType: .string)
        guard !urls.isEmpty || text != nil else { return false }
        DispatchQueue.main.async { [onDrop] in onDrop?(urls, text) }
        return true
    }
}

/// The small floating window that uploads what is dropped on it.
@MainActor
final class DropWindow {
    private var panel: NSPanel?

    func toggle(onDrop: @escaping ([URL], String?) -> Void) {
        if let panel, panel.isVisible {
            panel.close()
            return
        }
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let panel = NSPanel(contentRect: NSRect(x: screen.maxX - 190, y: screen.minY + 40, width: 150, height: 150),
                            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Drop upload"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let view = DropView(frame: NSRect(x: 0, y: 0, width: 150, height: 150))
        view.onDrop = onDrop
        panel.contentView = view
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

/// Uploads files as they appear in watched folders. Folders are looked at every two seconds, and a
/// file is taken once its size has stopped changing.
@MainActor
final class WatchFolders {
    private struct Watched {
        var settings: WatchFolder
        var seen: Set<String>
        var growing: [String: Int] = [:]
    }

    private var watched: [Watched] = []
    private var timer: Timer?
    var onFile: ((URL, WatchFolder) -> Void)?
    private var current: [WatchFolder] = []

    private func files(_ folder: WatchFolder) -> [String: Int] {
        guard !folder.path.isEmpty else { return [:] }
        let root = URL(fileURLWithPath: (folder.path as NSString).expandingTildeInPath)
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
        if !folder.includeSubdirectories { options.insert(.skipsSubdirectoryDescendants) }
        var result: [String: Int] = [:]
        let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: options)
        while let url = found?.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else { continue }
            if !folder.filter.isEmpty, fnmatch(folder.filter, url.lastPathComponent, FNM_CASEFOLD) != 0 { continue }
            result[url.path] = values.fileSize ?? 0
        }
        return result
    }

    func configure(enabled: Bool, folders: [WatchFolder]) {
        let wanted = enabled ? folders.filter { $0.enabled && !$0.path.isEmpty } : []
        guard wanted != current else { return }
        current = wanted
        // Files already there are left alone.
        watched = wanted.map { Watched(settings: $0, seen: Set(files($0).keys)) }
        timer?.invalidate()
        timer = nil
        if !watched.isEmpty {
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scan() }
            }
        }
    }

    func scan() {
        for index in watched.indices {
            let now = files(watched[index].settings)
            watched[index].seen.formIntersection(now.keys)
            for (path, size) in now where !watched[index].seen.contains(path) {
                if watched[index].growing[path] == size, size > 0 {
                    watched[index].seen.insert(path)
                    watched[index].growing[path] = nil
                    onFile?(URL(fileURLWithPath: path), watched[index].settings)
                } else {
                    watched[index].growing[path] = size
                }
            }
        }
    }
}
