// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import CoreGraphics
import Foundation
import Testing
@testable import SnipshotCore

/// A 200 by 120 point screen at two pixels per point, painted by a function of the pixel.
private func screen(_ color: (Int, Int) -> UInt32 = { _, _ in 0xFFFF_FFFF }) -> DisplayShot {
    let width = 400, height = 240
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let data = context.data!.bindMemory(to: UInt32.self, capacity: width * height)
    for y in 0..<height { for x in 0..<width { data[y * width + x] = color(x, y) } }
    return DisplayShot(displayID: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 120), scale: 2, image: context.makeImage()!)
}

/// Reads pixels from the top left.
private struct Pixels {
    let width: Int, height: Int
    var values: [UInt32]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var values = [UInt32](repeating: 0, count: width * height)
        values.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        self.values = values
    }

    /// At a point of the screen, which has two pixels per point.
    func at(_ x: Double, _ y: Double) -> UInt32 { values[Int(y * 2) * width + Int(x * 2)] }
    func red(_ x: Double, _ y: Double) -> Int { Int(at(x, y) >> 16 & 255) }
    func green(_ x: Double, _ y: Double) -> Int { Int(at(x, y) >> 8 & 255) }
}

private func renderer(_ shot: DisplayShot) -> ShapeRenderer { ShapeRenderer(backdrop: DisplayBackdrop([shot])) }

private func render(_ shapes: [Annotation], on shot: DisplayShot = screen()) -> Pixels {
    let whole = shot.frame
    return Pixels(renderer(shot).compose(shot.image, of: whole, with: shapes)!)
}

private func shape(_ tool: AnnotationTool, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double,
                   _ change: (inout ShapeStyle) -> Void = { _ in }) -> Annotation {
    var style = AnnotationOptions().style(for: tool)
    change(&style)
    return Annotation(tool: tool, start: CGPoint(x: x1, y: y1), end: CGPoint(x: x2, y: y2), unit: 0.5, style: style)
}

private let red: UInt32 = 0xFFF2_3C3C, white: UInt32 = 0xFFFF_FFFF

@Suite struct ShapeDrawingTests {
    @Test func rectangleIsOutlinedWhereItWasDrawn() {
        let result = render([shape(.rectangle, 20, 10, 120, 60) { $0.cornerRadius = 0 }])
        // The four pixel line lies inside the rectangle.
        for (x, y) in [(70.0, 10.5), (70, 59.0), (20.5, 30), (119.0, 30)] { #expect(result.at(x, y) == red, "\(x), \(y)") }
        for (x, y) in [(70.0, 35.0), (70, 9), (70, 61), (19, 30), (121, 30), (70, 100)] { #expect(result.at(x, y) == white, "\(x), \(y)") }
    }

    @Test func fillsAndEllipses() {
        let result = render([shape(.ellipse, 20, 10, 120, 90) { $0.fillColor = ShapeColor(0xFF00_FF00) }])
        #expect(result.at(70, 50) == 0xFF00_FF00)
        #expect(result.at(22, 12) == white)
    }

    @Test func shadowFallsBelowAndRight() {
        let result = render([shape(.rectangle, 40, 30, 100, 70) {
            $0.cornerRadius = 0
            $0.shadow = true
            $0.shadowColor = ShapeColor(0xFF00_0000)
            $0.shadowBlur = 0
            $0.shadowOffsetX = 20
            $0.shadowOffsetY = 20
        }])
        // Offsets are ten points at this scale.
        #expect(result.red(70, 79) < 100, "below")
        #expect(result.red(109, 50) < 100, "right")
        #expect(result.at(70, 25) == white && result.at(35, 50) == white, "not above or left")
    }

    @Test(arguments: ArrowStyle.allCases) func arrowsReachTheirEnds(_ style: ArrowStyle) {
        let arrow = shape(.arrow, 20, 60, 160, 60) {
            $0.arrowStyle = style
            $0.strokeWidth = 8
        }
        let result = render([arrow])
        #expect(result.red(150, 60) > 150 && result.green(150, 60) < 100, "near the tip")
        // Every head is wider than the line somewhere behind the tip.
        let spread = stride(from: 130.0, to: 160, by: 0.5).contains { result.green($0, 52.5) < 100 }
        #expect(spread, "head")
        let tail = stride(from: 20.0, to: 50, by: 0.5).contains { result.green($0, 52.5) < 100 }
        #expect(tail == (style == .double), "only double arrows have a head at the start")
    }

    @Test func bentLinesPassThroughTheirBend() {
        var line = shape(.line, 20, 60, 180, 60)
        line.curve = CGPoint(x: 100, y: 20)
        let result = render([line])
        #expect(result.at(100, 20) == red)
        #expect(result.at(100, 60) == white)
        #expect(ShapeGeometry.hit(line, at: CGPoint(x: 100, y: 21), tolerance: 2))
        #expect(!ShapeGeometry.hit(line, at: CGPoint(x: 100, y: 60), tolerance: 2))
    }

    @Test func dashedLinesHaveGaps() {
        let result = render([shape(.line, 10, 60, 190, 60) { $0.borderStyle = .dash }])
        let row = (20..<360).map { result.values[120 * 400 + $0] }
        #expect(row.contains(red) && row.contains(white))
    }

    @Test func textIsDrawnUprightInsideItsBox() {
        var text = shape(.text, 10, 10, 10, 10) {
            $0.textColor = ShapeColor(0xFF00_0000)
            $0.strokeWidth = 0
        }
        // A letter whose top is heavier than its bottom.
        text.text = "T"
        let size = ShapeGeometry.textSize(text)
        text.end = CGPoint(x: 10 + size.width, y: 10 + size.height)
        let result = render([text])
        var rows: [Int] = []
        for y in 0..<240 {
            rows.append((0..<400).filter { result.values[y * 400 + $0] >> 16 & 255 < 100 }.count)
        }
        let inked = rows.indices.filter { rows[$0] > 0 }
        #expect(!inked.isEmpty)
        let first = inked.first!, last = inked.last!
        #expect(Double(first) >= 20 && Double(last) <= 20 + size.height * 2, "\(first)...\(last)")
        #expect(rows[first + 2] > rows[last - 2] * 2, "the bar of the T is on top")
    }

    @Test func stepsShowTheirNumberOnACircle() {
        var step = shape(.step, 100, 60, 100, 60)
        step.number = 7
        let radius = ShapeGeometry.stepRadius(step)
        #expect(radius >= 10)
        let result = render([step])
        #expect(result.at(100 - radius + 3, 60) == red)
        let light = stride(from: 94.0, to: 106, by: 0.5).contains { x in
            stride(from: 54.0, to: 66, by: 0.5).contains { result.green(x, $0) > 200 }
        }
        #expect(light, "the number is drawn")
        #expect(StepType.uppercaseLetter.format(28) == "AB" && StepType.lowercaseRoman.format(14) == "xiv"
                && StepType.numeric.format(3) == "3")
    }

    @Test func balloonsAndTheirTails() {
        var balloon = shape(.speechBalloon, 20, 10, 120, 60)
        balloon.text = "Hi"
        let result = render([balloon])
        #expect(result.at(25, 35) == red)
        #expect(ShapeGeometry.balloonTail(balloon) != nil)
        #expect(result.at(70, 66) == red, "the tail hangs below")
        balloon.tail = CGPoint(x: 70, y: 30)
        #expect(ShapeGeometry.balloonTail(balloon) == nil, "a tail inside the balloon is not drawn")
    }

    /// Black on the left of x = 200 pixels, white on the right.
    private var halves: DisplayShot { screen { x, _ in x < 200 ? 0xFF00_0000 : 0xFFFF_FFFF } }

    @Test func blurMixesWhatIsUnderneathAndOnlyThere() {
        let result = render([shape(.blur, 60, 20, 140, 100)], on: halves)
        #expect((60...200).contains(result.red(100, 60)), "\(result.red(100, 60))")
        #expect(result.at(100, 10) == 0xFFFF_FFFF && result.at(99, 10) == 0xFF00_0000)
    }

    @Test func pixelateMakesSquares() {
        // A gradient across: pixelated, runs of twenty pixels share a value.
        let shot = screen { x, _ in 0xFF00_0000 | UInt32(x / 2) << 16 }
        let result = render([shape(.pixelate, 20, 20, 180, 100)], on: shot)
        let row = (40..<360).map { result.values[120 * 400 + $0] }
        #expect(Set(row).count <= 18, "\(Set(row).count)")
        #expect(abs(result.red(40, 60) - 40) < 15)
    }

    @Test func highlightTintsLightAndKeepsDark() {
        let result = render([shape(.highlight, 60, 20, 140, 100)], on: halves)
        #expect(result.at(120, 60) == 0xFFFF_FF00)
        #expect(result.at(80, 60) == 0xFF00_0000)
        #expect(result.at(150, 60) == 0xFFFF_FFFF)
    }

    @Test func magnifyEnlargesTheMiddle() {
        // A black square 20 pixels wide at the center of the shape.
        let shot = screen { x, y in abs(x - 200) < 10 && abs(y - 120) < 10 ? 0xFF00_0000 : 0xFFFF_FFFF }
        let result = render([shape(.magnify, 70, 30, 130, 90)], on: shot)
        #expect(result.red(108, 60) < 80, "twice as wide")
        #expect(result.red(118, 60) > 200)
    }

    @Test func spotlightsDarkenEverythingElseOnce() {
        let result = render([shape(.spotlight, 10, 10, 60, 60), shape(.spotlight, 40, 40, 100, 100)])
        #expect(result.at(20, 20) == 0xFFFF_FFFF && result.at(90, 90) == 0xFFFF_FFFF && result.at(50, 50) == 0xFFFF_FFFF)
        // Thirty per cent black.
        #expect(abs(result.red(150, 60) - 178) <= 3, "\(result.red(150, 60))")
        #expect(result.red(150, 60) == result.red(20, 90))
    }

    @Test func smartEraserStretchesMatchingEdges() {
        // Horizontal stripes: left and right edges match, so the stripes carry across a black box.
        let shot = screen { x, y in
            if (150..<250).contains(x) && (80..<160).contains(y) { return 0xFF00_0000 }
            return y / 10 % 2 == 0 ? 0xFFFF_0000 : 0xFF00_00FF
        }
        let renderer = renderer(shot)
        var eraser = shape(.smartEraser, 70, 35, 130, 85)
        eraser.eraser = renderer.eraserFill(for: eraser.frame, start: eraser.start, unit: 0.5)
        guard case .rows = eraser.eraser else { return #expect(Bool(false), "\(String(describing: eraser.eraser))") }
        let result = render([eraser], on: shot)
        #expect(result.at(100, 42) == 0xFFFF_0000 && result.at(100, 47) == 0xFF00_00FF)
        // On a flat background it fills with one color.
        let flat = ShapeRenderer(backdrop: DisplayBackdrop([screen()]))
        #expect(flat.eraserFill(for: .zero, start: CGPoint(x: 5, y: 5), unit: 0.5) == .solid(ShapeColor(0xFFFF_FFFF)))
    }

    @Test func croppedPicturesKeepShapesInPlace() {
        let shot = screen()
        let area = CGRect(x: 40, y: 20, width: 100, height: 60)
        let image = Compositor.crop(area, from: [shot])!
        let result = Pixels(renderer(shot).compose(image, of: area, with: [shape(.rectangle, 50, 30, 90, 60) { $0.cornerRadius = 0 }])!)
        #expect(result.width == 200 && result.height == 120)
        #expect(result.at(30, 10.5) == red && result.at(30, 25) == white && result.at(5, 5) == white)
    }
}

@Suite struct AnnotationEditorTests {
    private func editor() -> AnnotationEditor { AnnotationEditor(options: AnnotationOptions(), renderer: renderer(screen())) }

    private func drag(_ editor: AnnotationEditor, _ from: (Double, Double), _ to: (Double, Double), keys: EditorKeys = EditorKeys()) {
        editor.pointerDown(CGPoint(x: from.0, y: from.1), unit: 0.5, keys: keys)
        editor.pointerDragged(CGPoint(x: to.0, y: to.1), keys: keys)
        editor.pointerUp()
    }

    @Test func drawingSelectingMovingAndResizing() {
        let editor = editor()
        editor.select(tool: .rectangle)
        drag(editor, (10, 10), (60, 40))
        #expect(editor.annotations.count == 1 && editor.selected != nil)
        #expect(editor.selected?.frame == CGRect(x: 10, y: 10, width: 50, height: 30))
        // Pressing on a shape of the tool's kind moves it.
        drag(editor, (30, 10), (40, 30))
        #expect(editor.annotations.count == 1 && editor.selected?.frame == CGRect(x: 20, y: 30, width: 50, height: 30))
        // Its corner resizes it.
        drag(editor, (70, 60), (90, 80))
        #expect(editor.selected?.frame == CGRect(x: 20, y: 30, width: 70, height: 50))
        // Another tool draws over it instead.
        editor.select(tool: .ellipse)
        drag(editor, (30, 30), (50, 50))
        #expect(editor.annotations.count == 2)
        // With Command the same tool does too.
        drag(editor, (40, 40), (80, 80), keys: EditorKeys(command: true))
        #expect(editor.annotations.count == 3)
    }

    @Test func strayClicksDrawNothingAndShiftKeepsShapes() {
        let editor = editor()
        editor.select(tool: .rectangle)
        drag(editor, (10, 10), (11, 11))
        #expect(editor.annotations.isEmpty && !editor.canUndo)
        drag(editor, (10, 10), (50, 30), keys: EditorKeys(shift: true))
        #expect(editor.selected?.frame == CGRect(x: 10, y: 10, width: 40, height: 40))
        editor.select(tool: .line)
        drag(editor, (100, 100), (150, 104), keys: EditorKeys(shift: true))
        #expect(abs(editor.selected!.end.y - 100) < 0.001)
        editor.select(tool: .arrow)
        // A flat arrow is long enough.
        drag(editor, (20, 90), (80, 90))
        #expect(editor.annotations.count == 3)
    }

    @Test func undoAndRedo() {
        let editor = editor()
        editor.select(tool: .rectangle)
        drag(editor, (10, 10), (60, 40))
        drag(editor, (100, 50), (150, 90))
        editor.change { $0.strokeWidth = 10 }
        editor.change { $0.strokeWidth = 14 }
        #expect(editor.selected?.style.strokeWidth == 14 && editor.options.thickness == 14)
        // Both changes of width go back at once, then one shape at a time.
        editor.undo()
        #expect(editor.annotations.count == 2 && editor.annotations[1].style.strokeWidth == 4)
        editor.undo()
        #expect(editor.annotations.count == 1)
        editor.undo()
        #expect(editor.annotations.isEmpty && !editor.canUndo)
        editor.redo()
        editor.redo()
        editor.redo()
        #expect(editor.annotations.count == 2 && editor.annotations[1].style.strokeWidth == 14 && !editor.canRedo)
    }

    @Test func stepsCountUpAndReuseDeletedNumbers() {
        let editor = editor()
        editor.select(tool: .step)
        for x in [20.0, 60, 100] {
            editor.pointerDown(CGPoint(x: x, y: 50), unit: 0.5)
            editor.pointerUp()
        }
        #expect(editor.annotations.map(\.number) == [1, 2, 3] && editor.nextNumber == 4)
        editor.deleteSelected()
        #expect(editor.nextNumber == 3)
        editor.setFirstNumber(25)
        #expect(editor.firstNumber == 10 && editor.nextNumber == 10)
    }

    @Test func textIsKeptOnlyWhenTyped() {
        let editor = editor()
        editor.select(tool: .text)
        guard case .editText(let empty)? = editor.pointerDown(CGPoint(x: 20, y: 20), unit: 0.5) else {
            return #expect(Bool(false))
        }
        editor.setText(empty, "  ")
        #expect(editor.annotations.isEmpty && !editor.canUndo)
        guard case .editText(let id)? = editor.pointerDown(CGPoint(x: 20, y: 20), unit: 0.5) else { return #expect(Bool(false)) }
        editor.setText(id, "Hello")
        #expect(editor.annotations.first?.text == "Hello" && editor.annotations[0].frame.width > 20)
        #expect(editor.annotations[0].frame.origin == CGPoint(x: 20, y: 20))
        // A double click edits it again.
        let middle = CGPoint(x: editor.annotations[0].frame.midX, y: editor.annotations[0].frame.midY)
        #expect(editor.pointerDown(middle, unit: 0.5, clicks: 2) == .editText(id))
        editor.undo()
        #expect(editor.annotations.isEmpty)
    }

    @Test func balloonsAskForTextAndCanFollowIt() {
        let editor = editor()
        editor.select(tool: .speechBalloon)
        editor.change { $0.autoSize = true }
        editor.pointerDown(CGPoint(x: 10, y: 10), unit: 0.5)
        editor.pointerDragged(CGPoint(x: 150, y: 90))
        guard case .editText(let id)? = editor.pointerUp() else { return #expect(Bool(false)) }
        editor.setText(id, "A")
        #expect(editor.annotations[0].frame.width < 80, "\(editor.annotations[0].frame)")
    }

    @Test func rightClickDeletesAndEscapeGivesUp() {
        let editor = editor()
        editor.select(tool: .rectangle)
        drag(editor, (10, 10), (60, 40))
        #expect(!editor.delete(at: CGPoint(x: 150, y: 100), unit: 0.5))
        #expect(editor.delete(at: CGPoint(x: 30, y: 20), unit: 0.5) && editor.annotations.isEmpty)
        editor.pointerDown(CGPoint(x: 10, y: 10), unit: 0.5)
        editor.pointerDragged(CGPoint(x: 100, y: 90))
        #expect(editor.visible.count == 1)
        #expect(editor.cancel() && editor.visible.isEmpty && !editor.cancel())
        editor.pointerUp()
        #expect(editor.annotations.isEmpty)
    }

    @Test func highlightsGoUnderOtherShapes() {
        let editor = editor()
        editor.select(tool: .rectangle)
        drag(editor, (10, 10), (60, 40))
        editor.select(tool: .highlight)
        drag(editor, (0, 0), (100, 80))
        #expect(editor.annotations.map(\.tool) == [.highlight, .rectangle])
    }

    @Test func cloneCopiesTheScreenAndPicturesCanBeReplaced() {
        let editor = editor()
        editor.select(tool: .clone)
        editor.pointerDown(CGPoint(x: 10, y: 10), unit: 0.5)
        editor.pointerDragged(CGPoint(x: 50, y: 40))
        #expect(editor.cloneArea == CGRect(x: 10, y: 10, width: 40, height: 30))
        editor.pointerUp()
        #expect(editor.cloneArea == nil && editor.annotations.first?.picture?.image.width == 80)
        let id = editor.annotations[0].id
        editor.insert(picture: screen().image, size: CGSize(width: 20, height: 10), at: .zero, unit: 0.5, replacing: id)
        #expect(editor.annotations.count == 1 && editor.annotations[0].frame.size == CGSize(width: 10, height: 5))
        editor.insert(emoji: "🎉", at: CGPoint(x: 100, y: 60), unit: 0.5)
        #expect(editor.annotations.count == 2 && editor.annotations[1].frame.width == 64 && editor.options.lastEmoji == "🎉")
    }

    @Test func settingsAreRememberedByKindOfTool() throws {
        let editor = editor()
        editor.select(tool: .arrow)
        editor.change {
            $0.strokeColor = ShapeColor(0xFF12_3456)
            $0.arrowStyle = .line
        }
        editor.select(tool: .rectangle)
        #expect(editor.style.strokeColor.argb == 0xFF12_3456)
        editor.select(tool: .text)
        #expect(editor.style.strokeColor == .primary && editor.style.strokeWidth == 8 && editor.style.fontSize == 48)
        editor.select(tool: .step)
        #expect(editor.style.fontSize == 30 && editor.style.fillColor == .primary)
        editor.select(tool: .pixelate)
        #expect(editor.style.strength == 20)
        let saved = try JSONEncoder().encode(editor.options)
        let loaded = try JSONDecoder().decode(AnnotationOptions.self, from: saved)
        #expect(loaded == editor.options && loaded.arrowStyle == .line && loaded.lastTool == .pixelate)
        for tool in AnnotationTool.allCases {
            var options = AnnotationOptions()
            let style = options.style(for: tool)
            options.remember(style, for: tool)
            #expect(options.style(for: tool) == style, "\(tool)")
        }
    }
}
