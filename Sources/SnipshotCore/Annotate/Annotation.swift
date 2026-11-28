// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The shapes of ShareX's image editor and the settings they are drawn with, ported from
// ShareX.ImageEditor's Core/Annotations and Integration/ImageEditorOptions.cs.

import CoreGraphics
import Foundation

/// The tools of the region capture toolbar, in ShareX's order. Crop and Cut out belong to the
/// editor window only.
public enum AnnotationTool: String, Codable, CaseIterable {
    case select, rectangle, ellipse, line, arrow, freehand, text, speechBalloon, step, image, clone, emoji, cursor,
         highlight, smartEraser, blur, pixelate, magnify, spotlight

    public var title: String {
        switch self {
        case .select: return "Select"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .freehand: return "Freehand"
        case .text: return "Text"
        case .speechBalloon: return "Speech balloon"
        case .step: return "Step"
        case .image: return "Image"
        case .clone: return "Clone"
        case .emoji: return "Emoji"
        case .cursor: return "Cursor"
        case .highlight: return "Highlight"
        case .smartEraser: return "Smart eraser"
        case .blur: return "Blur"
        case .pixelate: return "Pixelate"
        case .magnify: return "Magnify"
        case .spotlight: return "Spotlight"
        }
    }

    public var icon: String {
        switch self {
        case .speechBalloon: return "speech-balloon"
        case .smartEraser: return "smart-eraser"
        default: return rawValue
        }
    }

    /// ShareX's keys: a letter, and for some a number pad key.
    public var hotkey: String {
        switch self {
        case .select: return "V"
        case .rectangle: return "R"
        case .ellipse: return "E"
        case .line: return "L"
        case .arrow: return "A"
        case .freehand: return "F"
        case .text: return "T"
        case .speechBalloon: return "O"
        case .step: return "N"
        case .image: return "I"
        case .clone: return "D"
        case .emoji: return "J"
        case .cursor: return "K"
        case .highlight: return "H"
        case .smartEraser: return "W"
        case .blur: return "B"
        case .pixelate: return "P"
        case .magnify: return "M"
        case .spotlight: return "S"
        }
    }

    public var numberPadKey: Int? {
        switch self {
        case .rectangle: return 1
        case .ellipse: return 2
        case .freehand: return 3
        case .line: return 4
        case .arrow: return 5
        case .text: return 6
        case .step: return 7
        case .blur: return 8
        case .pixelate: return 9
        default: return nil
        }
    }

    /// The tool ShareX starts with next time, if this one was used.
    var isRemembered: Bool { self != .select && self != .image && self != .clone && self != .emoji }

    public var isEffect: Bool { [.blur, .pixelate, .magnify, .highlight].contains(self) }

    public var strengthRange: ClosedRange<Double> {
        switch self {
        case .blur, .pixelate: return 1...200
        case .magnify: return 1...10
        case .spotlight: return 1...100
        default: return 1...30
        }
    }
}

/// A color as ShareX stores it, 0xAARRGGBB.
public struct ShapeColor: Codable, Hashable {
    public var argb: UInt32
    public init(_ argb: UInt32) { self.argb = argb }

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        argb = byte(alpha) << 24 | byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    /// "#AARRGGBB" or "#RRGGBB".
    public init?(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        argb = digits.count == 6 ? 0xFF00_0000 | value : value
    }

    public var alpha: Double { Double(argb >> 24 & 255) / 255 }
    public var red: Double { Double(argb >> 16 & 255) / 255 }
    public var green: Double { Double(argb >> 8 & 255) / 255 }
    public var blue: Double { Double(argb & 255) / 255 }
    public var hex: String { String(format: "#%08X", argb) }
    public var isClear: Bool { argb >> 24 == 0 }

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)])!
    }

    public static let clear = ShapeColor(0x0000_0000)
    public static let primary = ShapeColor(0xFFF2_3C3C)
    public static let secondary = ShapeColor(0xFFFA_FAFA)
    public static let yellow = ShapeColor(0xFFFF_FF00)
    public static let shadow = ShapeColor(0x8000_0000)
}

public enum ShapeBorderStyle: String, Titled {
    case solid, dash, dot, dashDot, dashDotDot
    public var title: String {
        switch self {
        case .solid: return "Solid"
        case .dash: return "Dash"
        case .dot: return "Dot"
        case .dashDot: return "Dash dot"
        case .dashDotDot: return "Dash dot dot"
        }
    }
    /// Lengths in multiples of the line's width.
    public var pattern: [CGFloat] {
        switch self {
        case .solid: return []
        case .dash: return [3, 1]
        case .dot: return [1, 1]
        case .dashDot: return [3, 1, 1, 1]
        case .dashDotDot: return [3, 1, 1, 1, 1, 1]
        }
    }
}

public enum ArrowStyle: String, Titled {
    case classic, modern, double, basic, line
    public var title: String { rawValue.capitalized }
}

public enum StepType: String, Titled {
    case numeric, uppercaseLetter, lowercaseLetter, uppercaseRoman, lowercaseRoman
    public var title: String {
        switch self {
        case .numeric: return "1, 2, 3 ..."
        case .uppercaseLetter: return "A, B, C ..."
        case .lowercaseLetter: return "a, b, c ..."
        case .uppercaseRoman: return "I, II, III ..."
        case .lowercaseRoman: return "i, ii, iii ..."
        }
    }

    public func format(_ value: Int) -> String {
        guard value > 0 else { return String(value) }
        var result = ""
        switch self {
        case .numeric: return String(value)
        case .uppercaseLetter, .lowercaseLetter:
            var current = value
            while current > 0 {
                current -= 1
                result = String(UnicodeScalar(UInt8(65 + current % 26))) + result
                current /= 26
            }
        case .uppercaseRoman, .lowercaseRoman:
            var remaining = value
            for (number, symbol) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"),
                                     (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] {
                while remaining >= number {
                    result += symbol
                    remaining -= number
                }
            }
        }
        return self == .lowercaseLetter || self == .lowercaseRoman ? result.lowercased() : result
    }
}

public enum TextAlignmentChoice: String, Titled {
    case left, center, right
    public var title: String { rawValue.capitalized }
}

/// The pointer pictures the Cursor tool can stamp. ShareX offers Windows pointers; these are the
/// Mac's.
public enum PointerShape: String, Titled {
    case arrow, pointingHand, iBeam, crosshair, openHand, closedHand, resizeLeftRight, resizeUpDown, notAllowed, contextMenu
    public var title: String {
        switch self {
        case .arrow: return "Arrow"
        case .pointingHand: return "Hand"
        case .iBeam: return "I beam"
        case .crosshair: return "Cross"
        case .openHand: return "Open hand"
        case .closedHand: return "Closed hand"
        case .resizeLeftRight: return "Resize horizontal"
        case .resizeUpDown: return "Resize vertical"
        case .notAllowed: return "No"
        case .contextMenu: return "Menu"
        }
    }
}

/// Everything about a shape that the toolbar can change. Sizes are in image pixels.
public struct ShapeStyle: Codable, Equatable {
    public var strokeColor = ShapeColor.primary
    public var fillColor = ShapeColor.clear
    public var textColor = ShapeColor.secondary
    public var strokeWidth = 4.0
    public var borderStyle = ShapeBorderStyle.solid
    public var cornerRadius = 4.0
    public var shadow = false
    public var shadowColor = ShapeColor.shadow
    public var shadowBlur = 4.0
    public var shadowOpacity = 1.0
    public var shadowOffsetX = 3.0
    public var shadowOffsetY = 3.0
    public var fontSize = 48.0
    /// Empty for the system font.
    public var fontFamily = ""
    public var alignment = TextAlignmentChoice.center
    public var bold = true
    public var italic = false
    public var arrowStyle = ArrowStyle.classic
    public var roundedCorners = true
    public var freehandArrow = false
    public var tail = true
    public var autoSize = false
    public var stepType = StepType.numeric
    /// Blur radius, pixel size, zoom or darkness.
    public var strength = 30.0
    public var spotlightBlur = 0.0
    public var ellipse = false
    public var pointer = PointerShape.arrow
    public init() {}
}

/// The toolbar's remembered settings, with ShareX's defaults. Tools that look alike share some.
public struct AnnotationOptions: Codable, Equatable {
    public var lastTool = AnnotationTool.rectangle

    public var borderColor = ShapeColor.primary
    public var fillColor = ShapeColor.clear
    public var thickness = 4.0
    public var cornerRadius = 4.0
    public var shadow = false
    public var shadowColor = ShapeColor.shadow
    public var shadowBlur = 4.0
    public var shadowOpacity = 1.0
    public var shadowOffsetX = 3.0
    public var shadowOffsetY = 3.0
    public var borderStyle = ShapeBorderStyle.solid
    public var arrowStyle = ArrowStyle.classic
    public var arrowRoundedCorners = true
    public var freehandArrow = false
    public var pointer = PointerShape.arrow

    public var textBorderColor = ShapeColor.primary
    public var textTextColor = ShapeColor.secondary
    public var textThickness = 8.0
    public var textFontSize = 48.0
    public var textFontFamily = ""
    public var textAlignment = TextAlignmentChoice.center
    public var textBold = true
    public var textItalic = false

    public var balloonBorderColor = ShapeColor.clear
    public var balloonFillColor = ShapeColor.primary
    public var balloonTextColor = ShapeColor.secondary
    public var balloonThickness = 4.0
    public var balloonFontSize = 48.0
    public var balloonFontFamily = ""
    public var balloonAlignment = TextAlignmentChoice.center
    public var balloonBold = true
    public var balloonItalic = false
    public var balloonTail = true
    public var balloonAutoSize = false

    public var stepBorderColor = ShapeColor.clear
    public var stepFillColor = ShapeColor.primary
    public var stepTextColor = ShapeColor.secondary
    public var stepThickness = 4.0
    public var stepFontSize = 30.0
    public var stepBold = true
    public var stepType = StepType.numeric
    public var stepTail = true

    public var highlightColor = ShapeColor.yellow

    public var blurStrength = 30.0
    public var pixelateStrength = 20.0
    public var magnifierStrength = 2.0
    public var magnifierEllipse = false
    public var magnifierBorderColor = ShapeColor.clear
    public var magnifierThickness = 4.0
    public var magnifierBorderStyle = ShapeBorderStyle.solid
    public var spotlightStrength = 30.0
    public var spotlightBlur = 0.0
    public var spotlightEllipse = false

    public var lastEmoji = "😀"
    /// Where the toolbar was dragged to, as x and y; empty for the top of the screen.
    public var toolbarAnchorPosition: [Double] = []

    public init() {}

    /// Which remembered values a tool's style fields come from.
    private static func fields(_ tool: AnnotationTool) -> [(WritableKeyPath<AnnotationOptions, ShapeColor>?,
                                                          WritableKeyPath<ShapeStyle, ShapeColor>?)] {
        switch tool {
        case .rectangle, .ellipse, .line, .arrow, .freehand:
            return [(\.borderColor, \.strokeColor), (\.fillColor, \.fillColor)]
        case .text: return [(\.textBorderColor, \.strokeColor), (\.textTextColor, \.textColor)]
        case .speechBalloon:
            return [(\.balloonBorderColor, \.strokeColor), (\.balloonFillColor, \.fillColor), (\.balloonTextColor, \.textColor)]
        case .step: return [(\.stepBorderColor, \.strokeColor), (\.stepFillColor, \.fillColor), (\.stepTextColor, \.textColor)]
        case .highlight: return [(\.highlightColor, \.fillColor)]
        case .magnify: return [(\.magnifierBorderColor, \.strokeColor)]
        default: return []
        }
    }

    /// Calls `visit` with every pair of a remembered value and the style field it fills.
    private static func map(_ tool: AnnotationTool, number: (WritableKeyPath<AnnotationOptions, Double>, WritableKeyPath<ShapeStyle, Double>) -> Void,
                            flag: (WritableKeyPath<AnnotationOptions, Bool>, WritableKeyPath<ShapeStyle, Bool>) -> Void) {
        switch tool {
        case .rectangle, .ellipse, .line, .arrow, .freehand:
            number(\.thickness, \.strokeWidth)
            number(\.cornerRadius, \.cornerRadius)
            flag(\.shadow, \.shadow)
            if tool == .arrow { flag(\.arrowRoundedCorners, \.roundedCorners) }
            if tool == .freehand { flag(\.freehandArrow, \.freehandArrow) }
        case .text:
            number(\.textThickness, \.strokeWidth)
            number(\.textFontSize, \.fontSize)
            flag(\.shadow, \.shadow)
            flag(\.textBold, \.bold)
            flag(\.textItalic, \.italic)
        case .speechBalloon:
            number(\.balloonThickness, \.strokeWidth)
            number(\.cornerRadius, \.cornerRadius)
            number(\.balloonFontSize, \.fontSize)
            flag(\.shadow, \.shadow)
            flag(\.balloonTail, \.tail)
            flag(\.balloonAutoSize, \.autoSize)
            flag(\.balloonBold, \.bold)
            flag(\.balloonItalic, \.italic)
        case .step:
            number(\.stepThickness, \.strokeWidth)
            number(\.stepFontSize, \.fontSize)
            flag(\.shadow, \.shadow)
            flag(\.stepTail, \.tail)
            flag(\.stepBold, \.bold)
        case .blur: number(\.blurStrength, \.strength)
        case .pixelate: number(\.pixelateStrength, \.strength)
        case .magnify:
            number(\.magnifierStrength, \.strength)
            number(\.magnifierThickness, \.strokeWidth)
            flag(\.magnifierEllipse, \.ellipse)
        case .spotlight:
            number(\.spotlightStrength, \.strength)
            number(\.spotlightBlur, \.spotlightBlur)
            flag(\.spotlightEllipse, \.ellipse)
        default: break
        }
    }

    /// The style a new shape of `tool` gets.
    public func style(for tool: AnnotationTool) -> ShapeStyle {
        var style = ShapeStyle()
        style.shadowColor = shadowColor
        style.shadowBlur = shadowBlur
        style.shadowOpacity = shadowOpacity
        style.shadowOffsetX = shadowOffsetX
        style.shadowOffsetY = shadowOffsetY
        for (source, target) in Self.fields(tool) {
            if let source, let target { style[keyPath: target] = self[keyPath: source] }
        }
        Self.map(tool, number: { style[keyPath: $1] = self[keyPath: $0] }, flag: { style[keyPath: $1] = self[keyPath: $0] })
        switch tool {
        case .rectangle, .ellipse, .line, .freehand: style.borderStyle = borderStyle
        case .arrow: style.arrowStyle = arrowStyle
        case .text:
            style.fontFamily = textFontFamily
            style.alignment = textAlignment
            style.fillColor = .clear
        case .speechBalloon:
            style.fontFamily = balloonFontFamily
            style.alignment = balloonAlignment
        case .step: style.stepType = stepType
        case .magnify: style.borderStyle = magnifierBorderStyle
        case .cursor: style.pointer = pointer
        default: break
        }
        return style
    }

    /// Remembers a style chosen for `tool`.
    public mutating func remember(_ style: ShapeStyle, for tool: AnnotationTool) {
        if [.rectangle, .ellipse, .line, .arrow, .freehand, .text, .speechBalloon, .step].contains(tool) {
            shadowColor = style.shadowColor
            shadowBlur = style.shadowBlur
            shadowOpacity = style.shadowOpacity
            shadowOffsetX = style.shadowOffsetX
            shadowOffsetY = style.shadowOffsetY
        }
        for (target, source) in Self.fields(tool) {
            if let target, let source { self[keyPath: target] = style[keyPath: source] }
        }
        var copy = self
        Self.map(tool, number: { copy[keyPath: $0] = style[keyPath: $1] }, flag: { copy[keyPath: $0] = style[keyPath: $1] })
        self = copy
        switch tool {
        case .rectangle, .ellipse, .line, .freehand: borderStyle = style.borderStyle
        case .arrow: arrowStyle = style.arrowStyle
        case .text:
            textFontFamily = style.fontFamily
            textAlignment = style.alignment
        case .speechBalloon:
            balloonFontFamily = style.fontFamily
            balloonAlignment = style.alignment
        case .step: stepType = style.stepType
        case .magnify: magnifierBorderStyle = style.borderStyle
        case .cursor: pointer = style.pointer
        default: break
        }
    }
}

/// A picture carried by a shape. Two are the same only if they are the same picture.
public struct ShapePicture: Equatable {
    public let id = UUID()
    public let image: CGImage
    public init(_ image: CGImage) { self.image = image }
    public static func == (a: ShapePicture, b: ShapePicture) -> Bool { a.id == b.id }
}

/// What the smart eraser paints: one color, or the pixels of an edge stretched across.
public enum EraserFill: Equatable {
    case solid(ShapeColor)
    /// A column one pixel wide, stretched sideways.
    case rows([UInt32])
    /// A row one pixel high, stretched downward.
    case columns([UInt32])
}

/// One shape. Points are in the canvas's coordinates, with y growing downward.
public struct Annotation: Equatable, Identifiable {
    public var id = UUID()
    public var tool: AnnotationTool
    public var start: CGPoint
    public var end: CGPoint
    /// Canvas units in one image pixel, by which the style's sizes are multiplied.
    public var unit: CGFloat
    public var style: ShapeStyle
    /// Degrees turned about the middle of the frame, clockwise on screen.
    public var rotation: CGFloat = 0
    /// Freehand's path.
    public var points: [CGPoint] = []
    /// The point a bent line or arrow passes through.
    public var curve: CGPoint?
    /// Where a speech balloon's or step's tail points; nil for the default. A turned balloon's is
    /// kept as it would be before turning.
    public var tail: CGPoint?
    public var text = ""
    public var number = 1
    public var picture: ShapePicture?
    public var eraser: EraserFill?

    public init(tool: AnnotationTool, start: CGPoint, end: CGPoint? = nil, unit: CGFloat = 1, style: ShapeStyle = ShapeStyle()) {
        self.tool = tool
        self.start = start
        self.end = end ?? start
        self.unit = unit
        self.style = style
    }

    /// The rectangle between the two points.
    public var frame: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
}
