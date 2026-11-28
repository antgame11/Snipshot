// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// macOS's colors and metrics, held in the shape of ShareX's theme.

import AppKit
import SnipshotCore

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

struct Theme {
    let isDark: Bool
    let text, background, panel, menu, toolbar, border, control, controlHover, separator: NSColor
    var accentText: NSColor
    let checkerA, checkerB: NSColor

    var accent = NSColor(hex: 0x8C8C8C)
    var accentForeground = NSColor.white
    var error: NSColor { isDark ? NSColor(hex: 0xFF453A) : NSColor(hex: 0xD70015) }

    // The colors macOS uses for its windows, boxes and controls.
    static let dark = Theme(isDark: true,
                            text: .init(hex: 0xFFFFFF), background: .init(hex: 0x1E1E1E), panel: .init(hex: 0x292929),
                            menu: .init(hex: 0x2C2C2C), toolbar: .init(hex: 0x262626), border: .init(hex: 0x3A3A3A),
                            control: .init(hex: 0x353535), controlHover: .init(hex: 0x424242),
                            separator: .init(hex: 0x3D3D3D), accentText: .init(hex: 0xC7C7CC),
                            checkerA: .init(hex: 0x252525), checkerB: .init(hex: 0x2D2D2D))

    static let light = Theme(isDark: false,
                             text: .init(hex: 0x262626), background: .init(hex: 0xFFFFFF), panel: .init(hex: 0xF5F5F5),
                             menu: .init(hex: 0xF6F6F6), toolbar: .init(hex: 0xF6F6F6), border: .init(hex: 0xE0E0E0),
                             control: .init(hex: 0xF0F0F0), controlHover: .init(hex: 0xE6E6E6),
                             separator: .init(hex: 0xE2E2E2), accentText: .init(hex: 0x48484A),
                             checkerA: .init(hex: 0xFFFFFF), checkerB: .init(hex: 0xEDEDED))

    static var current = Theme.dark
    /// ShareX's compact mode tightens the sidebar and menus.
    static var compact = false

    /// Applies the theme settings: dark or light, and the accent color.
    @MainActor static func update(_ settings: ApplicationSettings) {
        let dark: Bool
        switch settings.theme {
        case .dark: dark = true
        case .light: dark = false
        case .system:
            // The app's own appearance may be overridden per window, so the system's choice is read directly.
            dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }
        var theme = dark ? Theme.dark : Theme.light
        let custom: NSColor? = settings.useSystemAccentColor
            ? NSColor.controlAccentColor.usingColorSpace(.sRGB)
            : settings.accentColor == ApplicationSettings.defaultAccentColor ? nil : NSColor(hex: UInt32(clamping: settings.accentColor))
        if let accent = custom {
            theme.accent = accent
            // Text on the accent is black or white, whichever stands out more; text in the accent is
            // moved toward the readable end.
            let luminance = 0.2126 * accent.redComponent + 0.7152 * accent.greenComponent + 0.0722 * accent.blueComponent
            theme.accentForeground = luminance > 0.55 ? NSColor(hex: 0x111111) : .white
            theme.accentText = accent.blended(withFraction: dark ? 0.2 : 0.35, of: dark ? .white : .black) ?? accent
        }
        current = theme
        compact = settings.compactMode
    }

    /// The system font, at ShareX's sizes.
    static func font(_ size: CGFloat = 13, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }
}

enum Resources {
    /// Inside an app bundle this is Contents/Resources; during development it is the package's Resources folder.
    static let folder: URL = {
        if let bundled = Bundle.main.resourceURL,
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("Icons").path) {
            return bundled
        }
        #if DEBUG
        // Run straight from the source tree. Left out of releases, which would otherwise carry the
        // path of whoever built them.
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources")
        #else
        return Bundle.main.bundleURL
        #endif
    }()
}

enum Icon {
    private static var documents: [String: SVGDocument?] = [:]

    static func document(_ name: String) -> SVGDocument? {
        if let cached = documents[name] { return cached }
        // Names from ShareX's other icon sets carry their set's prefix.
        let file = name.hasPrefix("image-editor.") || name.hasPrefix("image-effect.") ? name : "app.\(name)"
        let url = Resources.folder.appendingPathComponent("Icons/\(file).svg")
        let document = (try? Data(contentsOf: url)).flatMap { SVGDocument(data: $0) }
        if document == nil { NSLog("Snipshot: missing icon %@", name) }
        documents[name] = document
        return document
    }

    /// Draws an icon into the current flipped view context.
    static func draw(_ name: String, in rect: NSRect, color: NSColor, alpha: CGFloat = 1) {
        guard let document = document(name), let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        document.draw(in: context, rect: rect, color: color.cgColor)
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

/// Text drawing shared by the custom views, which all use flipped coordinates.
enum Text {
    static func attributes(_ font: NSFont, _ color: NSColor, alignment: NSTextAlignment = .left,
                           truncate: Bool = true) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = truncate ? .byTruncatingTail : .byWordWrapping
        return [.font: font, .foregroundColor: color, .paragraphStyle: style]
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender + font.leading)
    }

    /// Draws one line, centered vertically in `rect`.
    static func draw(_ text: String, in rect: NSRect, font: NSFont = Theme.font(), color: NSColor = Theme.current.text,
                     alignment: NSTextAlignment = .left) {
        let height = lineHeight(font)
        let line = NSRect(x: rect.minX, y: rect.minY + ((rect.height - height) / 2).rounded(), width: rect.width, height: height)
        (text as NSString).draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: attributes(font, color, alignment: alignment))
    }
}

extension NSView {
    /// Draws a CGImage upright in a flipped view.
    func drawImage(_ image: CGImage, in rect: NSRect, quality: CGInterpolationQuality = .high) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.interpolationQuality = quality
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }
}

/// A view with top left origin that redraws when its size changes.
class FlippedView: NSView {
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func location(of event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

    func trackMouse() {
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
}

/// A flat button with a hover background, as ShareX's title bar and sidebar buttons are.
final class HoverButton: FlippedView {
    var action: ((HoverButton) -> Void)?
    var content: ((NSRect, Bool) -> Void)?
    var cornerRadius: CGFloat = 4
    var hoverColor: () -> NSColor = { Theme.current.controlHover }
    private(set) var isHovered = false
    private var isPressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        trackMouse()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            hoverColor().setFill()
            NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
        }
        content?(bounds, isHovered)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseUp(with event: NSEvent) {
        let clicked = isPressed && bounds.contains(location(of: event))
        isPressed = false
        if clicked { action?(self) }
    }
    func resetHover() { isHovered = false; needsDisplay = true }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { action?(self); return true }
}
