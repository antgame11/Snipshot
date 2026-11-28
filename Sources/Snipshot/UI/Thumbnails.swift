// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import AVFoundation
import ImageIO
import SnipshotCore

private final class FrameBox: @unchecked Sendable {
    var image: CGImage?
}

/// Decodes pictures and videos off the main thread at the size they are shown.
final class ThumbnailCache {
    private let cache = NSCache<NSString, CGImage>()
    private var loading: Set<String> = []
    private var failed: Set<String> = []
    private var listeners: [() -> Void] = []
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()
    /// Pictures of captures that have no file.
    private var memory: [UUID: CGImage] = [:]

    init() {
        cache.totalCostLimit = 256 * 1024 * 1024
    }

    func onLoad(_ listener: @escaping () -> Void) { listeners.append(listener) }
    func store(_ image: CGImage, for id: UUID) { memory[id] = image }
    func memoryImage(for id: UUID) -> CGImage? { memory[id] }
    func forget(_ ids: Set<UUID>) { ids.forEach { memory[$0] = nil } }

    /// Loads synchronously, no larger than `size`.
    static func decode(path: String, fitting size: CGSize) -> CGImage? {
        if isVideo(path) { return videoFrame(path: path, fitting: size) }
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              var height = properties[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation > 4 { swap(&width, &height) }
        let scale = min(1, min(size.width / width, size.height / height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int((max(width, height) * scale).rounded(.up)))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func isVideo(_ path: String) -> Bool {
        HistoryStore.videoExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// The first picture of a video.
    private static func videoFrame(path: String, fitting size: CGSize) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = size
        let done = DispatchSemaphore(value: 0)
        let frame = FrameBox()
        generator.generateCGImageAsynchronously(for: .zero) { image, _, _ in
            frame.image = image
            done.signal()
        }
        // A file that cannot be read in this time is shown by its icon instead.
        return done.wait(timeout: .now() + 5) == .success ? frame.image : nil
    }

    static func decodeFull(path: String) -> CGImage? {
        decode(path: path, fitting: CGSize(width: 100_000, height: 100_000))
    }

    private static func key(_ item: HistoryItem, _ size: CGSize) -> String {
        "\(item.filePath ?? "")|\(item.date.timeIntervalSince1970)|\(Int(size.width))x\(Int(size.height))"
    }

    /// Returns the picture when it is ready, and otherwise starts loading it.
    func image(for item: HistoryItem, fitting size: CGSize) -> CGImage? {
        if let image = memory[item.id] { return image }
        guard let path = item.filePath,
              HistoryStore.imageExtensions.contains((path as NSString).pathExtension.lowercased()) || Self.isVideo(path) else {
            return nil
        }
        let key = Self.key(item, size)
        if let image = cache.object(forKey: key as NSString) { return image }
        if loading.contains(key) || failed.contains(key) { return nil }
        loading.insert(key)
        queue.addOperation { [weak self] in
            let image = Self.decode(path: path, fitting: size)
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(key)
                if let image {
                    self.cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
                } else {
                    self.failed.insert(key)
                }
                self.listeners.forEach { $0() }
            }
        }
        return nil
    }

    /// Blocks until the picture is cached, for rendering the interface to a file.
    func preload(_ item: HistoryItem, fitting size: CGSize) {
        guard let path = item.filePath, let image = Self.decode(path: path, fitting: size) else { return }
        cache.setObject(image, forKey: Self.key(item, size) as NSString, cost: image.bytesPerRow * image.height)
    }

    static func aspectFit(_ imageSize: CGSize, in rect: NSRect, upscale: Bool = true) -> NSRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        var scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
        if !upscale { scale = min(scale, 1) }
        let size = NSSize(width: (imageSize.width * scale).rounded(), height: (imageSize.height * scale).rounded())
        return NSRect(x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }
}

/// What a view of history items needs from the window that owns it.
@MainActor
protocol ItemsHost: AnyObject {
    var items: [HistoryItem] { get }
    var selection: Selection { get set }
    var thumbnails: ThumbnailCache { get }
    var settings: ApplicationSettings { get }
    func selectionChanged()
    func state(of item: HistoryItem) -> TaskState?
    func open(_ item: HistoryItem, fromTitle: Bool)
    func doubleClicked(_ item: HistoryItem)
    func menu(onItem: Bool) -> [MenuEntry]
    func handleKey(_ event: NSEvent) -> Bool
    func copy(_ lines: [String])
}

/// Selection, mouse and keyboard behaviour shared by the thumbnail and list views.
class TaskItemsView: FlippedView, NSDraggingSource {
    unowned let host: ItemsHost
    var hoveredIndex: Int?
    private var pressedIndex: Int?
    private var pressPoint = NSPoint.zero
    private var dragged = false
    private var suppressClick = false
    private var rightPressed = false

    var items: [HistoryItem] { host.items }

    init(host: ItemsHost) {
        self.host = host
        super.init(frame: .zero)
        trackMouse()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    // Implemented by the subclasses.
    func rect(forItem index: Int) -> NSRect { .zero }
    func index(at point: NSPoint) -> Int? { nil }
    func reload() {}
    func clicked(_ index: Int, at point: NSPoint) {}
    func visibleRange() -> Range<Int> { 0..<items.count }

    override func mouseMoved(with event: NSEvent) {
        let new = index(at: location(of: event))
        if new != hoveredIndex { hoveredIndex = new; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredIndex != nil { hoveredIndex = nil; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            rightMouseUp(with: event)
            return
        }
        window?.makeFirstResponder(self)
        let point = location(of: event)
        dragged = false
        pressPoint = point
        pressedIndex = index(at: point)
        guard let index = pressedIndex else {
            host.selection.clear()
            host.selectionChanged()
            return
        }
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        suppressClick = command || shift
        host.selection.click(index, ids: items.map(\.id), toggle: command, extend: shift)
        host.selectionChanged()
        if event.clickCount == 2, !suppressClick, index < items.count { host.doubleClicked(items[index]) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragged, pressedIndex != nil else { return }
        let point = location(of: event)
        guard hypot(point.x - pressPoint.x, point.y - pressPoint.y) > 5 else { return }
        dragged = true

        // Dragging a card out carries the selected files with it.
        let selected = items.filter { host.selection.contains($0.id) }
        let dragItems: [NSDraggingItem] = selected.compactMap { item in
            guard let path = item.filePath, FileManager.default.fileExists(atPath: path) else { return nil }
            let dragging = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: path) as NSURL)
            let size = CGSize(width: 96, height: 72)
            let picture = ThumbnailCache.decode(path: path, fitting: size).map { NSImage(cgImage: $0, size: .zero) }
                ?? NSWorkspace.shared.icon(forFile: path)
            dragging.setDraggingFrame(NSRect(x: point.x - 48, y: point.y - 36, width: size.width, height: size.height),
                                      contents: picture)
            return dragging
        }
        if !dragItems.isEmpty { beginDraggingSession(with: dragItems, event: event, source: self) }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func mouseUp(with event: NSEvent) {
        let point = location(of: event)
        if event.clickCount == 1, !dragged, !suppressClick, let pressedIndex, index(at: point) == pressedIndex {
            clicked(pressedIndex, at: point)
        }
        pressedIndex = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        NativeMenu.shared.close()
        rightPressed = true
        if let index = index(at: location(of: event)), !host.selection.contains(items[index].id) {
            host.selection.click(index, ids: items.map(\.id), toggle: false, extend: false)
            host.selectionChanged()
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        guard rightPressed, let window else { return }
        rightPressed = false
        let screen = window.convertPoint(toScreen: event.locationInWindow)
        let onItem = index(at: location(of: event)) != nil
        let host = self.host
        NativeMenu.shared.show({ host.menu(onItem: onItem) }, at: screen)
    }

    override func keyDown(with event: NSEvent) {
        if !host.handleKey(event) { super.keyDown(with: event) }
    }

    // The Edit menu's Command+C and Command+A arrive as these actions.
    @objc func copy(_ sender: Any?) {
        let selected = items.filter { host.selection.contains($0.id) }
        // The address when there is one, and the file path otherwise.
        let lines = selected.compactMap { $0.link.isEmpty ? $0.filePath : $0.link }
        if !lines.isEmpty { host.copy(lines) }
    }

    override func selectAll(_ sender: Any?) {
        host.selection.selectAll(items.map(\.id))
        host.selectionChanged()
        needsDisplay = true
    }

    func scrollToItem(_ index: Int) {
        guard index >= 0, index < items.count else { return }
        scrollToVisible(rect(forItem: index))
    }
}

/// ShareX's thumbnail view: cards of a fixed size filling rows from the left.
final class ThumbnailGridView: TaskItemsView, NSViewToolTipOwner {
    private static let margin: CGFloat = 6

    private var thumbnail: CGSize {
        CGSize(width: max(96, host.settings.thumbnailWidth), height: max(72, host.settings.thumbnailHeight))
    }
    private var titleHeight: CGFloat { host.settings.showThumbnailTitle ? 21 : 0 }
    /// The card with its margin: padding and border around the title and picture.
    private var cell: CGSize { CGSize(width: thumbnail.width + 18, height: thumbnail.height + titleHeight + 18) }

    private var columns: Int { max(1, Int((bounds.width - Self.margin * 2) / cell.width)) }

    var decodeSize: CGSize {
        let scale = window?.backingScaleFactor ?? 2
        return CGSize(width: thumbnail.width * scale, height: thumbnail.height * scale)
    }

    /// The card's bordered box.
    override func rect(forItem index: Int) -> NSRect {
        NSRect(x: Self.margin + CGFloat(index % columns) * cell.width + 4,
               y: Self.margin + CGFloat(index / columns) * cell.height + 4,
               width: cell.width - 8, height: cell.height - 8)
    }

    private func titleRect(_ card: NSRect) -> NSRect {
        guard host.settings.showThumbnailTitle else { return .zero }
        let top = host.settings.thumbnailTitleLocation == .top
        return NSRect(x: card.minX + 5, y: top ? card.minY + 5 : card.maxY - 23, width: thumbnail.width, height: 18)
    }

    private func previewRect(_ card: NSRect) -> NSRect {
        let top = host.settings.thumbnailTitleLocation == .top
        return NSRect(x: card.minX + 5, y: card.minY + 5 + (top ? titleHeight : 0), width: thumbnail.width, height: thumbnail.height)
    }

    override func index(at point: NSPoint) -> Int? {
        let column = Int(floor((point.x - Self.margin) / cell.width))
        let row = Int(floor((point.y - Self.margin) / cell.height))
        guard column >= 0, column < columns, row >= 0 else { return nil }
        let index = row * columns + column
        return index < items.count && rect(forItem: index).contains(point) ? index : nil
    }

    override func reload() {
        guard let scroll = enclosingScrollView else { return }
        let width = scroll.contentSize.width
        let columns = max(1, Int((width - Self.margin * 2) / cell.width))
        let rows = (items.count + columns - 1) / columns
        let height = max(scroll.contentSize.height, CGFloat(rows) * cell.height + Self.margin * 2)
        setFrameSize(NSSize(width: width, height: height))
        hoveredIndex = nil
        window?.invalidateCursorRects(for: self)
        updateToolTips()
        needsDisplay = true
    }

    override func visibleRange() -> Range<Int> {
        let visible = visibleRect
        let first = max(0, Int((visible.minY - Self.margin) / cell.height))
        let last = max(first, Int((visible.maxY - Self.margin) / cell.height))
        let count = items.count
        let start = min(count, first * columns)
        return start..<max(start, min(count, (last + 1) * columns))
    }

    func updateToolTips() {
        removeAllToolTips()
        for index in visibleRange() {
            let card = rect(forItem: index)
            addToolTip(host.settings.showThumbnailTitle ? titleRect(card) : previewRect(card), owner: self, userData: nil)
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        guard let index = index(at: point) else { return "" }
        let item = items[index]
        return [item.filePath ?? item.name, item.link].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    override func resetCursorRects() {
        for index in visibleRange() {
            let card = rect(forItem: index)
            if host.settings.showThumbnailTitle { addCursorRect(titleRect(card), cursor: .pointingHand) }
            addCursorRect(previewRect(card), cursor: .pointingHand)
        }
    }

    override func clicked(_ index: Int, at point: NSPoint) {
        let card = rect(forItem: index)
        if titleRect(card).contains(point) {
            host.open(items[index], fromTitle: true)
        } else if previewRect(card).contains(point) {
            host.open(items[index], fromTitle: false)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let items = self.items
        let firstRow = max(0, Int((dirtyRect.minY - Self.margin) / cell.height))
        let lastRow = max(firstRow, Int((dirtyRect.maxY - Self.margin) / cell.height))
        let start = min(items.count, firstRow * columns)
        let end = min(items.count, (lastRow + 1) * columns)

        for index in start..<end {
            let item = items[index]
            let card = rect(forItem: index)
            let highlighted = host.selection.contains(item.id) || hoveredIndex == index

            let path = NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            (highlighted ? theme.controlHover : theme.control).setFill()
            path.fill()
            (highlighted ? theme.accent : theme.border).setStroke()
            path.stroke()

            if host.settings.showThumbnailTitle { Text.draw(item.name, in: titleRect(card), alignment: .center) }

            let preview = previewRect(card)
            theme.panel.setFill()
            let clip = NSBezierPath(roundedRect: preview, xRadius: 4, yRadius: 4)
            clip.fill()
            if let image = host.thumbnails.image(for: item, fitting: decodeSize) {
                NSGraphicsContext.saveGraphicsState()
                clip.addClip()
                drawImage(image, in: ThumbnailCache.aspectFit(CGSize(width: image.width, height: image.height), in: preview))
                NSGraphicsContext.restoreGraphicsState()
                if item.filePath.map(ThumbnailCache.isVideo) == true {
                    let badge = NSRect(x: preview.midX - 25, y: preview.midY - 25, width: 50, height: 50)
                    NSColor(hex: 0x181818, alpha: 0.72).setFill()
                    NSBezierPath(ovalIn: badge).fill()
                    Icon.draw("play", in: badge.insetBy(dx: 16, dy: 16), color: .white)
                }
            } else {
                let isVideo = item.filePath.map(ThumbnailCache.isVideo) == true
                let icon = item.type == .url ? "link" : item.type == .text ? "file-text" : item.type == .image ? "image"
                    : isVideo ? "file-video" : "file"
                Icon.draw(icon, in: NSRect(x: preview.midX - 21, y: preview.midY - 21, width: 42, height: 42),
                          color: theme.text)
            }

            switch host.state(of: item) {
            case .queued:
                Text.draw("In queue", in: NSRect(x: preview.minX, y: preview.maxY - 26, width: preview.width, height: 20),
                          alignment: .center)
            case .working(let progress):
                let bar = NSRect(x: preview.minX, y: preview.maxY - 5, width: preview.width, height: 5)
                theme.separator.setFill()
                bar.fill()
                theme.accent.setFill()
                NSRect(x: bar.minX, y: bar.minY, width: bar.width * progress, height: bar.height).fill()
            case .failed:
                let badge = NSRect(x: preview.maxX - 33, y: preview.minY + 5, width: 28, height: 22)
                NSColor(hex: 0xB91C1C, alpha: 0.85).setFill()
                NSBezierPath(roundedRect: badge, xRadius: 4, yRadius: 4).fill()
                Icon.draw("warning", in: NSRect(x: badge.midX - 7, y: badge.midY - 7, width: 14, height: 14), color: .white)
            case .stopped:
                Icon.draw("circle-stop", in: NSRect(x: preview.maxX - 27, y: preview.minY + 6, width: 20, height: 20), color: theme.text)
            case nil:
                break
            }
        }
    }
}

struct ListColumn {
    var title: String
    var width: CGFloat
    var value: (HistoryItem, TaskState?) -> String
}

/// The header of a list view, with draggable column edges. The last column fills the rest.
final class TaskListHeaderView: FlippedView {
    static let height: CGFloat = 24
    var columns: () -> [ListColumn] = { [] }
    var resize: ((Int, CGFloat) -> Void)?
    private let leading: CGFloat = 22
    private var resizing: Int?
    private var lastX: CGFloat = 0

    private var edges: [CGFloat] {
        var x = leading
        return columns().dropLast().map { x += $0.width; return x }
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        theme.toolbar.setFill()
        bounds.fill()
        theme.separator.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        var x = leading
        let all = columns()
        for (index, column) in all.enumerated() {
            let last = index == all.count - 1
            let width = last ? max(0, bounds.width - x) : column.width
            Text.draw(column.title, in: NSRect(x: x + 4, y: 0, width: max(0, width - 8), height: bounds.height - 1),
                      font: Theme.font(12, .semibold))
            x += width
            if !last {
                theme.separator.setFill()
                NSRect(x: x - 1, y: 5, width: 1, height: bounds.height - 11).fill()
            }
        }
    }

    override func resetCursorRects() {
        for x in edges { addCursorRect(NSRect(x: x - 4, y: 0, width: 7, height: bounds.height), cursor: .resizeLeftRight) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = location(of: event)
        resizing = edges.firstIndex { abs($0 - point.x) <= 4 }
        lastX = point.x
    }

    override func mouseDragged(with event: NSEvent) {
        guard let resizing else { return }
        let x = location(of: event).x
        resize?(resizing, (x - lastX).rounded())
        lastX = x.rounded()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func mouseUp(with event: NSEvent) { resizing = nil }
}

final class TaskListView: TaskItemsView {
    private static let rowHeight: CGFloat = 22
    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter
    }()
    var columns: () -> [ListColumn] = { [] }

    static func statusIcon(_ item: HistoryItem, _ state: TaskState?) -> String {
        switch state {
        case .queued: return "timer"
        case .working: return "upload"
        case .failed: return "circle-x"
        case .stopped: return "circle-stop"
        case nil: return item.isNew ? "circle-check" : "history"
        }
    }

    override func rect(forItem index: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(index) * Self.rowHeight, width: bounds.width, height: Self.rowHeight)
    }

    override func index(at point: NSPoint) -> Int? {
        let index = Int(floor(point.y / Self.rowHeight))
        return index >= 0 && index < items.count ? index : nil
    }

    override func reload() {
        guard let scroll = enclosingScrollView else { return }
        setFrameSize(NSSize(width: scroll.contentSize.width,
                            height: max(scroll.contentSize.height, CGFloat(items.count) * Self.rowHeight)))
        hoveredIndex = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let items = self.items
        let start = min(items.count, max(0, Int(dirtyRect.minY / Self.rowHeight)))
        let end = min(items.count, Int(dirtyRect.maxY / Self.rowHeight) + 1)
        let columns = self.columns()

        for index in start..<max(start, end) {
            let item = items[index]
            let row = rect(forItem: index)
            let selected = host.selection.contains(item.id)
            if selected {
                theme.accent.setFill()
                row.fill()
            } else if hoveredIndex == index {
                theme.controlHover.setFill()
                row.fill()
            }
            let color = selected ? theme.accentForeground : theme.text
            let state = host.state(of: item)
            let icon = item.favorite ? "heart" : Self.statusIcon(item, state)
            Icon.draw(icon, in: NSRect(x: 4.5, y: row.midY - 6.5, width: 13, height: 13), color: color)
            var x: CGFloat = 22
            for (number, column) in columns.enumerated() {
                let width = number == columns.count - 1 ? max(0, row.width - x) : column.width
                Text.draw(column.value(item, state), in: NSRect(x: x + 4, y: row.minY, width: max(0, width - 8), height: row.height),
                          font: Theme.font(12), color: color)
                x += width
            }
        }
    }
}

/// The picture of the selected item beside or below the list.
final class ImagePreviewView: FlippedView {
    private unowned let host: ItemsHost
    private var resizing = false
    private var isPressed = false
    var atBottom = false
    /// Called with the pointer's position in the superview while the edge is dragged.
    var onResize: ((NSPoint) -> Void)?
    var item: HistoryItem? { didSet { needsDisplay = true } }

    init(host: ItemsHost) {
        self.host = host
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        theme.panel.setFill()
        bounds.fill()
        theme.separator.setFill()
        (atBottom ? NSRect(x: 0, y: 0, width: bounds.width, height: 1) : NSRect(x: 0, y: 0, width: 1, height: bounds.height)).fill()
        let frame = bounds.insetBy(dx: 7, dy: 6)
        guard frame.width > 0, frame.height > 0 else { return }
        let clip = NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        theme.checkerA.setFill()
        frame.fill()
        theme.checkerB.setFill()
        var y = frame.minY
        var row = 0
        while y < frame.maxY {
            var x = frame.minX + (row % 2 == 0 ? 0 : 15)
            while x < frame.maxX {
                NSRect(x: x, y: y, width: 15, height: 15).fill()
                x += 30
            }
            y += 15
            row += 1
        }
        let scale = window?.backingScaleFactor ?? 2
        if let item, let image = host.thumbnails.image(for: item, fitting: CGSize(width: 1600, height: 1600)) {
            // Shown no larger than the file's own size.
            let natural = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            drawImage(image, in: ThumbnailCache.aspectFit(natural, in: frame, upscale: false))
        }
        NSGraphicsContext.restoreGraphicsState()
        theme.border.setStroke()
        clip.stroke()
    }

    private var edge: NSRect {
        atBottom ? NSRect(x: 0, y: 0, width: bounds.width, height: 6) : NSRect(x: 0, y: 0, width: 6, height: bounds.height)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
        if onResize != nil { addCursorRect(edge, cursor: atBottom ? .resizeUpDown : .resizeLeftRight) }
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        resizing = onResize != nil && edge.contains(location(of: event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard resizing, let superview else { return }
        onResize?(superview.convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        if isPressed, !resizing, let item { host.open(item, fromTitle: false) }
        isPressed = false
        resizing = false
    }
}

/// Shown while there is nothing to list: ShareX's panel of hotkey tips.
final class EmptyStateView: FlippedView {
    var tips: () -> [(hotkey: String, title: String, registered: Bool)] = { [] }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        theme.background.setFill()
        bounds.fill()
        let tips = tips()
        let width = min(530, bounds.width - 56)
        let height = min(min(430, bounds.height - 40), 96 + CGFloat(tips.count) * 37 + 18)
        let panel = NSRect(x: (bounds.width - width) / 2, y: max(20, (bounds.height - height) / 2), width: width, height: height)
        let path = NSBezierPath(roundedRect: panel.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        theme.panel.setFill()
        path.fill()
        theme.border.setStroke()
        path.stroke()

        let title = "Snipshot hotkeys"
        let titleFont = Theme.font(19, .semibold)
        let titleWidth = Text.width(title, titleFont)
        let left = panel.midX - (titleWidth + 31) / 2
        Icon.draw("keyboard", in: NSRect(x: left, y: panel.minY + 22, width: 22, height: 22), color: theme.text)
        Text.draw(title, in: NSRect(x: left + 31, y: panel.minY + 19, width: titleWidth + 4, height: 28), font: titleFont)

        let hint = "Use a hotkey to capture or upload. Your results will appear here as thumbnails."
        (hint as NSString).draw(with: NSRect(x: panel.minX + 26, y: panel.minY + 55, width: panel.width - 52, height: 36),
                                options: [.usesLineFragmentOrigin],
                                attributes: Text.attributes(Theme.font(), theme.text, alignment: .center, truncate: false))

        var y = panel.minY + 96
        for tip in tips where y + 37 <= panel.maxY - 8 {
            theme.border.setFill()
            NSRect(x: panel.minX + 18, y: y, width: panel.width - 36, height: 1).fill()
            let row = NSRect(x: panel.minX + 24, y: y + 1, width: panel.width - 48, height: 36)
            Icon.draw(tip.registered ? "circle-check" : "circle-x",
                      in: NSRect(x: row.minX + 3, y: row.midY - 8.5, width: 17, height: 17),
                      color: tip.registered ? theme.text : theme.error)
            Text.draw(tip.hotkey, in: NSRect(x: row.minX + 34, y: row.minY, width: 160, height: row.height),
                      font: .monospacedSystemFont(ofSize: 12, weight: .regular))
            Text.draw(tip.title, in: NSRect(x: row.minX + 204, y: row.minY, width: row.width - 204, height: row.height))
            y += 37
        }
    }
}
