// Draws Snipshot's icon, a capture frame with its corner snipped off, into the Resources folder.
// Run it from the package folder after changing the drawing:  swift scripts/make-icon.swift

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
                                            CGFloat(hex & 255) / 255, alpha])!
}

/// Saves a square picture of `pixels`, drawn in a square of `units` measured from the top left.
func render(_ name: String, pixels: Int, units: CGRect, _ body: (CGContext) -> Void) {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / units.width
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    context.translateBy(x: -units.minX, y: -units.minY)
    body(context)
    let url = URL(fileURLWithPath: "Resources/\(name).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(url.path)") }
}

/// Three corners of a frame; the top right one has been cut away.
func corners(_ c: CGContext, _ r: CGRect, arm: CGFloat, radius: CGFloat, width: CGFloat, _ stroke: CGColor) {
    c.setStrokeColor(stroke)
    c.setLineWidth(width)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    for (point, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0),
                            (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0)] {
        c.move(to: CGPoint(x: point.x, y: point.y + dy * arm))
        c.addArc(tangent1End: point, tangent2End: CGPoint(x: point.x + dx * arm, y: point.y), radius: radius)
        c.addLine(to: CGPoint(x: point.x + dx * arm, y: point.y))
        c.strokePath()
    }
}

/// The cut corner, lifted away and turned a little.
func piece(_ c: CGContext, _ rect: CGRect, radius: CGFloat, fill: () -> Void) {
    c.saveGState()
    c.translateBy(x: rect.midX, y: rect.midY)
    c.rotate(by: .pi / 15)
    c.translateBy(x: -rect.midX, y: -rect.midY)
    c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    fill()
    c.restoreGState()
}

/// The tile of the Mac's icon grid, within a 1024 square.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)

/// `heavy` thickens the lines for the smallest sizes.
func icon(_ c: CGContext, heavy: Bool, shadow: Bool) {
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    if shadow { c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0.3)) }
    c.addPath(shape)
    c.setFillColor(color(0x1D2030))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(shape)
    c.clip()
    let night = CGGradient(colorsSpace: space, colors: [color(0x2D3250), color(0x11121B)] as CFArray, locations: nil)!
    c.drawLinearGradient(night, start: CGPoint(x: 160, y: 100), end: CGPoint(x: 860, y: 924),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()

    corners(c, CGRect(x: 262, y: 300, width: 462, height: 462), arm: 150, radius: 72, width: heavy ? 90 : 60, color(0xFFFFFF))
    let cut = CGRect(x: 566, y: 234, width: 224, height: 224).insetBy(dx: heavy ? -14 : 0, dy: heavy ? -14 : 0)
    // The shadow first, since the gradient is drawn inside a clip.
    piece(c, cut, radius: 58) {
        c.setShadow(offset: CGSize(width: -8, height: -16), blur: 30, color: color(0, 0.45))
        c.setFillColor(color(0x1C9CFF))
        c.fillPath()
    }
    piece(c, cut, radius: 58) {
        c.clip()
        let blue = CGGradient(colorsSpace: space, colors: [color(0x45DDFF), color(0x0A86FF)] as CFArray, locations: nil)!
        c.drawLinearGradient(blue, start: CGPoint(x: cut.maxX, y: cut.minY), end: CGPoint(x: cut.minX, y: cut.maxY),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

let whole = CGRect(x: 0, y: 0, width: 1024, height: 1024)
render("AppIcon", pixels: 1024, units: whole) { icon($0, heavy: false, shadow: true) }
render("AppIconSmall", pixels: 128, units: whole) { icon($0, heavy: true, shadow: true) }
// Without the margin, for the window's title bar.
render("AppMark", pixels: 128, units: tile) { icon($0, heavy: true, shadow: false) }
// A one color picture for the menu bar, 18 points at two pixels each.
render("MenuBarIcon", pixels: 36, units: CGRect(x: 0, y: 0, width: 36, height: 36)) { c in
    corners(c, CGRect(x: 4, y: 7, width: 25, height: 25), arm: 8, radius: 4.5, width: 3.4, color(0))
    piece(c, CGRect(x: 21, y: 2, width: 12.5, height: 12.5), radius: 3.5) {
        c.setFillColor(color(0))
        c.fillPath()
    }
}
