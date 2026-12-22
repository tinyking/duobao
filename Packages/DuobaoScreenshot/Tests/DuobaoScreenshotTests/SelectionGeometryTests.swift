import CoreGraphics
import Testing
@testable import DuobaoScreenshot

@Suite("SelectionGeometry Tests")
struct SelectionGeometryTests {
    @Test("Converts between global AppKit coordinates and local SwiftUI coordinates across secondary monitor")
    func globalLocalRoundTrip() {
        // 副屏位于主屏右侧：(1440, 0, 1920, 1080)
        let secondaryFrame = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let local = CGRect(x: 100, y: 200, width: 400, height: 300)

        let global = SelectionGeometry.toGlobalRect(local, in: secondaryFrame)
        #expect(global == CGRect(x: 1540, y: 580, width: 400, height: 300))

        let roundTripped = SelectionGeometry.toLocalRect(global, in: secondaryFrame)
        #expect(roundTripped == local)
    }

    @Test("Moves selection box smoothly from primary monitor onto secondary monitor")
    func movesAcrossMonitors() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let secondary = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let union = primary.union(secondary)

        let initial = CGRect(x: 200, y: 300, width: 400, height: 250)
        let moved = SelectionGeometry.movedRect(
            initialGlobalRect: initial,
            deltaX: 1500,
            deltaY: 50,
            unionScreenBounds: union
        )
        #expect(moved == CGRect(x: 1700, y: 350, width: 400, height: 250))
        #expect(secondary.contains(CGPoint(x: moved.midX, y: moved.midY)))
    }

    @Test("Resizes selection box via corners and edges while enforcing minimum size")
    func resizesHandlesWithClamping() {
        let initial = CGRect(x: 100, y: 100, width: 200, height: 150)

        // 向右拉宽 50，向上拉高 40（AppKit y 向上增大）
        let expanded = SelectionGeometry.resizedRect(
            initialGlobalRect: initial,
            handle: .topRight,
            deltaX: 50,
            deltaY: 40
        )
        #expect(expanded == CGRect(x: 100, y: 100, width: 250, height: 190))

        // 左边向右过度拖动，宽度被钳制到 minimumSide (20)
        let clamped = SelectionGeometry.resizedRect(
            initialGlobalRect: initial,
            handle: .left,
            deltaX: 500,
            deltaY: 0
        )
        #expect(clamped.width == SelectionGeometry.minimumSide)
        #expect(clamped.maxX == 300)
    }
}
