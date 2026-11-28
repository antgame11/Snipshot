// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum FileNames {
    /// `folder/name.ext`, adding " (2)", " (3)" and so on instead of replacing a file.
    public static func unique(_ url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var result = url
        var number = 2
        while FileManager.default.fileExists(atPath: result.path) {
            let name = "\(base) (\(number))"
            result = folder.appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)")
            number += 1
        }
        return result
    }
}

public enum ImageEncoder {
    public static func data(_ image: CGImage, type: UTType, quality: Double? = nil) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        var properties: [CFString: Any] = [:]
        if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// JPEG has no transparency, so transparent pixels are placed on white.
    public static func flattened(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        var space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        if space.model != .rgb || !space.supportsOutput { space = CGColorSpace(name: CGColorSpace.sRGB)! }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    public static func encode(_ image: CGImage, format: ImageFileFormat, jpegQuality: Int = 90) -> Data? {
        switch format {
        case .png: return data(image, type: .png)
        case .jpeg: return data(flattened(image), type: .jpeg, quality: Double(min(max(jpegQuality, 0), 100)) / 100)
        case .gif: return data(image, type: .gif)
        case .bmp: return data(flattened(image), type: .bmp)
        case .tiff: return data(image, type: .tiff)
        }
    }

    /// Encodes with the image settings: a PNG larger than the limit (in KiB) becomes a JPEG when asked.
    public static func screenshot(_ image: CGImage, settings: ImageTaskSettings) -> (data: Data, pathExtension: String)? {
        guard let first = encode(image, format: settings.imageFormat, jpegQuality: settings.jpegQuality) else { return nil }
        if settings.autoUseJPEG, settings.imageFormat != .jpeg, first.count > settings.autoUseJPEGSize * 1024,
           let jpeg = encode(image, format: .jpeg, jpegQuality: settings.jpegQuality) {
            return (jpeg, "jpg")
        }
        return (first, settings.imageFormat.pathExtension)
    }

    /// A copy scaled down for "Save thumbnail image to file". A zero side follows the other.
    public static func thumbnail(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        var size = CGSize(width: CGFloat(width), height: CGFloat(height))
        if width <= 0 && height <= 0 { return nil }
        if width <= 0 { size.width = (size.height * w / h).rounded() }
        if height <= 0 { size.height = (size.width * h / w).rounded() }
        guard size.width >= 1, size.height >= 1 else { return nil }
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        // Fill the size, cutting off what does not fit, as ShareX does when both sides are given.
        let scale = max(size.width / w, size.height / h)
        let drawn = CGSize(width: w * scale, height: h * scale)
        context.draw(image, in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                                       width: drawn.width, height: drawn.height))
        return context.makeImage()
    }
}
