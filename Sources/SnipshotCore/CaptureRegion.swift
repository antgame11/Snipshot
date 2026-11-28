// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's CaptureRegion.cs and the masking of RegionCaptureTasks.cs.

import CoreGraphics

public enum RegionShape: String, Codable, CaseIterable {
    case rectangle, ellipse, freehand
}

/// One chosen area, in global points.
public struct CaptureRegion: Equatable {
    public var shape: RegionShape
    public var bounds: CGRect
    /// A freehand area's outline.
    public var points: [CGPoint]

    public init(_ shape: RegionShape = .rectangle, _ bounds: CGRect, points: [CGPoint] = []) {
        self.shape = shape
        self.bounds = bounds
        self.points = points
    }

    /// A freehand area drawn through some points.
    public init(freehand points: [CGPoint]) {
        self.init(.freehand, Self.around(points), points: points)
    }

    static func around(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    public func contains(_ point: CGPoint) -> Bool {
        guard bounds.contains(point) else { return false }
        switch shape {
        case .rectangle: return true
        case .ellipse:
            let x = (point.x - bounds.midX) / (bounds.width / 2), y = (point.y - bounds.midY) / (bounds.height / 2)
            return x * x + y * y <= 1
        case .freehand: return points.count >= 3 && path.contains(point, using: .evenOdd)
        }
    }

    public func offset(dx: CGFloat, dy: CGFloat) -> CaptureRegion {
        CaptureRegion(shape, bounds.offsetBy(dx: dx, dy: dy), points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) })
    }

    public var path: CGPath {
        switch shape {
        case .rectangle: return CGPath(rect: bounds, transform: nil)
        case .ellipse: return CGPath(ellipseIn: bounds, transform: nil)
        case .freehand:
            let path = CGMutablePath()
            if points.count >= 2 {
                path.addLines(between: points)
                path.closeSubpath()
            }
            return path
        }
    }

    /// Whether the picture needs parts of it made see-through.
    public static func needsMask(_ regions: [CaptureRegion]) -> Bool {
        regions.count > 1 || regions.contains { $0.shape != .rectangle }
    }

    /// The rectangle around all the regions, widened to whole pixels.
    public static func bounds(of regions: [CaptureRegion], scale: CGFloat) -> CGRect {
        let around = CaptureGeometry.union(regions.map(\.bounds))
        guard scale > 0, !around.isNull, !around.isEmpty else { return around }
        // A hair of slack, so that an edge already on a pixel stays there.
        let left = (around.minX * scale + 0.001).rounded(.down), top = (around.minY * scale + 0.001).rounded(.down)
        let right = (around.maxX * scale - 0.001).rounded(.up), bottom = (around.maxY * scale - 0.001).rounded(.up)
        return CGRect(x: left / scale, y: top / scale, width: (right - left) / scale, height: (bottom - top) / scale)
    }

    /// `image`, the picture of `rect`, with everything outside the regions made see-through.
    public static func mask(_ image: CGImage, of rect: CGRect, to regions: [CaptureRegion]) -> CGImage? {
        guard needsMask(regions), rect.width > 0, rect.height > 0 else { return image }
        var space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        if space.model != .rgb || !space.supportsOutput { space = CGColorSpace(name: CGColorSpace.sRGB)! }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Points of the screen, with y downward, to pixels of the picture.
        let pixels = CGAffineTransform(a: CGFloat(image.width) / rect.width, b: 0, c: 0, d: -CGFloat(image.height) / rect.height,
                                       tx: -rect.minX * CGFloat(image.width) / rect.width,
                                       ty: CGFloat(image.height) + rect.minY * CGFloat(image.height) / rect.height)
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        for region in regions {
            context.saveGState()
            var transform = pixels
            if let path = region.path.copy(using: &transform) {
                context.addPath(path)
                context.clip(using: .evenOdd)
                // Replacing, so that areas that overlap look the same as one.
                context.setBlendMode(.copy)
                context.draw(image, in: whole)
            }
            context.restoreGState()
        }
        return context.makeImage()
    }
}
