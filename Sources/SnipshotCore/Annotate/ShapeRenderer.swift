// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Draws shapes, both on screen and into the captured picture. Effects such as blur work on the
// screenshot underneath, as in ShareX.

import CoreGraphics
import CoreImage
import Foundation

/// The screenshot that shapes are drawn over.
public protocol ShapeBackdrop {
    /// The picture under a rectangle of the canvas at its own pixel size, and the rectangle it
    /// covers, which is the part of `rect` that has a picture.
    func picture(in rect: CGRect) -> (image: CGImage, rect: CGRect)?
    /// The area covered by pictures.
    var canvas: CGRect { get }
}

/// The frozen displays of a region capture.
public struct DisplayBackdrop: ShapeBackdrop {
    public let shots: [DisplayShot]
    public init(_ shots: [DisplayShot]) { self.shots = shots }

    public var canvas: CGRect { CaptureGeometry.union(shots.map(\.frame)) }

    public func picture(in rect: CGRect) -> (image: CGImage, rect: CGRect)? {
        let part = rect.intersection(canvas)
        guard !part.isNull, part.width > 0, part.height > 0, let image = Compositor.crop(part, from: shots) else { return nil }
        return (image, part)
    }
}

public final class ShapeRenderer {
    private let backdrop: ShapeBackdrop?
    private lazy var filters = CIContext(options: [.workingColorSpace: NSNull()])
    /// Effects already worked out, by what they depend on.
    private var cache: [String: (image: CGImage, rect: CGRect)] = [:]

    public init(backdrop: ShapeBackdrop?) {
        self.backdrop = backdrop
    }

    /// Draws into a context whose coordinates are the canvas's, with y pointing down.
    public func draw(_ annotations: [Annotation], in context: CGContext) {
        let spotlights = annotations.filter { $0.tool == .spotlight && $0.frame.width > 0 && $0.frame.height > 0 }
        var dimmed = false
        for annotation in annotations {
            if annotation.tool == .spotlight {
                // The spotlights darken everything else once, together.
                if !dimmed { drawSpotlights(spotlights, in: context) }
                dimmed = true
            } else {
                draw(annotation, in: context)
            }
        }
    }

    /// The screenshot under a rectangle.
    public func source(in rect: CGRect) -> (image: CGImage, rect: CGRect)? { backdrop?.picture(in: rect) }

    // MARK: One shape

    private func withShadow(_ a: Annotation, _ context: CGContext, _ body: () -> Void) {
        context.saveGState()
        defer { context.restoreGState() }
        guard a.style.shadow else { return body() }
        // Shadows are set in the context's base coordinates, whose y may point either way.
        let t = context.ctm
        let x = a.style.shadowOffsetX * a.unit, y = a.style.shadowOffsetY * a.unit
        let offset = CGSize(width: x * t.a + y * t.c, height: x * t.b + y * t.d)
        let color = a.style.shadowColor
        let faded = ShapeColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha * a.style.shadowOpacity)
        context.setShadow(offset: offset, blur: a.style.shadowBlur * a.unit * hypot(t.a, t.b), color: faded.cgColor)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        context.endTransparencyLayer()
    }

    private func stroke(_ path: CGPath, _ a: Annotation, _ context: CGContext, dashed: Bool = true,
                        join: CGLineJoin = .miter) {
        let width = a.style.strokeWidth * a.unit
        guard width > 0, !a.style.strokeColor.isClear else { return }
        context.saveGState()
        context.setStrokeColor(a.style.strokeColor.cgColor)
        context.setLineWidth(width)
        context.setLineJoin(join)
        let pattern = dashed ? a.style.borderStyle.pattern : []
        context.setLineCap(pattern.isEmpty ? .round : .butt)
        if !pattern.isEmpty { context.setLineDash(phase: 0, lengths: pattern.map { $0 * width }) }
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    private func fill(_ path: CGPath, _ color: ShapeColor, _ context: CGContext) {
        guard !color.isClear else { return }
        context.setFillColor(color.cgColor)
        context.addPath(path)
        context.fillPath()
    }

    /// A rectangle or ellipse, drawn in by half the line so that the line stays inside the shape,
    /// as ShareX draws it.
    private func outline(_ a: Annotation) -> CGPath {
        let half = min(a.style.strokeWidth * a.unit / 2, min(a.frame.width, a.frame.height) / 2)
        let frame = a.frame.insetBy(dx: half, dy: half)
        if a.tool == .ellipse || (a.tool == .magnify && a.style.ellipse) { return CGPath(ellipseIn: frame, transform: nil) }
        let radius = a.tool == .rectangle ? min(max(0, a.style.cornerRadius * a.unit), min(frame.width, frame.height) / 2) : 0
        return CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    public func draw(_ a: Annotation, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        // Effects turn only their outline: what is under them stays where it is.
        if !a.tool.isEffect { context.concatenate(ShapeGeometry.turn(a)) }
        switch a.tool {
        case .select, .clone where a.picture == nil, .spotlight: break
        case .rectangle, .ellipse:
            guard a.frame.width > 0, a.frame.height > 0 else { break }
            let path = outline(a)
            withShadow(a, context) {
                fill(path, a.style.fillColor, context)
                stroke(path, a, context)
            }
        case .line:
            withShadow(a, context) { stroke(ShapeGeometry.linePath(a), a, context, join: .round) }
        case .arrow:
            let parts = ShapeGeometry.arrow(a)
            let join: CGLineJoin = a.style.roundedCorners ? .round : .miter
            withShadow(a, context) {
                context.setFillColor(a.style.strokeColor.cgColor)
                context.setStrokeColor(a.style.strokeColor.cgColor)
                context.setLineWidth(a.style.strokeWidth * a.unit)
                context.setLineJoin(join)
                context.setLineCap(a.style.roundedCorners ? .round : .butt)
                context.addPath(parts.filled)
                context.fillPath()
                context.addPath(parts.filled)
                context.addPath(parts.open)
                context.strokePath()
            }
        case .freehand:
            let parts = ShapeGeometry.freehand(a)
            withShadow(a, context) {
                stroke(parts.line, a, context, join: .round)
                if let head = parts.head {
                    fill(head, a.style.strokeColor, context)
                    stroke(head, a, context, dashed: false, join: .round)
                }
            }
        case .text:
            drawText(a, in: context)
        case .speechBalloon:
            let body = ShapeGeometry.body(a)
            withShadow(a, context) {
                fill(body, a.style.fillColor, context)
                stroke(body, a, context, dashed: false, join: .round)
                guard !a.text.isEmpty, !a.style.textColor.isClear else { return }
                let padding = ShapeGeometry.balloonPadding * a.unit
                let area = a.frame.insetBy(dx: padding, dy: padding)
                guard area.width > 0 else { return }
                let layout = ShapeText.layout(a.text, font: ShapeText.font(a.style, size: a.style.fontSize * a.unit),
                                              maxWidth: area.width, color: a.style.textColor.cgColor)
                context.saveGState()
                context.clip(to: a.frame)
                ShapeText.draw(layout, in: context, origin: CGPoint(x: area.minX, y: a.frame.midY - layout.size.height / 2),
                               width: area.width, alignment: a.style.alignment)
                context.restoreGState()
            }
        case .step:
            let body = ShapeGeometry.body(a)
            withShadow(a, context) {
                fill(body, a.style.fillColor, context)
                stroke(body, a, context, dashed: false)
                var style = a.style
                style.fontFamily = ""
                style.italic = false
                let layout = ShapeText.layout(a.style.stepType.format(a.number),
                                              font: ShapeText.font(style, size: a.style.fontSize * 0.6 * a.unit),
                                              color: a.style.textColor.cgColor)
                ShapeText.draw(layout, in: context,
                               origin: CGPoint(x: a.start.x - layout.size.width / 2, y: a.start.y - layout.size.height / 2),
                               width: layout.size.width, alignment: .center)
            }
        case .emoji:
            let frame = a.frame
            guard frame.height > 1 else { break }
            var style = ShapeStyle()
            style.bold = false
            // The symbol is set a little smaller than its box, which holds it with room to spare.
            let layout = ShapeText.layout(a.text, font: ShapeText.font(style, size: frame.height * 0.85))
            context.saveGState()
            context.translateBy(x: frame.midX, y: frame.midY)
            context.scaleBy(x: frame.width / frame.height, y: 1)
            ShapeText.draw(layout, in: context, origin: CGPoint(x: -layout.size.width / 2, y: -layout.size.height / 2),
                           width: layout.size.width, alignment: .center)
            context.restoreGState()
        case .image, .clone, .cursor:
            if let picture = a.picture { Self.draw(picture.image, in: a.frame, context) }
        case .smartEraser:
            drawEraser(a, in: context)
        case .highlight, .blur, .pixelate, .magnify:
            guard a.frame.width >= 1, a.frame.height >= 1 else { break }
            var upright = a
            upright.rotation = 0
            // A turned effect is worked out over the rectangle around it and shown through its outline.
            let area = ShapeGeometry.turnedFrame(a)
            upright.start = area.origin
            upright.end = CGPoint(x: area.maxX, y: area.maxY)
            guard let effect = effect(upright) else { break }
            var turn = ShapeGeometry.turn(a)
            let shape = a.tool == .magnify && a.style.ellipse ? CGPath(ellipseIn: a.frame, transform: &turn)
                : CGPath(rect: a.frame, transform: &turn)
            context.saveGState()
            context.addPath(shape)
            context.clip()
            if a.tool == .pixelate { context.interpolationQuality = .none }
            Self.draw(effect.image, in: effect.rect, context)
            context.restoreGState()
            if a.tool == .magnify {
                context.concatenate(turn)
                withShadow(a, context) { stroke(outline(a), a, context) }
            }
        }
    }

    private func drawText(_ a: Annotation, in context: CGContext) {
        guard !a.text.isEmpty else { return }
        let size = a.style.fontSize * a.unit
        let font = ShapeText.font(a.style, size: size)
        let padding = (ShapeGeometry.textPadding + a.style.strokeWidth) * a.unit
        let frame = a.frame
        let width = max(frame.width - padding * 2, 1)
        // A little room so that text measured without a limit does not wrap.
        let layout = ShapeText.layout(a.text, font: font, maxWidth: width + 1, color: a.style.textColor.cgColor)
        let y = max(frame.minY + padding, frame.midY - layout.size.height / 2)
        let origin = CGPoint(x: frame.minX + padding, y: y)
        withShadow(a, context) {
            // The outline goes under the letters.
            stroke(ShapeText.path(layout, origin: origin, width: width, alignment: a.style.alignment), a, context,
                   dashed: false, join: .round)
            if !a.style.textColor.isClear {
                ShapeText.draw(layout, in: context, origin: origin, width: width, alignment: a.style.alignment)
            }
        }
    }

    /// Draws a picture upright where y points down.
    static func draw(_ image: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    // MARK: Effects

    static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// The picture an effect shows over its rectangle.
    func effect(_ a: Annotation) -> (image: CGImage, rect: CGRect)? {
        let key = "\(a.tool.rawValue) \(a.frame) \(a.style.strength) \(a.style.fillColor.argb)"
        if let found = cache[key] { return found }
        let result: (image: CGImage, rect: CGRect)?
        switch a.tool {
        case .blur: result = blurred(a.frame, sigma: a.style.strength, unit: a.unit)
        case .pixelate:
            result = backdrop?.picture(in: a.frame).flatMap { source in
                Self.pixelated(source.image, size: max(1, Int(a.style.strength))).map { ($0, source.rect) }
            }
        case .highlight:
            result = backdrop?.picture(in: a.frame).flatMap { source in
                Self.highlighted(source.image, with: a.style.fillColor).map { ($0, source.rect) }
            }
        case .magnify:
            // The middle of the rectangle, shown enlarged over all of it.
            let zoom = max(1, a.style.strength)
            result = backdrop?.picture(in: a.frame).flatMap { source in
                let w = CGFloat(source.image.width) / zoom, h = CGFloat(source.image.height) / zoom
                let part = CGRect(x: (CGFloat(source.image.width) - w) / 2, y: (CGFloat(source.image.height) - h) / 2,
                                  width: max(1, w), height: max(1, h))
                return source.image.cropping(to: part.integral).map { ($0, source.rect) }
            }
        default: result = nil
        }
        // Dragging makes many sizes; only recent ones are worth keeping.
        if cache.count > 200 { cache.removeAll() }
        if let result { cache[key] = result }
        return result
    }

    private func blurred(_ frame: CGRect, sigma: Double, unit: CGFloat) -> (image: CGImage, rect: CGRect)? {
        guard let backdrop else { return nil }
        // Pixels around the rectangle are blurred in.
        let margin = sigma * 3 * unit
        guard let source = backdrop.picture(in: frame.insetBy(dx: -margin, dy: -margin)) else { return nil }
        let wanted = frame.intersection(source.rect)
        guard !wanted.isNull, wanted.width > 0, wanted.height > 0 else { return nil }
        let scaleX = CGFloat(source.image.width) / source.rect.width, scaleY = CGFloat(source.image.height) / source.rect.height
        let input = CIImage(cgImage: source.image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: sigma)
        // Core Image counts up from the bottom.
        let area = CGRect(x: (wanted.minX - source.rect.minX) * scaleX,
                          y: CGFloat(source.image.height) - (wanted.maxY - source.rect.minY) * scaleY,
                          width: wanted.width * scaleX, height: wanted.height * scaleY).integral.intersection(input.extent)
        guard let image = filters.createCGImage(output, from: area, format: .BGRA8,
                                                colorSpace: source.image.colorSpace) else { return nil }
        return (image, wanted)
    }

    static func pixelated(_ image: CGImage, size: Int) -> CGImage? {
        let width = max(1, image.width / size), height = max(1, image.height / size)
        guard let small = bitmap(width, height) else { return nil }
        small.interpolationQuality = .medium
        small.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let reduced = small.makeImage(), let large = bitmap(image.width, image.height) else { return nil }
        large.interpolationQuality = .none
        large.draw(reduced, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return large.makeImage()
    }

    /// Each color channel is limited to the highlight's, which tints light areas and keeps dark ones.
    static func highlighted(_ image: CGImage, with color: ShapeColor) -> CGImage? {
        guard let context = bitmap(image.width, image.height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let alpha = Int(color.argb >> 24)
        if alpha > 0, let data = context.data {
            let limits = [Int(color.argb & 255), Int(color.argb >> 8 & 255), Int(color.argb >> 16 & 255)]
            let bytes = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * image.height)
            for y in 0..<image.height {
                var offset = y * context.bytesPerRow
                for _ in 0..<image.width {
                    for channel in 0..<3 {
                        let value = Int(bytes[offset + channel])
                        let limited = min(value, limits[channel])
                        bytes[offset + channel] = UInt8(value - ((value - limited) * alpha + 127) / 255)
                    }
                    offset += 4
                }
            }
        }
        return context.makeImage()
    }

    private func drawSpotlights(_ spotlights: [Annotation], in context: CGContext) {
        guard let first = spotlights.first, let backdrop else { return }
        let canvas = backdrop.canvas
        context.saveGState()
        defer { context.restoreGState() }
        // Each step of clipping leaves out one more lit area.
        for light in spotlights {
            context.addRect(canvas)
            if light.style.ellipse { context.addEllipse(in: light.frame) } else { context.addRect(light.frame) }
            context.clip(using: .evenOdd)
        }
        let latest = spotlights.last!
        if latest.style.spotlightBlur > 0 {
            let key = "spotlight \(latest.style.spotlightBlur)"
            if cache[key] == nil { cache[key] = blurred(canvas, sigma: latest.style.spotlightBlur, unit: first.unit) }
            if let soft = cache[key] { Self.draw(soft.image, in: soft.rect, context) }
        }
        let range = AnnotationTool.spotlight.strengthRange
        context.setFillColor(CGColor(gray: 0, alpha: min(max(latest.style.strength / range.upperBound, 0), 1)))
        context.fill(canvas)
    }

    // MARK: Smart eraser

    private static func pixels(_ image: CGImage) -> [UInt32]? {
        guard let context = bitmap(image.width, image.height), let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let stride = context.bytesPerRow / 4
        let source = data.bindMemory(to: UInt32.self, capacity: stride * image.height)
        var result = [UInt32](repeating: 0, count: image.width * image.height)
        for y in 0..<image.height {
            for x in 0..<image.width { result[y * image.width + x] = source[y * stride + x] }
        }
        return result
    }

    /// What the eraser paints over `rect`: if its two sides match, their pixels stretched across;
    /// else if top and bottom match, those; else the color where the drag started.
    public func eraserFill(for rect: CGRect, start: CGPoint, unit: CGFloat) -> EraserFill {
        let sample = backdrop?.picture(in: CGRect(origin: start, size: CGSize(width: unit, height: unit)))
        let color = ShapeColor(sample.flatMap { Self.pixels($0.image)?.first } ?? 0x80FF_0000)
        guard rect.width > unit, rect.height > unit, let source = backdrop?.picture(in: rect),
              let all = Self.pixels(source.image) else { return .solid(color) }
        let width = source.image.width, height = source.image.height
        let left = (0..<height).map { all[$0 * width] }
        if left == (0..<height).map({ all[$0 * width + width - 1] }) { return .rows(left) }
        let top = Array(all[0..<width])
        if top == Array(all[(height - 1) * width..<height * width]) { return .columns(top) }
        return .solid(color)
    }

    private func drawEraser(_ a: Annotation, in context: CGContext) {
        let frame = a.frame
        guard frame.width > 0, frame.height > 0 else { return }
        let edge: [UInt32], width: Int, height: Int
        switch a.eraser {
        case .rows(let pixels): (edge, width, height) = (pixels, 1, pixels.count)
        case .columns(let pixels): (edge, width, height) = (pixels, pixels.count, 1)
        case .solid(let color):
            return fill(CGPath(rect: frame, transform: nil), color, context)
        case nil: return
        }
        guard width > 0, height > 0, let bitmap = Self.bitmap(width, height), let data = bitmap.data else { return }
        let target = data.bindMemory(to: UInt32.self, capacity: bitmap.bytesPerRow / 4 * height)
        for i in edge.indices { target[(height == 1 ? 0 : i * bitmap.bytesPerRow / 4) + (height == 1 ? i : 0)] = edge[i] }
        guard let image = bitmap.makeImage() else { return }
        context.saveGState()
        context.interpolationQuality = .none
        Self.draw(image, in: frame, context)
        context.restoreGState()
    }

    // MARK: Output

    /// The picture of `rect` with the shapes drawn on it. `image` is the screenshot of that rectangle.
    public func compose(_ image: CGImage, of rect: CGRect, with annotations: [Annotation]) -> CGImage? {
        guard !annotations.isEmpty, rect.width > 0, rect.height > 0 else { return image }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: CGFloat(image.width) / rect.width, y: -CGFloat(image.height) / rect.height)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        draw(annotations, in: context)
        return context.makeImage()
    }
}
