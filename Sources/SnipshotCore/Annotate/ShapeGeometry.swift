// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Outlines, hit tests and resizing of shapes, ported from ShareX.ImageEditor's annotation classes.

import CoreGraphics
import Foundation

public enum ShapeHandle: Equatable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
    /// The ends of a line or arrow, and the point it bends through.
    case start, end, curve
    case tail
    case rotate

    var horizontal: CGFloat {
        switch self {
        case .topLeft, .left, .bottomLeft: return -1
        case .topRight, .right, .bottomRight: return 1
        default: return 0
        }
    }

    var vertical: CGFloat {
        switch self {
        case .topLeft, .top, .topRight: return -1
        case .bottomLeft, .bottom, .bottomRight: return 1
        default: return 0
        }
    }
}

public enum ShapeGeometry {
    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    private static func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }

    // MARK: Rotation

    /// How far above a shape its turning handle sits, in points, like the handles themselves.
    public static let rotateReach: CGFloat = 30

    public static func canRotate(_ tool: AnnotationTool) -> Bool {
        switch tool {
        case .rectangle, .ellipse, .highlight, .blur, .pixelate, .magnify, .smartEraser, .speechBalloon, .text, .emoji, .image,
             .clone: return true
        default: return false
        }
    }

    public static func rotate(_ p: CGPoint, about center: CGPoint = .zero, degrees: CGFloat) -> CGPoint {
        guard degrees != 0 else { return p }
        let angle = degrees * .pi / 180, c = cos(angle), s = sin(angle)
        let x = p.x - center.x, y = p.y - center.y
        return CGPoint(x: center.x + x * c - y * s, y: center.y + x * s + y * c)
    }

    private static func middleOf(_ a: Annotation) -> CGPoint { CGPoint(x: a.frame.midX, y: a.frame.midY) }

    /// A point as seen on screen, from a point of the shape before it was turned.
    public static func world(_ a: Annotation, _ local: CGPoint) -> CGPoint {
        rotate(local, about: middleOf(a), degrees: canRotate(a.tool) ? a.rotation : 0)
    }

    public static func local(_ a: Annotation, _ world: CGPoint) -> CGPoint {
        rotate(world, about: middleOf(a), degrees: canRotate(a.tool) ? -a.rotation : 0)
    }

    /// The transform that turns the shape, for drawing it.
    public static func turn(_ a: Annotation) -> CGAffineTransform {
        guard canRotate(a.tool), a.rotation != 0 else { return .identity }
        let c = middleOf(a)
        return CGAffineTransform(translationX: c.x, y: c.y).rotated(by: a.rotation * .pi / 180).translatedBy(x: -c.x, y: -c.y)
    }

    /// The upright rectangle around the turned frame.
    public static func turnedFrame(_ a: Annotation) -> CGRect { a.frame.applying(turn(a)) }

    /// The shape turned to an angle. A balloon's tail stays where it points.
    public static func rotated(_ original: Annotation, to degrees: CGFloat) -> Annotation {
        var a = original
        a.rotation = degrees
        if a.tool == .speechBalloon, let tail = original.tail { a.tail = local(a, world(original, tail)) }
        return a
    }

    /// The angle that points a shape's turning handle at a point.
    public static func angle(_ a: Annotation, toward point: CGPoint) -> CGFloat {
        let c = middleOf(a)
        return atan2(point.x - c.x, c.y - point.y) * 180 / .pi
    }

    // MARK: Lines

    /// A modern arrow is a solid shape that cannot bend.
    public static func canBend(_ a: Annotation) -> Bool {
        a.tool == .line || (a.tool == .arrow && a.style.arrowStyle != .modern)
    }

    public static func isBent(_ a: Annotation) -> Bool {
        guard canBend(a), let curve = a.curve else { return false }
        return distance(curve, middle(a.start, a.end)) > 0.5
    }

    /// The control point of the curve from start to end that passes through the bend.
    public static func control(_ a: Annotation) -> CGPoint {
        let through = isBent(a) ? a.curve! : middle(a.start, a.end)
        return CGPoint(x: 2 * through.x - 0.5 * (a.start.x + a.end.x), y: 2 * through.y - 0.5 * (a.start.y + a.end.y))
    }

    /// Points along a line, arrow or bend.
    public static func linePoints(_ a: Annotation) -> [CGPoint] {
        guard isBent(a) else { return [a.start, a.end] }
        let c = control(a)
        return (0...24).map { i in
            let t = CGFloat(i) / 24, u = 1 - t
            return CGPoint(x: u * u * a.start.x + 2 * u * t * c.x + t * t * a.end.x,
                           y: u * u * a.start.y + 2 * u * t * c.y + t * t * a.end.y)
        }
    }

    public static func linePath(_ a: Annotation) -> CGPath {
        let path = CGMutablePath()
        path.move(to: a.start)
        if isBent(a) { path.addQuadCurve(to: a.end, control: control(a)) } else { path.addLine(to: a.end) }
        return path
    }

    // MARK: Arrows

    private struct Head {
        var tip: CGPoint
        /// Unit vector pointing the way the arrow does, and the one across it.
        var along: CGVector
        var across: CGVector

        init?(tip: CGPoint, tangent: CGVector) {
            let length = hypot(tangent.dx, tangent.dy)
            guard length > 0 else { return nil }
            self.tip = tip
            along = CGVector(dx: tangent.dx / length, dy: tangent.dy / length)
            across = CGVector(dx: -along.dy, dy: along.dx)
        }

        /// The point `back` behind the tip and `side` across.
        func point(back: CGFloat, side: CGFloat) -> CGPoint {
            CGPoint(x: tip.x - along.dx * back + across.dx * side, y: tip.y - along.dy * back + across.dy * side)
        }
    }

    /// ShareX's classic head: a triangle with a hollowed back.
    private static func addCap(_ path: CGMutablePath, _ head: Head, half: CGFloat) {
        path.move(to: head.tip)
        path.addLine(to: head.point(back: half * 3, side: half))
        path.addQuadCurve(to: head.point(back: half * 3, side: -half), control: head.point(back: half * 2, side: 0))
        path.closeSubpath()
    }

    /// An arrow as the parts that are filled and outlined, and the lines that are only outlined.
    public static func arrow(_ a: Annotation) -> (filled: CGPath, open: CGPath) {
        let filled = CGMutablePath(), open = CGMutablePath()
        let width = a.style.strokeWidth * a.unit
        let multiplier: CGFloat = a.style.arrowStyle == .modern ? 3 : a.style.arrowStyle == .basic || a.style.arrowStyle == .line ? 1.75 : 2
        let half = width * multiplier
        let bent = isBent(a)
        let c = control(a)
        var tangent = bent ? CGVector(dx: a.end.x - c.x, dy: a.end.y - c.y)
            : CGVector(dx: a.end.x - a.start.x, dy: a.end.y - a.start.y)
        if abs(tangent.dx) < 0.001, abs(tangent.dy) < 0.001 { tangent = CGVector(dx: a.end.x - a.start.x, dy: a.end.y - a.start.y) }
        guard let head = Head(tip: a.end, tangent: tangent) else {
            filled.addEllipse(in: CGRect(x: a.start.x - 2 * a.unit, y: a.start.y - 2 * a.unit, width: 4 * a.unit, height: 4 * a.unit))
            return (filled, open)
        }
        switch a.style.arrowStyle {
        case .classic, .double:
            open.addPath(linePath(a))
            addCap(filled, head, half: half)
            if a.style.arrowStyle == .double {
                let back = bent ? CGVector(dx: a.start.x - c.x, dy: a.start.y - c.y)
                    : CGVector(dx: a.start.x - a.end.x, dy: a.start.y - a.end.y)
                if let first = Head(tip: a.start, tangent: back) { addCap(filled, first, half: half) }
            }
        case .basic:
            open.addPath(linePath(a))
            filled.addLines(between: [a.end, head.point(back: half * 3, side: half), head.point(back: half * 3, side: -half)])
            filled.closeSubpath()
        case .line:
            open.addPath(linePath(a))
            open.addLines(between: [head.point(back: half * 3, side: half), a.end, head.point(back: half * 3, side: -half)])
        case .modern:
            let height = half * 2.5, base = half * 1.5
            let wing = base * tan(.pi / 5.14), shaft = base * 0.25
            filled.addLines(between: [a.start, head.point(back: height, side: shaft), head.point(back: height, side: wing), a.end,
                                      head.point(back: height, side: -wing), head.point(back: height, side: -shaft)])
            filled.closeSubpath()
        }
        return (filled, open)
    }

    // MARK: Freehand

    public static func freehand(_ a: Annotation) -> (line: CGPath, head: CGPath?) {
        let path = CGMutablePath()
        let p = a.points
        guard p.count >= 2 else { return (path, nil) }
        path.move(to: p[0])
        if p.count == 2 {
            path.addLine(to: p[1])
        } else {
            path.addLine(to: middle(p[0], p[1]))
            for i in 1..<p.count - 1 { path.addQuadCurve(to: middle(p[i], p[i + 1]), control: p[i]) }
            path.addLine(to: p[p.count - 1])
        }
        guard a.style.freehandArrow else { return (path, nil) }
        let half = a.style.strokeWidth * a.unit * 2
        let tip = p[p.count - 1]
        // The head points from one head's length back along the line.
        var from = p[0], travelled: CGFloat = 0
        for i in stride(from: p.count - 2, through: 0, by: -1) {
            travelled += distance(p[i + 1], p[i])
            if travelled >= half * 3 {
                from = p[i]
                break
            }
        }
        guard let head = Head(tip: tip, tangent: CGVector(dx: tip.x - from.x, dy: tip.y - from.y)) else { return (path, nil) }
        let cap = CGMutablePath()
        addCap(cap, head, half: half)
        return (path, cap)
    }

    // MARK: Steps and balloons

    public static func stepRadius(_ a: Annotation) -> CGFloat {
        let size = a.style.fontSize
        var style = a.style
        style.fontFamily = ""
        let layout = ShapeText.layout(a.style.stepType.format(a.number), font: ShapeText.font(style, size: size))
        let measured = max(layout.size.width, layout.size.height) * 0.5 + max(6, size * 0.35)
        return max(max(12, size * 0.7), measured) * a.unit
    }

    /// The three corners of a step's tail, once it has been pulled outside the circle.
    public static func stepTail(_ a: Annotation) -> [CGPoint]? {
        guard a.style.tail, let tip = a.tail else { return nil }
        let center = a.start, radius = stepRadius(a)
        let length = distance(center, tip)
        guard length > radius + 0.001 else { return nil }
        let dx = (tip.x - center.x) / length, dy = (tip.y - center.y) / length
        let project = radius * radius / length
        let offset = radius * sqrt(length * length - radius * radius) / length
        let base = CGPoint(x: center.x + dx * project, y: center.y + dy * project)
        return [CGPoint(x: base.x - dy * offset, y: base.y + dx * offset), tip,
                CGPoint(x: base.x + dy * offset, y: base.y - dx * offset)]
    }

    public static func balloonTailPoint(_ a: Annotation) -> CGPoint {
        a.tail ?? CGPoint(x: a.frame.midX, y: a.frame.maxY + 30 * a.unit)
    }

    public static func balloonTail(_ a: Annotation) -> [CGPoint]? {
        let bounds = a.frame
        guard a.style.tail, bounds.width > 0, bounds.height > 0 else { return nil }
        let tip = balloonTailPoint(a)
        guard !bounds.contains(tip) else { return nil }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let length = distance(center, tip)
        guard length > 0.001 else { return nil }
        let dx = (tip.x - center.x) / length, dy = (tip.y - center.y) / length
        let width = min(0.3 * (bounds.width + bounds.height) / 2, min(bounds.width, bounds.height))
        /// Where the way from `from` to the tip leaves the balloon.
        func exit(_ from: CGPoint) -> CGPoint? {
            let vx = tip.x - from.x, vy = tip.y - from.y
            var best = CGFloat.infinity
            var result: CGPoint?
            var times: [CGFloat] = []
            if abs(vx) > 0.001 { times += [(bounds.minX - from.x) / vx, (bounds.maxX - from.x) / vx] }
            if abs(vy) > 0.001 { times += [(bounds.minY - from.y) / vy, (bounds.maxY - from.y) / vy] }
            for t in times where t >= -0.001 && t <= 1.001 && t < best {
                let x = from.x + vx * t, y = from.y + vy * t
                if x >= bounds.minX - 0.001, x <= bounds.maxX + 0.001, y >= bounds.minY - 0.001, y <= bounds.maxY + 0.001 {
                    best = t
                    result = CGPoint(x: min(max(x, bounds.minX), bounds.maxX), y: min(max(y, bounds.minY), bounds.maxY))
                }
            }
            return result
        }
        guard let first = exit(CGPoint(x: center.x - dy * width / 2, y: center.y + dx * width / 2)),
              let second = exit(CGPoint(x: center.x + dy * width / 2, y: center.y - dx * width / 2)) else { return nil }
        return [first, tip, second]
    }

    /// A balloon or step with its tail joined into one outline.
    public static func body(_ a: Annotation) -> CGPath {
        let body: CGPath
        let tail: [CGPoint]?
        if a.tool == .step {
            let r = stepRadius(a)
            body = CGPath(ellipseIn: CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2), transform: nil)
            tail = stepTail(a)
        } else {
            let frame = a.frame
            let radius = min(max(0, a.style.cornerRadius * a.unit), min(frame.width, frame.height) / 2)
            body = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
            tail = balloonTail(a)
        }
        guard let tail else { return body }
        let triangle = CGMutablePath()
        triangle.addLines(between: tail)
        triangle.closeSubpath()
        return body.union(triangle)
    }

    // MARK: Text

    public static let textPadding: CGFloat = 8
    public static let balloonPadding: CGFloat = 12

    /// The size text needs, with ShareX's padding and room for its outline.
    public static func textSize(_ a: Annotation) -> CGSize {
        let layout = ShapeText.layout(a.text, font: ShapeText.font(a.style, size: a.style.fontSize * a.unit))
        let extra = (textPadding + a.style.strokeWidth) * 2 * a.unit
        return CGSize(width: layout.size.width + extra, height: layout.size.height + extra)
    }

    /// The size a balloon that follows its text takes.
    public static func balloonSize(_ a: Annotation) -> CGSize {
        let layout = ShapeText.layout(a.text, font: ShapeText.font(a.style, size: a.style.fontSize * a.unit))
        let extra = (balloonPadding * 2 + a.style.strokeWidth) * a.unit
        return CGSize(width: max(layout.size.width, a.style.fontSize * a.unit) + extra, height: layout.size.height + extra)
    }

    // MARK: Bounds and hit tests

    /// The smallest rectangle around the shape's body.
    public static func bounds(_ a: Annotation) -> CGRect {
        switch a.tool {
        case .line, .arrow: return around(linePoints(a))
        case .freehand: return around(a.points)
        case .step:
            let r = stepRadius(a)
            return CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2)
        default: return a.frame
        }
    }

    /// The bounds with tails, line widths and shadows, for redrawing.
    public static func drawnBounds(_ a: Annotation) -> CGRect {
        var result = bounds(a)
        if canRotate(a.tool) { result = result.applying(turn(a)) }
        if a.tool == .speechBalloon { result = result.union(around(balloonTail(a) ?? [])) }
        if a.tool == .step { result = result.union(around(stepTail(a) ?? [])) }
        let margin = (a.style.strokeWidth * 8 + a.style.shadowBlur + max(abs(a.style.shadowOffsetX), abs(a.style.shadowOffsetY))) * a.unit
        return result.insetBy(dx: -margin, dy: -margin)
    }

    private static func around(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    private static func segment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        if length <= 0.001 { return distance(p, a) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / length, 0), 1)
        return distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    public static func hit(_ a: Annotation, at screenPoint: CGPoint, tolerance: CGFloat) -> Bool {
        // A turned shape is tested as if it were upright.
        let point = local(a, screenPoint)
        let reach = tolerance + a.style.strokeWidth * a.unit / 2
        func path(_ points: [CGPoint]) -> Bool {
            zip(points, points.dropFirst()).contains { segment(point, $0, $1) <= reach }
        }
        func inside(_ corners: [CGPoint]?) -> Bool {
            guard let corners else { return false }
            let triangle = CGMutablePath()
            triangle.addLines(between: corners)
            triangle.closeSubpath()
            return triangle.contains(point)
        }
        switch a.tool {
        case .line, .arrow: return path(linePoints(a))
        case .freehand: return path(a.points)
        case .step: return distance(point, a.start) <= stepRadius(a) + tolerance || inside(stepTail(a))
        case .speechBalloon: return a.frame.insetBy(dx: -tolerance, dy: -tolerance).contains(point) || inside(balloonTail(a))
        default:
            let box = a.frame.insetBy(dx: -tolerance, dy: -tolerance)
            if a.tool == .ellipse || ((a.tool == .magnify || a.tool == .spotlight) && a.style.ellipse) {
                let rx = box.width / 2, ry = box.height / 2
                guard rx > 0, ry > 0 else { return false }
                let x = (point.x - box.midX) / rx, y = (point.y - box.midY) / ry
                return x * x + y * y <= 1
            }
            return box.contains(point)
        }
    }

    // MARK: Handles

    public static func handles(_ a: Annotation) -> [(handle: ShapeHandle, point: CGPoint)] {
        switch a.tool {
        case .line, .arrow:
            var result: [(ShapeHandle, CGPoint)] = [(.start, a.start), (.end, a.end)]
            if canBend(a) { result.append((.curve, isBent(a) ? a.curve! : middle(a.start, a.end))) }
            return result
        case .freehand, .cursor: return []
        case .step:
            guard a.style.tail else { return [] }
            let r = stepRadius(a)
            return [(.tail, a.tail ?? CGPoint(x: a.start.x + r, y: a.start.y + r))]
        default:
            let f = a.frame
            var result: [(ShapeHandle, CGPoint)] = [
                (.topLeft, CGPoint(x: f.minX, y: f.minY)), (.top, CGPoint(x: f.midX, y: f.minY)),
                (.topRight, CGPoint(x: f.maxX, y: f.minY)), (.left, CGPoint(x: f.minX, y: f.midY)),
                (.right, CGPoint(x: f.maxX, y: f.midY)), (.bottomLeft, CGPoint(x: f.minX, y: f.maxY)),
                (.bottom, CGPoint(x: f.midX, y: f.maxY)), (.bottomRight, CGPoint(x: f.maxX, y: f.maxY))
            ]
            if canRotate(a.tool) { result.append((.rotate, CGPoint(x: f.midX, y: f.minY - rotateReach))) }
            if a.tool == .speechBalloon, a.style.tail { result.append((.tail, balloonTailPoint(a))) }
            return result.map { ($0.0, world(a, $0.1)) }
        }
    }

    public static func moved(_ a: Annotation, by delta: CGVector) -> Annotation {
        func shift(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + delta.dx, y: p.y + delta.dy) }
        var result = a
        result.start = shift(a.start)
        result.end = shift(a.end)
        result.points = a.points.map(shift)
        result.curve = a.curve.map(shift)
        result.tail = a.tail.map(shift)
        return result
    }

    /// An emoji stays square as it is resized, turned or not.
    private static func resizedSquare(_ original: Annotation, _ handle: ShapeHandle, to point: CGPoint) -> Annotation {
        let f = original.frame
        let size = max(f.width, f.height), half = size / 2, minimum = 16 * original.unit
        let center = rotate(middleOf(original), degrees: -original.rotation)
        let pointer = rotate(point, degrees: -original.rotation)
        let h = handle.horizontal, v = handle.vertical
        guard size > 0, h != 0 || v != 0 else { return original }
        let anchor = CGPoint(x: center.x - h * half, y: center.y - v * half)
        let fromX = h == 0 ? -CGFloat.infinity : h * (pointer.x - anchor.x)
        let fromY = v == 0 ? -CGFloat.infinity : v * (pointer.y - anchor.y)
        let new = max(minimum, max(fromX, fromY))
        var middle = center
        if h != 0 { middle.x = anchor.x + h * new / 2 }
        if v != 0 { middle.y = anchor.y + v * new / 2 }
        let moved = rotate(middle, degrees: original.rotation)
        var a = original
        a.start = CGPoint(x: moved.x - new / 2, y: moved.y - new / 2)
        a.end = CGPoint(x: moved.x + new / 2, y: moved.y + new / 2)
        return a
    }

    /// Resizing a turned shape: measured along its own sides, with the opposite side staying put.
    private static func resizedTurned(_ original: Annotation, _ handle: ShapeHandle, to point: CGPoint) -> Annotation {
        let f = original.frame
        let minimum = (original.tool == .text ? 10 : 1) * original.unit
        let center = rotate(middleOf(original), degrees: -original.rotation)
        let pointer = rotate(point, degrees: -original.rotation)
        var middle = center
        var width = f.width, height = f.height
        let h = handle.horizontal, v = handle.vertical
        guard h != 0 || v != 0, width > 0, height > 0 else { return original }
        if h != 0 {
            let anchor = center.x - h * f.width / 2
            let x = h < 0 ? min(pointer.x, anchor - minimum) : max(pointer.x, anchor + minimum)
            width = abs(anchor - x)
            middle.x = (anchor + x) / 2
        }
        if v != 0 {
            let anchor = center.y - v * f.height / 2
            let y = v < 0 ? min(pointer.y, anchor - minimum) : max(pointer.y, anchor + minimum)
            height = abs(anchor - y)
            middle.y = (anchor + y) / 2
        }
        let moved = rotate(middle, degrees: original.rotation)
        var a = original
        a.start = CGPoint(x: moved.x - width / 2, y: moved.y - height / 2)
        a.end = CGPoint(x: moved.x + width / 2, y: moved.y + height / 2)
        return a
    }

    /// `original` as it is when one of its handles is dragged to `point`.
    public static func dragged(_ original: Annotation, _ handle: ShapeHandle, to point: CGPoint) -> Annotation {
        var a = original
        switch handle {
        case .start, .end:
            let keepStraight = !isBent(original)
            if handle == .start { a.start = point } else { a.end = point }
            if keepStraight { a.curve = nil }
        case .curve: a.curve = point
        case .tail: a.tail = local(original, point)
        case .rotate: return rotated(original, to: angle(original, toward: point))
        default:
            if original.tool == .emoji {
                a = resizedSquare(original, handle, to: point)
            } else if canRotate(original.tool), original.rotation != 0 {
                a = resizedTurned(original, handle, to: point)
            } else {
                let f = original.frame
                var left = f.minX, right = f.maxX, top = f.minY, bottom = f.maxY
                if handle.horizontal < 0 { left = point.x }
                if handle.horizontal > 0 { right = point.x }
                if handle.vertical < 0 { top = point.y }
                if handle.vertical > 0 { bottom = point.y }
                // Dragged past the opposite side, the shape turns over.
                a.start = CGPoint(x: min(left, right), y: min(top, bottom))
                a.end = CGPoint(x: max(left, right), y: max(top, bottom))
            }
            // A turned balloon's tail goes on pointing at the same place.
            if a.tool == .speechBalloon, original.rotation != 0, let tail = original.tail {
                a.tail = local(a, world(original, tail))
            }
        }
        return a
    }
}
