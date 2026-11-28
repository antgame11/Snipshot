// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import CoreGraphics
import Foundation
import Testing
@testable import SnipshotCore

private let screens = [ScreenArea(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2)]
private let window = CGRect(x: 100, y: 100, width: 200, height: 200)

private func selector(_ shape: RegionShape = .rectangle, quick: Bool = true, multi: Bool = false) -> RegionSelector {
    RegionSelector(screens: screens, windows: [window], shape: shape, quickCapture: quick, multiRegion: multi)
}

private func drag(_ s: inout RegionSelector, _ points: [(Double, Double)], square: Bool = false) -> RegionSelector.Outcome {
    let all = points.map { CGPoint(x: $0.0, y: $0.1) }
    let first = s.mouseDown(at: all[0])
    if first != .none { return first }
    for point in all.dropFirst() { s.mouseDragged(to: point, square: square) }
    return s.mouseUp(at: all[all.count - 1])
}

private func taken(_ outcome: RegionSelector.Outcome) -> [CaptureRegion] {
    if case .take(let regions) = outcome { return regions }
    return []
}

@Suite struct RegionShapeTests {
    @Test func ellipsesAndFreehandContainTheirInsideOnly() {
        let ellipse = CaptureRegion(.ellipse, CGRect(x: 0, y: 0, width: 100, height: 50))
        #expect(ellipse.contains(CGPoint(x: 50, y: 25)))
        #expect(!ellipse.contains(CGPoint(x: 3, y: 3)))
        let triangle = CaptureRegion(freehand: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 0, y: 100)])
        #expect(triangle.bounds == CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(triangle.contains(CGPoint(x: 20, y: 20)))
        #expect(!triangle.contains(CGPoint(x: 80, y: 80)))
        #expect(triangle.offset(dx: 10, dy: 0).contains(CGPoint(x: 90, y: 5)))
    }

    @Test func ellipseAndFreehandAreDrawnAndTaken() {
        var s = selector(.ellipse)
        let ellipse = taken(drag(&s, [(400, 400), (499.5, 459.5)]))
        #expect(ellipse == [CaptureRegion(.ellipse, CGRect(x: 400, y: 400, width: 100, height: 60))])

        var f = selector(.freehand)
        f.move(to: CGPoint(x: 150, y: 150))
        // A freehand region does not pick up windows.
        #expect(f.hover == nil)
        let outline = taken(drag(&f, [(400, 400), (500, 400), (450, 480)]))
        #expect(outline.first?.shape == .freehand && outline.first?.points.count == 3)
        #expect(outline.first?.bounds == CGRect(x: 400, y: 400, width: 100, height: 80))
    }

    @Test func shiftDrawsTheLastFreehandStretchStraight() {
        var f = selector(.freehand, quick: false)
        f.mouseDown(at: CGPoint(x: 400, y: 400))
        f.mouseDragged(to: CGPoint(x: 420, y: 400))
        f.mouseDragged(to: CGPoint(x: 430, y: 410), square: true)
        f.mouseDragged(to: CGPoint(x: 450, y: 480), square: true)
        #expect(f.selection?.points == [CGPoint(x: 400, y: 400), CGPoint(x: 420, y: 400), CGPoint(x: 430, y: 410),
                                       CGPoint(x: 450, y: 480)].enumerated().filter { $0.offset != 2 }.map(\.element))
    }

    @Test func aFreehandOutlineOfTwoPointsIsDropped() {
        var f = selector(.freehand)
        #expect(drag(&f, [(400, 400), (500, 500)]) == .none)
        #expect(f.selection == nil)
    }

    @Test func clickingAWindowWithTheEllipseToolTakesAnEllipse() {
        var s = selector(.ellipse)
        #expect(taken(drag(&s, [(150, 150)])) == [CaptureRegion(.ellipse, window)])
    }

    @Test func changingShapeGivesUpARegionBeingDrawn() {
        var s = selector(quick: false)
        s.mouseDown(at: CGPoint(x: 400, y: 400))
        s.mouseDragged(to: CGPoint(x: 500, y: 500))
        s.setShape(.ellipse)
        #expect(s.selection == nil)
        _ = drag(&s, [(400, 400), (500, 500)])
        s.setShape(.rectangle)
        #expect(s.selection?.shape == .ellipse)
    }

    @Test func withoutQuickCaptureTheRegionWaitsAndCanBeResized() {
        var s = selector(quick: false)
        #expect(drag(&s, [(400, 400), (499.5, 499.5)]) == .none)
        #expect(s.canResize)
        #expect(s.handle(at: CGPoint(x: 500, y: 450)) == .right)
        _ = drag(&s, [(500, 450), (560, 470)])
        #expect(s.selection?.bounds == CGRect(x: 400, y: 400, width: 160, height: 100))
        // Dragged past the other side it turns over.
        _ = drag(&s, [(400, 450), (600, 450)])
        #expect(s.selection?.bounds == CGRect(x: 560, y: 400, width: 40, height: 100))
        // Inside it moves.
        _ = drag(&s, [(580, 450), (590, 460)])
        #expect(s.selection?.bounds == CGRect(x: 570, y: 410, width: 40, height: 100))
        #expect(taken(s.confirm()).map(\.bounds) == [CGRect(x: 570, y: 410, width: 40, height: 100)])
    }

    @Test func doubleClickTakes() {
        var s = selector(quick: false)
        _ = drag(&s, [(400, 400), (499.5, 499.5)])
        #expect(taken(s.mouseDown(at: CGPoint(x: 450, y: 450), clicks: 2)).count == 1)
    }

    @Test func returnWithNothingChosenTakesTheWindow() {
        var s = selector()
        s.move(to: CGPoint(x: 150, y: 150))
        #expect(taken(s.confirm()) == [CaptureRegion(.rectangle, window)])
        var empty = selector()
        empty.move(to: CGPoint(x: 900, y: 700))
        #expect(empty.confirm() == .none)
    }

    @Test func severalRegionsAreAddedThenTakenTogether() {
        var s = selector(multi: true)
        #expect(!s.quickCapture)
        #expect(drag(&s, [(400, 400), (449.5, 449.5)]) == .none)
        #expect(drag(&s, [(600, 600), (649.5, 649.5)]) == .none)
        #expect(s.regions.count == 1 && s.selectedRegions.count == 2)
        // The window under the pointer can be added as well.
        #expect(drag(&s, [(150, 150)]) == .none)
        #expect(s.regions.count == 2 && s.selection?.bounds == window)
        // Pressing an added region picks it up again.
        _ = drag(&s, [(420, 420), (430, 420)])
        #expect(s.selection?.bounds == CGRect(x: 410, y: 400, width: 50, height: 50))
        #expect(s.regions.count == 2)
        #expect(taken(s.confirm()).count == 3)
        // Delete drops the selection first, then the last added.
        s.deleteRegion()
        #expect(s.selection == nil && s.regions.count == 2)
        s.deleteRegion()
        #expect(s.regions.count == 1)
    }

    @Test func rightClickRemovesTheRegionUnderThePointer() {
        var s = selector(multi: true)
        _ = drag(&s, [(400, 400), (449.5, 449.5)])
        _ = drag(&s, [(600, 600), (649.5, 649.5)])
        s.move(to: CGPoint(x: 420, y: 420))
        #expect(s.rightClick() == .none)
        #expect(s.regions.isEmpty && s.selection != nil)
        s.move(to: CGPoint(x: 900, y: 100))
        #expect(s.rightClick() == .cancel)
    }

    @Test func boundsCoverEveryRegionOnWholePixels() {
        let regions = [CaptureRegion(.rectangle, CGRect(x: 10, y: 10, width: 20, height: 20)),
                       CaptureRegion(freehand: [CGPoint(x: 50.2, y: 40.1), CGPoint(x: 80.7, y: 40.1), CGPoint(x: 60, y: 90.4)])]
        #expect(CaptureRegion.bounds(of: regions, scale: 2) == CGRect(x: 10, y: 10, width: 71, height: 80.5))
    }

    @Test func masksLeaveOnlyTheShapes() {
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let image = context.makeImage()!
        let rect = CGRect(x: 100, y: 200, width: 100, height: 50)
        let plain = CaptureRegion(.rectangle, rect)
        #expect(CaptureRegion.mask(image, of: rect, to: [plain]) === image)

        func alpha(_ picture: CGImage, _ x: Int, _ y: Int) -> UInt8 {
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes { buffer in
                let one = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                one.draw(picture.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return bytes[3]
        }
        let ellipse = CaptureRegion.mask(image, of: rect, to: [CaptureRegion(.ellipse, rect)])!
        #expect(alpha(ellipse, 100, 50) == 255 && alpha(ellipse, 2, 2) == 0)
        // Two areas, one in the top left and one in the bottom right.
        let two = CaptureRegion.mask(image, of: rect, to: [
            CaptureRegion(.rectangle, CGRect(x: 100, y: 200, width: 30, height: 20)),
            CaptureRegion(.rectangle, CGRect(x: 170, y: 230, width: 30, height: 20))])!
        #expect(alpha(two, 10, 10) == 255 && alpha(two, 190, 90) == 255)
        #expect(alpha(two, 10, 90) == 0 && alpha(two, 190, 10) == 0 && alpha(two, 100, 50) == 0)
    }
}

@Suite struct ToolbarArrangementTests {
    private func ids(_ a: ToolbarArrangement) -> [String] {
        a.slots.map { slot in
            if case .item(let id) = slot { return id }
            return "|"
        }
    }

    @Test func defaultsAreShareXs() {
        let items = ToolbarItem.defaults
        #expect(items.count == 22)
        #expect(items.prefix(4).map(\.id) == ["RegionRectangle", "RegionEllipse", "RegionFreehand", "Select"])
        #expect(items.filter { !$0.isVisible }.map(\.id) == ["RegionEllipse", "RegionFreehand"])
        #expect(items[0].tooltip == "Rectangle region (Tab, NumPad0)")
        #expect(items.first { $0.id == "SpeechBalloon" }?.tooltip == "Speech balloon (O)")
        #expect(ids(ToolbarArrangement(items)).prefix(4) == ["RegionRectangle", "|", "Select", "Rectangle"])
        #expect(ToolbarArrangement(items).problem == nil)
    }

    @Test func shortcutsAreReadAndSpelledTheSameWay() {
        #expect(ToolbarShortcut(parsing: "shift + ctrl+r")?.text == "Ctrl+Shift+R")
        #expect(ToolbarShortcut(parsing: "numpad0")?.text == "NumPad0")
        #expect(ToolbarShortcut(parsing: "Win+Enter")?.text == "Meta+Return")
        #expect(ToolbarShortcut(parsing: "Hyper+R") == nil)
        #expect(ToolbarShortcut(parsing: "Ctrl+") == nil)
        #expect(ToolbarShortcut(parsing: "Ctrl") == nil)
    }

    @Test func itemsMoveHideAndGroup() {
        var a = ToolbarArrangement(ToolbarItem.defaults)
        // A hidden item is shown where it is dropped.
        a.place("RegionEllipse", at: 1)
        #expect(ids(a).prefix(3) == ["RegionRectangle", "RegionEllipse", "|"])
        // Moving right counts the gap the item leaves.
        a.place("RegionRectangle", at: 2)
        #expect(ids(a).prefix(3) == ["RegionEllipse", "RegionRectangle", "|"])
        a.moveLeft("RegionRectangle")
        #expect(ids(a).first == "RegionRectangle")
        a.moveRight("RegionRectangle")
        #expect(ids(a).first == "RegionEllipse")
        a.remove(at: 0)
        #expect(a.item("RegionEllipse")?.isVisible == false)
        #expect(a.hidden.map(\.id) == ["RegionEllipse", "RegionFreehand"])
        #expect(a.items.count == 22)
    }

    @Test func spacersSplitMergeAndResize() {
        var a = ToolbarArrangement(ToolbarItem.defaults)
        let before = a.slots.count
        let next = a.placeSpacer(at: 4, showLine: false)
        #expect(a.slots.count == before + 1 && next != nil)
        #expect(a.item(next!)?.beginGroup == true && a.item(next!)?.showSpacerLine == false)
        a.setSpacerWidth(at: 4, to: 500)
        #expect(a.item(next!)?.spacerWidth == 96)
        // Dropped beside another, the two become one with the wider width and a line.
        a.placeSpacer(at: 4, showLine: true)
        #expect(a.slots.count == before + 1)
        #expect(a.item(next!)?.spacerWidth == 96 && a.item(next!)?.showSpacerLine == true)
        a.remove(at: 4)
        #expect(a.slots.count == before && a.item(next!)?.beginGroup == false)
    }

    @Test func clashingAndBadShortcutsAreReported() {
        var a = ToolbarArrangement(ToolbarItem.defaults)
        a.setHotkey("RegionEllipse", secondary: false, to: "r")
        #expect(a.problem == "Rectangle and Ellipse region use the same hotkey (R).")
        a.setHotkey("RegionEllipse", secondary: false, to: "Ctrl+Nothing")
        #expect(a.problem?.hasPrefix("Invalid hotkey for Ellipse region.") == true)
        a.setHotkey("RegionEllipse", secondary: false, to: "ctrl+e")
        #expect(a.problem == nil)
        #expect(a.options.first { $0.id == "RegionEllipse" }?.hotkey == "Ctrl+E")
    }

    @Test func savedArrangementsComeBackAndGainNewItems() throws {
        var a = ToolbarArrangement(ToolbarItem.defaults)
        a.place("RegionFreehand", at: 0)
        a.placeSpacer(at: 5)
        a.setSpacerWidth(at: 5, to: 12)
        #expect(ToolbarItem.items(a.options) == a.items)
        let missing = a.options.filter { $0.id != "Line" }
        let restored = ToolbarItem.items(missing)
        let ellipse = restored.firstIndex { $0.id == "Ellipse" }!
        #expect(restored[ellipse + 1].id == "Line")

        var settings = RegionOptions()
        settings.toolbarItems = a.options
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONFile.decode(data, default: RegionOptions()) == settings)
        let old = Data(#"{"toolbarItems":[{"id":"Select"}]}"#.utf8)
        #expect(try JSONFile.decode(old, default: RegionOptions()).toolbarItems.first?.isVisible == true)
    }
}
