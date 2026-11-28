// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Ported from ShareX.ScreenCaptureLib (RegionSelectionOverlay.cs, RegionCaptureWindow.axaml.cs).

import CoreGraphics

/// All "global" coordinates are in points with the origin at the top left of the primary display
/// (the CoreGraphics display space).
public enum CaptureGeometry {
    /// Smallest selection, in pixels, that a drag has to reach to count as a region.
    public static let minimumSize: CGFloat = 5

    /// Creates the rectangle spanning two pointer positions. Each position addresses a whole pixel and
    /// both of those pixels are part of the result, so the first to the last pixel of a 1920x1080
    /// surface is 1920x1080 rather than 1919x1079. `scale` is the number of pixels per point.
    public static func selectionRect(from first: CGPoint, to second: CGPoint, bounds: CGRect,
                                     scale: CGFloat, square: Bool = false) -> CGRect {
        let minX = (bounds.minX * scale).rounded()
        let minY = (bounds.minY * scale).rounded()
        let maxX = (bounds.maxX * scale).rounded() - 1
        let maxY = (bounds.maxY * scale).rounded() - 1

        func pixel(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            min(max((value * scale).rounded(.down), low), max(low, high))
        }

        let x1 = pixel(first.x, minX, maxX)
        let y1 = pixel(first.y, minY, maxY)
        var x2 = pixel(second.x, minX, maxX)
        var y2 = pixel(second.y, minY, maxY)

        if square {
            let dx = x2 - x1
            let dy = y2 - y1
            var side = max(abs(dx), abs(dy))
            let availableWidth = dx < 0 ? x1 - minX : maxX - x1
            let availableHeight = dy < 0 ? y1 - minY : maxY - y1
            side = max(0, min(side, min(availableWidth, availableHeight)))
            x2 = x1 + (dx < 0 ? -side : side)
            y2 = y1 + (dy < 0 ? -side : side)
        }

        return CGRect(x: min(x1, x2) / scale,
                      y: min(y1, y2) / scale,
                      width: (abs(x2 - x1) + 1) / scale,
                      height: (abs(y2 - y1) + 1) / scale)
    }

    /// Moves a rectangle by a delta without letting it leave `bounds`.
    public static func move(_ rect: CGRect, by delta: CGPoint, within bounds: CGRect) -> CGRect {
        var result = rect.offsetBy(dx: delta.x, dy: delta.y)
        result.origin.x = min(max(result.origin.x, bounds.minX), max(bounds.minX, bounds.maxX - result.width))
        result.origin.y = min(max(result.origin.y, bounds.minY), max(bounds.minY, bounds.maxY - result.height))
        return result
    }

    /// What is recorded of a rectangle: its part on the display holding most of it. Nil when that
    /// part is too small to record.
    public static func recordingArea(_ rect: CGRect, displays: [CGRect]) -> (display: Int, rect: CGRect)? {
        func size(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        let parts = displays.map { $0.intersection(rect) }
        guard let best = parts.indices.max(by: { size(parts[$0]) < size(parts[$1]) }),
              !parts[best].isNull, parts[best].width >= 16, parts[best].height >= 16 else { return nil }
        return (best, parts[best])
    }

    /// The pixels of a recording of `size` points. Video needs even sides.
    public static func recordingPixels(_ size: CGSize, scale: CGFloat, even: Bool) -> (width: Int, height: Int) {
        func side(_ points: CGFloat) -> Int {
            let pixels = max(2, Int((points * scale + 0.001).rounded(.down)))
            return even ? pixels - pixels % 2 : pixels
        }
        return (side(size.width), side(size.height))
    }

    public static func union(_ rects: [CGRect]) -> CGRect {
        rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
    }
}
