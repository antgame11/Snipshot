// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Text inside shapes, laid out with Core Text so that it can be outlined.

import CoreGraphics
import CoreText
import Foundation

public enum ShapeText {
    public static func font(_ style: ShapeStyle, size: CGFloat) -> CTFont {
        var base: CTFont
        if !style.fontFamily.isEmpty {
            base = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(
                [kCTFontFamilyNameAttribute: style.fontFamily] as CFDictionary), size, nil)
        } else {
            base = CTFontCreateUIFontForLanguage(style.bold ? .emphasizedSystem : .system, size, nil)!
        }
        var traits: CTFontSymbolicTraits = []
        if style.bold { traits.insert(.traitBold) }
        if style.italic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let styled = CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) { base = styled }
        return base
    }

    public struct Line {
        public var line: CTLine
        public var width: CGFloat
        /// From the top of the text to the baseline.
        public var baseline: CGFloat
    }

    public struct Layout {
        public var lines: [Line] = []
        public var size = CGSize.zero
    }

    /// Breaks text at new lines, and where it would be wider than `maxWidth`.
    public static func layout(_ text: String, font: CTFont, maxWidth: CGFloat = .greatestFiniteMagnitude,
                              color: CGColor? = nil) -> Layout {
        var attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        if let color { attributes[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color }
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let height = ceil(ascent + descent + CTFontGetLeading(font))
        var result = Layout()
        var y: CGFloat = 0
        for paragraph in text.components(separatedBy: "\n") {
            let string = NSAttributedString(string: paragraph, attributes: attributes)
            let length = string.length
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var start = 0
            repeat {
                var count = maxWidth < .greatestFiniteMagnitude
                    ? CTTypesetterSuggestLineBreak(typesetter, start, Double(max(maxWidth, 1))) : length - start
                if length > 0, count <= 0 { count = 1 }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length == 0 ? 0 : count))
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
                result.lines.append(Line(line: line, width: max(0, width), baseline: y + ascent))
                result.size.width = max(result.size.width, ceil(width))
                y += height
                start += count
            } while start < length
        }
        result.size.height = y
        return result
    }

    private static func offset(_ line: Line, in width: CGFloat, _ alignment: TextAlignmentChoice) -> CGFloat {
        switch alignment {
        case .left: return 0
        case .center: return (width - line.width) / 2
        case .right: return width - line.width
        }
    }

    /// The outlines of the letters, with the text's top left corner at `origin` and y downward.
    public static func path(_ layout: Layout, origin: CGPoint, width: CGFloat, alignment: TextAlignmentChoice) -> CGPath {
        let path = CGMutablePath()
        for line in layout.lines {
            let x = origin.x + offset(line, in: width, alignment)
            for run in CTLineGetGlyphRuns(line.line) as! [CTRun] {
                let count = CTRunGetGlyphCount(run)
                let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetPositions(run, CFRange(), &positions)
                for i in 0..<count {
                    // Glyph outlines grow upward.
                    var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: x + positions[i].x,
                                                      ty: origin.y + line.baseline - positions[i].y)
                    if let glyph = CTFontCreatePathForGlyph(font, glyphs[i], &transform) { path.addPath(glyph) }
                }
            }
        }
        return path
    }

    /// Draws the text in its color, including color symbols such as emoji, in a context whose y
    /// axis points down.
    public static func draw(_ layout: Layout, in context: CGContext, origin: CGPoint, width: CGFloat,
                            alignment: TextAlignmentChoice) {
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for line in layout.lines {
            context.textPosition = CGPoint(x: origin.x + offset(line, in: width, alignment), y: origin.y + line.baseline)
            CTLineDraw(line.line, context)
        }
        context.restoreGState()
    }
}
