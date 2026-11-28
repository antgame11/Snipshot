// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore

private final class ViewerWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Plays an animated GIF and leaves clicks to the view behind it.
private final class AnimationView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ViewerView: FlippedView {
    unowned var viewer: ImageViewer!
    var image: CGImage?
    var caption = ""
    private let animation = AnimationView()

    /// Shows `file` moving over the still picture, or removes the animation.
    func animate(_ file: String?) {
        guard let file, file.lowercased().hasSuffix(".gif"), let moving = NSImage(contentsOfFile: file) else {
            animation.image = nil
            animation.removeFromSuperview()
            return
        }
        animation.image = moving
        animation.imageScaling = .scaleProportionallyUpOrDown
        animation.animates = true
        addSubview(animation)
        needsLayout = true
        needsDisplay = true
    }

    private var pictureFrame: NSRect? {
        guard let image else { return nil }
        let scale = window?.backingScaleFactor ?? 2
        let natural = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return ThumbnailCache.aspectFit(natural, in: bounds.insetBy(dx: 24, dy: 48), upscale: false)
    }

    override func layout() {
        super.layout()
        if let pictureFrame { animation.frame = pictureFrame }
    }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0, alpha: 0.9).setFill()
        bounds.fill()
        if animation.superview == nil, let image, let pictureFrame { drawImage(image, in: pictureFrame) }
        Text.draw(caption, in: NSRect(x: 24, y: bounds.height - 40, width: bounds.width - 48, height: 28),
                  color: .white, alignment: .center)
    }

    override func mouseUp(with event: NSEvent) { viewer.close() }
    override func rightMouseUp(with event: NSEvent) { viewer.close() }

    override func scrollWheel(with event: NSEvent) {
        // Steps for a mouse wheel; trackpad gestures and their momentum are ignored.
        if event.phase == [], event.momentumPhase == [], event.scrollingDeltaY != 0 {
            viewer.step(event.scrollingDeltaY > 0 ? -1 : 1)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 126: viewer.step(-1)
        case 124, 125, 49: viewer.step(1)
        default: viewer.close()
        }
    }
}

/// A full screen look at a list of images. Arrows step through them; a click or any other key closes it.
@MainActor
final class ImageViewer {
    private let thumbnails: ThumbnailCache
    private var window: NSWindow?
    private weak var owner: NSWindow?
    private let view = ViewerView()
    private var items: [HistoryItem] = []
    private var position = 0

    init(thumbnails: ThumbnailCache) {
        self.thumbnails = thumbnails
        view.viewer = self
    }

    func show(_ item: HistoryItem, among items: [HistoryItem], over owner: NSWindow) {
        guard let screen = owner.screen ?? NSScreen.main else { return }
        self.owner = owner
        self.items = items
        position = items.firstIndex { $0.id == item.id } ?? 0
        let window = self.window ?? {
            let window = ViewerWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.level = .modalPanel
            window.isReleasedWhenClosed = false
            window.contentView = view
            return window
        }()
        self.window = window
        window.setFrame(screen.frame, display: false)
        load()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
    }

    private func load() {
        guard items.indices.contains(position) else { return close() }
        let item = items[position]
        view.image = thumbnails.memoryImage(for: item.id) ?? item.filePath.flatMap(ThumbnailCache.decodeFull)
        let size = view.image.map { "  •  \($0.width) x \($0.height)" } ?? ""
        view.caption = "\(position + 1) / \(items.count)  •  \(item.name)\(size)"
        view.animate(item.filePath)
        view.needsDisplay = true
    }

    func step(_ delta: Int) {
        guard !items.isEmpty else { return close() }
        position = (position + delta + items.count) % items.count
        load()
    }

    func close() {
        window?.orderOut(nil)
        view.image = nil
        view.animate(nil)
        items = []
        owner?.makeKey()
    }
}
