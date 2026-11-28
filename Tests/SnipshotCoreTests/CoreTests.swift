// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SnipshotCore

private func solid(_ width: Int, _ height: Int, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

/// RGBA of the pixel at (x, y), counted from the top left.
private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return bytes
}

private func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sharex-tests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

@Suite struct GeometryTests {
    let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    @Test func cornerToCornerIsTheWholeScreen() {
        let rect = CaptureGeometry.selectionRect(from: .zero, to: CGPoint(x: 1919, y: 1079), bounds: screen, scale: 1)
        #expect(rect == screen)
    }

    @Test func directionDoesNotMatter() {
        let a = CaptureGeometry.selectionRect(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 50, y: 80), bounds: screen, scale: 1)
        let b = CaptureGeometry.selectionRect(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 10, y: 20), bounds: screen, scale: 1)
        #expect(a == b)
        #expect(a == CGRect(x: 10, y: 20, width: 41, height: 61))
    }

    @Test func pointsOutsideAreClamped() {
        let rect = CaptureGeometry.selectionRect(from: CGPoint(x: -50, y: -50), to: CGPoint(x: 5000, y: 5000), bounds: screen, scale: 1)
        #expect(rect == screen)
    }

    @Test func retinaSelectionLandsOnPixels() {
        let rect = CaptureGeometry.selectionRect(from: CGPoint(x: 10.5, y: 10), to: CGPoint(x: 20, y: 30.5), bounds: screen, scale: 2)
        #expect(rect == CGRect(x: 10.5, y: 10, width: 10, height: 21))
    }

    @Test func squareConstraintStaysInside() {
        let rect = CaptureGeometry.selectionRect(from: CGPoint(x: 100, y: 1000), to: CGPoint(x: 600, y: 1010), bounds: screen,
                                                 scale: 1, square: true)
        #expect(rect.width == rect.height)
        #expect(rect.height == 80)
        #expect(screen.contains(rect))
    }

    @Test func negativeDisplayOrigins() {
        let bounds = CGRect(x: -1280, y: -100, width: 3200, height: 1180)
        let rect = CaptureGeometry.selectionRect(from: CGPoint(x: -1280, y: -100), to: CGPoint(x: -1181, y: -51), bounds: bounds, scale: 1)
        #expect(rect == CGRect(x: -1280, y: -100, width: 100, height: 50))
    }

    @Test func moveIsClamped() {
        let moved = CaptureGeometry.move(CGRect(x: 10, y: 10, width: 100, height: 100), by: CGPoint(x: -500, y: 5000), within: screen)
        #expect(moved == CGRect(x: 0, y: 980, width: 100, height: 100))
    }
}

@Suite struct SelectorTests {
    let screens = [ScreenArea(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2),
                   ScreenArea(frame: CGRect(x: 1000, y: 0, width: 800, height: 600), scale: 1)]
    let front = CGRect(x: 100, y: 100, width: 200, height: 200)
    let back = CGRect(x: 150, y: 150, width: 400, height: 400)

    func selector() -> RegionSelector { RegionSelector(screens: screens, windows: [front, back]) }

    @Test func hoverPicksTheFrontWindow() {
        var s = selector()
        s.move(to: CGPoint(x: 200, y: 200))
        #expect(s.hover == front)
        s.move(to: CGPoint(x: 400, y: 400))
        #expect(s.hover == back)
        s.move(to: CGPoint(x: 900, y: 700))
        #expect(s.hover == nil)
    }

    @Test func clickTakesTheWindow() {
        var s = selector()
        s.mouseDown(at: CGPoint(x: 200, y: 200))
        s.mouseDragged(to: CGPoint(x: 201, y: 200))
        #expect(s.mouseUp(at: CGPoint(x: 201, y: 200)) == .capture(front))
    }

    @Test func dragTakesTheRectangle() {
        var s = selector()
        s.mouseDown(at: CGPoint(x: 200, y: 200))
        s.mouseDragged(to: CGPoint(x: 249.5, y: 259.5))
        #expect(s.mouseUp(at: CGPoint(x: 249.5, y: 259.5)) == .capture(CGRect(x: 200, y: 200, width: 50, height: 60)))
    }

    @Test func clickOnNothingDoesNothing() {
        var s = selector()
        s.mouseDown(at: CGPoint(x: 900, y: 700))
        #expect(s.mouseUp(at: CGPoint(x: 900, y: 700)) == .none)
    }

    @Test func tooSmallADragIsDropped() {
        var s = selector()
        s.mouseDown(at: CGPoint(x: 900, y: 700))
        s.mouseDragged(to: CGPoint(x: 950, y: 750))
        s.mouseDragged(to: CGPoint(x: 900.5, y: 700.5))
        #expect(s.mouseUp(at: CGPoint(x: 900.5, y: 700.5)) == .none)
        #expect(s.selection == nil)
    }

    @Test func rightClickDropsTheSelectionThenCancels() {
        var s = selector()
        s.mouseDown(at: CGPoint(x: 600, y: 600))
        s.mouseDragged(to: CGPoint(x: 700, y: 700))
        #expect(s.rightClick() == .none)
        #expect(s.selection == nil)
        #expect(s.mouseUp(at: CGPoint(x: 700, y: 700)) == .none)
        #expect(s.rightClick() == .cancel)
    }

    @Test func controlDragMovesTheSelection() {
        var s = selector()
        s.mouseDown(at: CGPoint(x: 600, y: 600))
        s.mouseDragged(to: CGPoint(x: 649.5, y: 649.5))
        s.mouseDragged(to: CGPoint(x: 659.5, y: 669.5), moving: true)
        #expect(s.selection?.bounds == CGRect(x: 610, y: 620, width: 50, height: 50))
        s.mouseDragged(to: CGPoint(x: 669.5, y: 679.5))
        #expect(s.selection?.bounds == CGRect(x: 610, y: 620, width: 60, height: 60))
    }

    @Test func monitorAndFullscreenKeys() {
        var s = selector()
        s.move(to: CGPoint(x: 1200, y: 100))
        #expect(s.activeMonitor() == .capture(screens[1].frame))
        #expect(s.fullscreen() == .capture(CGRect(x: 0, y: 0, width: 1800, height: 800)))
    }
}

@Suite struct CompositorTests {
    let left = DisplayShot(displayID: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 2, image: solid(200, 200, 1, 0, 0))
    let right = DisplayShot(displayID: 2, frame: CGRect(x: 100, y: 0, width: 80, height: 60), scale: 1, image: solid(80, 60, 0, 0, 1))

    @Test func singleDisplayCropKeepsPixels() {
        let image = Compositor.crop(CGRect(x: 10, y: 20, width: 30.5, height: 40), from: [left, right])!
        #expect(image.width == 61 && image.height == 80)
    }

    @Test func spanningCropPlacesBothDisplays() {
        let image = Compositor.crop(CGRect(x: 50, y: 0, width: 100, height: 100), from: [left, right])!
        #expect(image.width == 200 && image.height == 200)
        #expect(pixel(image, 10, 10) == [255, 0, 0, 255])
        #expect(pixel(image, 150, 10) == [0, 0, 255, 255])
        // Below the shorter right display nothing was captured.
        #expect(pixel(image, 150, 180)[3] == 0)
        #expect(pixel(image, 10, 180) == [255, 0, 0, 255])
    }

    @Test func outsideEveryDisplayIsNil() {
        #expect(Compositor.crop(CGRect(x: 500, y: 500, width: 10, height: 10), from: [left, right]) == nil)
    }
}

@Suite struct SelectionTests {
    let ids = (0..<6).map { _ in UUID() }

    @Test func clickToggleAndRange() {
        var s = Selection()
        s.click(1, ids: ids, toggle: false, extend: false)
        s.click(3, ids: ids, toggle: false, extend: true)
        #expect(s.ids == [ids[1], ids[2], ids[3]])
        s.click(2, ids: ids, toggle: true, extend: false)
        #expect(s.ids == [ids[1], ids[3]])
        s.click(5, ids: ids, toggle: false, extend: false)
        #expect(s.ids == [ids[5]])
    }

    @Test func keyboardMovement() {
        var s = Selection()
        #expect(s.move(by: 1, ids: ids, extend: false) == 0)
        #expect(s.move(by: 1, ids: ids, extend: true) == 1)
        #expect(s.move(by: 1, ids: ids, extend: true) == 2)
        #expect(s.ids == [ids[0], ids[1], ids[2]])
        #expect(s.move(by: 100, ids: ids, extend: false) == 5)
        s.prune([ids[0]])
        #expect(s.isEmpty)
    }
}

@Suite struct SVGTests {
    @Test func pathCommands() {
        #expect(SVGPathParser.parse("M3 15v3.5A2.5 2.5 0 0 0 5.5 21h13").boundingBoxOfPath.integral
                == CGRect(x: 3, y: 15, width: 16, height: 6))
        #expect(SVGPathParser.parse("M12 16V3.5M7.5 8 12 3.5 16.5 8").boundingBoxOfPath
                == CGRect(x: 7.5, y: 3.5, width: 9, height: 12.5))
        // A full circle written as two relative arcs with run together flags.
        let circle = SVGPathParser.parse("M2 12a10 10 0 1020 0a10 10 0 10-20 0z").boundingBoxOfPath
        #expect(abs(circle.width - 20) < 0.01 && abs(circle.height - 20) < 0.01)
    }

    @Test func maskCutsAGap() {
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none">
              <defs><mask id="gap"><rect width="24" height="24" fill="#fff"/><rect x="12" y="12" width="12" height="12" fill="#000"/></mask></defs>
              <g mask="url(#gap)"><rect width="24" height="24" fill="currentColor"/></g>
            </svg>
            """
        let document = SVGDocument(data: Data(svg.utf8))!
        let context = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 192,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: 48)
        context.scaleBy(x: 1, y: -1)
        document.draw(in: context, rect: CGRect(x: 0, y: 0, width: 48, height: 48), color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        let image = context.makeImage()!
        #expect(pixel(image, 6, 6)[3] == 255)
        #expect(pixel(image, 40, 6)[3] == 255)
        #expect(pixel(image, 6, 40)[3] == 255)
        #expect(pixel(image, 40, 40)[3] == 0)
    }
}
