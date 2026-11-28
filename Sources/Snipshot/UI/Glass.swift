// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit

/// Panes of Liquid Glass for the toolbars that float over the screen. Before macOS 26 they are the
/// system's frosted material instead.
@MainActor
enum Glass {
    /// A pane filling its frame, with `content` on it.
    static func pane(radius: CGFloat, content: NSView? = nil, tint: CGFloat = 0.55) -> NSView {
        let appearance = NSAppearance(named: Theme.current.isDark ? .darkAqua : .aqua)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: content?.bounds ?? .zero)
            glass.appearance = appearance
            glass.cornerRadius = radius
            // Some of the theme's color keeps symbols readable over any picture.
            glass.tintColor = Theme.current.toolbar.withAlphaComponent(tint)
            if let content { glass.contentView = content }
            return glass
        }
        let frosted = NSVisualEffectView(frame: content?.bounds ?? .zero)
        frosted.appearance = appearance
        frosted.material = .hudWindow
        frosted.blendingMode = .withinWindow
        frosted.state = .active
        frosted.wantsLayer = true
        frosted.layer?.cornerRadius = radius
        frosted.layer?.masksToBounds = true
        if let content {
            content.autoresizingMask = [.width, .height]
            frosted.addSubview(content)
        }
        return frosted
    }
}
