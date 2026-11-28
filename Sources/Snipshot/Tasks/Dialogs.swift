// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore
import Vision

@MainActor
enum Dialogs {
    private static var windows: [NSWindow] = []

    static func confirm(_ message: String, detail: String = "", button: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func yesNo(_ message: String, detail: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "Yes")
        alert.addButton(withTitle: "No")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func message(_ title: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// A one line or multiple line question. Returns nil when cancelled.
    static func text(_ title: String, initial: String = "", multiline: Bool = false, button: String = "OK") -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        let value: () -> String
        if multiline {
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = NSRect(x: 0, y: 0, width: 440, height: 220)
            let view = scroll.documentView as! NSTextView
            view.isRichText = false
            view.allowsUndo = true
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            view.string = initial
            scroll.borderType = .bezelBorder
            alert.accessoryView = scroll
            alert.window.initialFirstResponder = view
            value = { view.string }
        } else {
            let field = NSTextField(string: initial)
            field.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            value = { field.stringValue }
        }
        return alert.runModal() == .alertFirstButtonReturn ? value() : nil
    }

    static func choose(_ title: String, values: [String]) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        popup.addItems(withTitles: values)
        alert.accessoryView = popup
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, values.indices.contains(popup.indexOfSelectedItem) else { return nil }
        return values[popup.indexOfSelectedItem]
    }

    /// For the "Ask what to do" file exists setting. Returns the address to save to.
    static func resolveExisting(_ url: URL) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let unique = FileNames.unique(url)
        let alert = NSAlert()
        alert.messageText = "\(url.lastPathComponent) already exists"
        alert.addButton(withTitle: "Save as \(unique.lastPathComponent)")
        alert.addButton(withTitle: "Overwrite")
        alert.addButton(withTitle: "Don't save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return unique
        case .alertSecondButtonReturn: return url
        default: return nil
        }
    }

    static func files(directories: Bool, multiple: Bool, title: String) -> [URL] {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directories
        panel.canChooseDirectories = directories
        panel.canCreateDirectories = directories
        panel.allowsMultipleSelection = multiple
        panel.message = title
        return panel.runModal() == .OK ? panel.urls : []
    }

    nonisolated private static func onMain<T: Sendable>(_ work: @MainActor @Sendable () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(work) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }

    /// The questions custom uploaders can ask. They arrive from background threads.
    static func uploaderPrompts() -> UploaderPrompts {
        var prompts = UploaderPrompts()
        prompts.input = { title, initial in onMain { Dialogs.text(title, initial: initial) } }
        prompts.select = { values in onMain { Dialogs.choose("Select", values: values) } }
        prompts.output = { title, text in
            DispatchQueue.main.async { MainActor.assumeIsolated { Dialogs.message(title, text) } }
        }
        return prompts
    }

    // MARK: Small windows

    private static func present(_ title: String, view: NSView) {
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Snipshot - \(title)"
        window.appearance = NSAppearance(named: Theme.current.isDark ? .darkAqua : .aqua)
        window.backgroundColor = Theme.current.background
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.center()
        windows.removeAll { !$0.isVisible }
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func qrImage(_ text: String) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    static func showQRCode(_ text: String) {
        guard let code = qrImage(text) else { return }
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: 360, height: 360))
        let padded = NSImage(size: NSSize(width: 360, height: 360), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            NSGraphicsContext.current?.imageInterpolation = .none
            NSImage(cgImage: code, size: .zero).draw(in: rect.insetBy(dx: 24, dy: 24))
            return true
        }
        view.image = padded
        present("QR code", view: view)
    }

    /// The text of every QR code found in a picture.
    static func scanCodes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }

    static func showScannedCodes(in image: CGImage) {
        let codes = scanCodes(in: image)
        if codes.isEmpty {
            message("No QR code found", "The capture holds no readable QR code.")
        } else {
            _ = text("QR code", initial: codes.joined(separator: "\n"), multiline: true, button: "Close")
        }
    }

    static func showAfterUpload(_ item: HistoryItem, autoClose: Bool) {
        let form = FormView(frame: NSRect(x: 0, y: 0, width: 560, height: 10))
        form.inset = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        let links = [("URL", item.url), ("Shortened URL", item.shortenedURL), ("Thumbnail URL", item.thumbnailURL),
                     ("Deletion URL", item.deletionURL)].filter { !$0.1.isEmpty }
        var controls: [FormControl] = []
        for (label, address) in links {
            controls.append(Row(label, Input(get: { address }, set: { _ in }), labelWidth: 120))
            controls.append(Buttons([
                Buttons.Button("Copy \(label)") { AfterCapture.copy(address, to: .general) },
                Buttons.Button("Open \(label)") { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }
            ]))
        }
        form.set(controls)
        let height = form.arrange(width: 560)
        form.setFrameSize(NSSize(width: 560, height: height))
        form.arrange(width: 560)
        present("After upload", view: form)
        if autoClose, let window = windows.last {
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { window.close() }
        }
    }
}
