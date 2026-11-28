// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Reads the small part of SVG that ShareX's icon files use, like ShareX.Icons/SvgIconDrawing.cs.
// The system's SVG support drops shapes under <mask>, which many of these icons rely on.

import CoreGraphics
import Foundation

public enum SVGPathParser {
    public static func parse(_ data: String) -> CGPath {
        var scanner = Scanner(data)
        let path = CGMutablePath()
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastCubic: CGPoint?
        var lastQuad: CGPoint?
        var command: Character = " "

        while true {
            if let next = scanner.command() {
                command = next
            } else if !scanner.hasNumber || command == " " || command == "Z" || command == "z" {
                break
            }

            let relative = command.isLowercase
            let base = relative ? current : .zero
            func point() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return CGPoint(x: base.x + x, y: base.y + y)
            }
            var cubic: CGPoint?
            var quad: CGPoint?

            switch Character(command.uppercased()) {
            case "M":
                guard let p = point() else { return path }
                path.move(to: p)
                current = p
                start = p
                // Further coordinate pairs after a move are lines.
                command = relative ? "l" : "L"
            case "L":
                guard let p = point() else { return path }
                path.addLine(to: p)
                current = p
            case "H":
                guard let x = scanner.number() else { return path }
                current = CGPoint(x: (relative ? current.x : 0) + x, y: current.y)
                path.addLine(to: current)
            case "V":
                guard let y = scanner.number() else { return path }
                current = CGPoint(x: current.x, y: (relative ? current.y : 0) + y)
                path.addLine(to: current)
            case "C":
                guard let c1 = point(), let c2 = point(), let p = point() else { return path }
                path.addCurve(to: p, control1: c1, control2: c2)
                cubic = c2
                current = p
            case "S":
                guard let c2 = point(), let p = point() else { return path }
                let c1 = lastCubic.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                path.addCurve(to: p, control1: c1, control2: c2)
                cubic = c2
                current = p
            case "Q":
                guard let c = point(), let p = point() else { return path }
                path.addQuadCurve(to: p, control: c)
                quad = c
                current = p
            case "T":
                guard let p = point() else { return path }
                let c = lastQuad.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                path.addQuadCurve(to: p, control: c)
                quad = c
                current = p
            case "A":
                guard let rx = scanner.number(), let ry = scanner.number(), let angle = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(), let p = point() else { return path }
                addArc(to: path, from: current, to: p, rx: rx, ry: ry, degrees: angle, largeArc: large, sweep: sweep)
                current = p
            case "Z":
                path.closeSubpath()
                current = start
            default:
                return path
            }

            lastCubic = cubic
            lastQuad = quad
        }

        return path
    }

    /// Converts SVG's endpoint arc notation to a center and draws it as a transformed unit circle.
    private static func addArc(to path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx: CGFloat, ry: CGFloat,
                               degrees: CGFloat, largeArc: Bool, sweep: Bool) {
        var rx = abs(rx), ry = abs(ry)
        if p0 == p1 { return }
        if rx == 0 || ry == 0 {
            path.addLine(to: p1)
            return
        }
        let phi = degrees * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x = cosPhi * dx + sinPhi * dy
        let y = -sinPhi * dx + cosPhi * dy
        let lambda = x * x / (rx * rx) + y * y / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y * y - ry * ry * x * x
        let denominator = rx * rx * y * y + ry * ry * x * x
        var factor = denominator == 0 ? 0 : max(0, numerator / denominator).squareRoot()
        if largeArc == sweep { factor = -factor }
        let cx = factor * rx * y / ry
        let cy = -factor * ry * x / rx
        let center = CGPoint(x: cosPhi * cx - sinPhi * cy + (p0.x + p1.x) / 2,
                             y: sinPhi * cx + cosPhi * cy + (p0.y + p1.y) / 2)
        let startAngle = atan2((y - cy) / ry, (x - cx) / rx)
        let endAngle = atan2((-y - cy) / ry, (-x - cx) / rx)
        var delta = endAngle - startAngle
        if sweep && delta < 0 { delta += 2 * .pi }
        if !sweep && delta > 0 { delta -= 2 * .pi }
        let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: phi).scaledBy(x: rx, y: ry)
        path.addRelativeArc(center: .zero, radius: 1, startAngle: startAngle, delta: delta, transform: transform)
    }

    struct Scanner {
        private let characters: [Character]
        private var index = 0

        init(_ text: String) { characters = Array(text) }

        private mutating func skipSeparators() {
            while index < characters.count, characters[index].isWhitespace || characters[index] == "," { index += 1 }
        }

        mutating func command() -> Character? {
            skipSeparators()
            guard index < characters.count, characters[index].isLetter,
                  characters[index] != "e", characters[index] != "E" else { return nil }
            defer { index += 1 }
            return characters[index]
        }

        var hasNumber: Bool {
            var copy = self
            return copy.number() != nil
        }

        /// Arc flags are single digits that may be written without separators.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < characters.count, characters[index] == "0" || characters[index] == "1" else { return nil }
            defer { index += 1 }
            return characters[index] == "1"
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            var text = ""
            var seenDot = false
            var seenExponent = false
            if index < characters.count, characters[index] == "-" || characters[index] == "+" {
                text.append(characters[index])
                index += 1
            }
            while index < characters.count {
                let c = characters[index]
                if c.isASCII && c.isNumber {
                    text.append(c)
                } else if c == "." && !seenDot && !seenExponent {
                    seenDot = true
                    text.append(c)
                } else if (c == "e" || c == "E") && !seenExponent && !text.isEmpty {
                    seenExponent = true
                    text.append(c)
                    if index + 1 < characters.count, characters[index + 1] == "-" || characters[index + 1] == "+" {
                        index += 1
                        text.append(characters[index])
                    }
                } else {
                    break
                }
                index += 1
            }
            return Double(text).map { CGFloat($0) }
        }
    }
}

public final class SVGDocument {
    public let viewBox: CGRect
    private let root: XMLElement
    private var masks: [String: XMLElement] = [:]

    public init?(data: Data) {
        guard let document = try? XMLDocument(data: data), let root = document.rootElement(),
              let box = root.attribute(forName: "viewBox")?.stringValue else { return nil }
        var scanner = SVGPathParser.Scanner(box)
        guard let x = scanner.number(), let y = scanner.number(), let w = scanner.number(), let h = scanner.number(),
              w > 0, h > 0 else { return nil }
        viewBox = CGRect(x: x, y: y, width: w, height: h)
        self.root = root
        for case let element as XMLElement in (try? document.nodes(forXPath: "//*[local-name()='mask']")) ?? [] {
            if let id = element.attribute(forName: "id")?.stringValue { masks[id] = element }
        }
    }

    private struct Style {
        var fill = "#000000"
        var stroke = "none"
        var strokeWidth: CGFloat = 1
        var lineCap = CGLineCap.butt
        var lineJoin = CGLineJoin.miter
        var dash: [CGFloat] = []
        var evenOdd = false
    }

    /// Draws into a context whose y axis points down, filling `rect` while keeping the aspect ratio.
    public func draw(in context: CGContext, rect: CGRect, color: CGColor) {
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        context.saveGState()
        context.translateBy(x: rect.midX - viewBox.width * scale / 2, y: rect.midY - viewBox.height * scale / 2)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -viewBox.minX, y: -viewBox.minY)
        draw(children: root, in: context, color: color, style: style(root, Style()))
        context.restoreGState()
    }

    private func style(_ element: XMLElement, _ inherited: Style) -> Style {
        var s = inherited
        func value(_ name: String) -> String? { element.attribute(forName: name)?.stringValue }
        if let v = value("fill") { s.fill = v }
        if let v = value("stroke") { s.stroke = v }
        if let v = value("stroke-width"), let n = Double(v) { s.strokeWidth = n }
        if let v = value("stroke-linecap") { s.lineCap = v == "round" ? .round : v == "square" ? .square : .butt }
        if let v = value("stroke-linejoin") { s.lineJoin = v == "round" ? .round : v == "bevel" ? .bevel : .miter }
        if let v = value("stroke-dasharray") {
            var scanner = SVGPathParser.Scanner(v)
            var dash: [CGFloat] = []
            while let n = scanner.number() { dash.append(n) }
            s.dash = dash
        }
        if let v = value("fill-rule") { s.evenOdd = v == "evenodd" }
        return s
    }

    private func paint(_ text: String, current: CGColor) -> CGColor? {
        if text == "none" { return nil }
        if text == "currentColor" { return current }
        var hex = text.dropFirst()
        if hex.count == 3 { hex = Substring(hex.map { "\($0)\($0)" }.joined()) }
        guard text.hasPrefix("#"), hex.count == 6, let value = UInt32(hex, radix: 16) else { return current }
        return CGColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func transform(_ text: String) -> CGAffineTransform {
        var result = CGAffineTransform.identity
        for part in text.split(separator: ")") {
            let pieces = part.split(separator: "(")
            guard pieces.count == 2 else { continue }
            var scanner = SVGPathParser.Scanner(String(pieces[1]))
            var n: [CGFloat] = []
            while let value = scanner.number() { n.append(value) }
            var step = CGAffineTransform.identity
            switch pieces[0].trimmingCharacters(in: CharacterSet(charactersIn: " ,")) {
            case "translate" where !n.isEmpty:
                step = CGAffineTransform(translationX: n[0], y: n.count > 1 ? n[1] : 0)
            case "scale" where !n.isEmpty:
                step = CGAffineTransform(scaleX: n[0], y: n.count > 1 ? n[1] : n[0])
            case "rotate" where !n.isEmpty:
                let cx = n.count > 2 ? n[1] : 0, cy = n.count > 2 ? n[2] : 0
                step = CGAffineTransform(translationX: cx, y: cy).rotated(by: n[0] * .pi / 180).translatedBy(x: -cx, y: -cy)
            case "matrix" where n.count == 6:
                step = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
            default:
                break
            }
            result = step.concatenating(result)
        }
        return result
    }

    private func draw(children element: XMLElement, in context: CGContext, color: CGColor, style inherited: Style) {
        for case let child as XMLElement in element.children ?? [] {
            let name = child.localName ?? child.name ?? ""
            if name == "defs" || name == "mask" { continue }
            func value(_ attribute: String) -> String? { child.attribute(forName: attribute)?.stringValue }
            func number(_ attribute: String) -> CGFloat? { value(attribute).flatMap { Double($0) }.map { CGFloat($0) } }
            let s = style(child, inherited)

            context.saveGState()
            if let text = value("transform") { context.concatenate(Self.transform(text)) }
            if let reference = value("mask") { applyMask(reference, to: context) }
            let opacity = number("opacity") ?? 1
            if opacity < 1 {
                context.setAlpha(opacity)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }

            var path: CGPath?
            switch name {
            case "g":
                draw(children: child, in: context, color: color, style: s)
            case "path":
                path = value("d").map(SVGPathParser.parse)
            case "rect":
                let rect = CGRect(x: number("x") ?? 0, y: number("y") ?? 0,
                                  width: number("width") ?? 0, height: number("height") ?? 0)
                let rx = min(number("rx") ?? number("ry") ?? 0, rect.width / 2)
                let ry = min(number("ry") ?? number("rx") ?? 0, rect.height / 2)
                path = rx > 0 && ry > 0
                    ? CGPath(roundedRect: rect, cornerWidth: rx, cornerHeight: ry, transform: nil)
                    : CGPath(rect: rect, transform: nil)
            case "circle", "ellipse":
                let rx = number("r") ?? number("rx") ?? 0
                let ry = number("r") ?? number("ry") ?? 0
                path = CGPath(ellipseIn: CGRect(x: (number("cx") ?? 0) - rx, y: (number("cy") ?? 0) - ry,
                                                width: rx * 2, height: ry * 2), transform: nil)
            default:
                break
            }

            if let path {
                if let fill = paint(s.fill, current: color) {
                    context.addPath(path)
                    context.setFillColor(fill)
                    context.fillPath(using: s.evenOdd ? .evenOdd : .winding)
                }
                if let stroke = paint(s.stroke, current: color), s.strokeWidth > 0 {
                    context.addPath(path)
                    context.setStrokeColor(stroke)
                    context.setLineWidth(s.strokeWidth)
                    context.setLineCap(s.lineCap)
                    context.setLineJoin(s.lineJoin)
                    context.setLineDash(phase: 0, lengths: s.dash)
                    context.strokePath()
                }
            }

            if opacity < 1 { context.endTransparencyLayer() }
            context.restoreGState()
        }
    }

    /// Renders the mask as a grayscale picture of the view box and clips to it: white shows, black hides.
    private func applyMask(_ reference: String, to context: CGContext) {
        let id = reference.replacingOccurrences(of: "url(#", with: "").replacingOccurrences(of: ")", with: "")
        guard let mask = masks[id] else { return }
        let device = context.userSpaceToDeviceSpaceTransform
        let pixelsPerUnit = max(4, min(32, hypot(device.a, device.b).rounded(.up) * 2))
        let width = Int(viewBox.width * pixelsPerUnit), height = Int(viewBox.height * pixelsPerUnit)
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        bitmap.scaleBy(x: pixelsPerUnit, y: pixelsPerUnit)
        bitmap.translateBy(x: -viewBox.minX, y: -viewBox.minY)
        draw(children: mask, in: bitmap, color: CGColor(gray: 1, alpha: 1), style: style(mask, Style()))
        guard let image = bitmap.makeImage() else { return }
        // The bitmap was drawn without flipping, so the clip places its rows where the shapes are.
        context.clip(to: viewBox, mask: image)
    }
}
