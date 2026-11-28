// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import CoreGraphics

/// A picture of one display.
public struct DisplayShot {
    public let displayID: CGDirectDisplayID
    /// Bounds in global points, origin top left of the primary display.
    public let frame: CGRect
    /// Pixels per point of `image`.
    public let scale: CGFloat
    public let image: CGImage

    public init(displayID: CGDirectDisplayID, frame: CGRect, scale: CGFloat, image: CGImage) {
        self.displayID = displayID
        self.frame = frame
        self.scale = scale
        self.image = image
    }
}

public enum Compositor {
    /// Cuts `rect` (global points) out of the display pictures. A rectangle on a single display is
    /// cropped without resampling. A rectangle spanning displays is drawn at the highest scale
    /// among them; parts that no display covers stay transparent.
    public static func crop(_ rect: CGRect, from shots: [DisplayShot]) -> CGImage? {
        let touched = shots.filter {
            let overlap = $0.frame.intersection(rect)
            return !overlap.isNull && overlap.width > 0.01 && overlap.height > 0.01
        }
        guard let first = touched.first else { return nil }

        if touched.count == 1, first.frame.insetBy(dx: -0.01, dy: -0.01).contains(rect) {
            let s = first.scale
            let pixels = CGRect(x: ((rect.minX - first.frame.minX) * s).rounded(),
                                y: ((rect.minY - first.frame.minY) * s).rounded(),
                                width: (rect.width * s).rounded(),
                                height: (rect.height * s).rounded())
            if pixels.width < 1 || pixels.height < 1 { return nil }
            if pixels == CGRect(x: 0, y: 0, width: first.image.width, height: first.image.height) {
                return first.image
            }
            return first.image.cropping(to: pixels)
        }

        let scale = touched.map(\.scale).max() ?? 1
        let width = Int((rect.width * scale).rounded())
        let height = Int((rect.height * scale).rounded())
        guard width > 0, height > 0 else { return nil }

        var space = first.image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        if space.model != .rgb || !space.supportsOutput {
            space = CGColorSpace(name: CGColorSpace.sRGB)!
        }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high

        for shot in touched {
            let x = (shot.frame.minX - rect.minX) * scale
            let top = (shot.frame.minY - rect.minY) * scale
            let w = shot.frame.width * scale
            let h = shot.frame.height * scale
            // CoreGraphics bitmaps have their origin at the bottom left.
            context.draw(shot.image, in: CGRect(x: x, y: CGFloat(height) - top - h, width: w, height: h))
        }

        return context.makeImage()
    }
}
