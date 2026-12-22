import CoreGraphics
import Testing
@testable import DuobaoScreenshot

@Suite("AnnotationRenderer Tests")
struct AnnotationRendererTests {
    private func makeSolidImage(width: Int, height: Int) -> CGImage {
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 240, count: bytesPerRow * height)
        for i in stride(from: 3, to: buffer.count, by: 4) {
            buffer[i] = 255
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!
        return context.makeImage()!
    }

    @Test("AnnotationCanvasState supports undo, redo, and incrementing step numbers")
    @MainActor
    func canvasStateUndoRedoAndSteps() {
        let state = AnnotationCanvasState()
        #expect(state.nextStepNumber == 1)
        #expect(!state.canUndo)
        #expect(!state.canRedo)

        state.append(.stepNumber(center: CGPoint(x: 20, y: 20), number: state.nextStepNumber, color: .red))
        state.append(.stepNumber(center: CGPoint(x: 60, y: 20), number: state.nextStepNumber, color: .blue))
        #expect(state.annotations.count == 2)
        #expect(state.nextStepNumber == 3)

        state.undo()
        #expect(state.annotations.count == 1)
        #expect(state.canRedo)
        #expect(state.nextStepNumber == 2)

        state.redo()
        #expect(state.annotations.count == 2)
        #expect(!state.canRedo)
        #expect(state.nextStepNumber == 3)
    }

    @Test("AnnotationRenderer renders all 7 annotation types preserving image dimensions")
    func rendersAllAnnotationTypes() {
        let base = makeSolidImage(width: 400, height: 300)
        let annotations: [AnnotationElement] = [
            .mosaic(rect: CGRect(x: 10, y: 10, width: 60, height: 40), blockSize: 10),
            .rectangle(rect: CGRect(x: 20, y: 20, width: 80, height: 50), color: .red, lineWidth: 3),
            .ellipse(rect: CGRect(x: 110, y: 20, width: 70, height: 50), color: .green, lineWidth: 3),
            .arrow(start: CGPoint(x: 20, y: 100), end: CGPoint(x: 160, y: 120), color: .blue, lineWidth: 4),
            .brush(points: [CGPoint(x: 10, y: 130), CGPoint(x: 40, y: 140), CGPoint(x: 70, y: 125)], color: .orange, lineWidth: 3),
            .text(origin: CGPoint(x: 80, y: 80), content: "重点", color: .red, fontSize: 18),
            .stepNumber(center: CGPoint(x: 150, y: 40), number: 1, color: .red)
        ]

        let rendered = AnnotationRenderer.render(
            baseImage: base,
            selectionSizeInPoints: CGSize(width: 200, height: 150),
            annotations: annotations
        )
        #expect(rendered.width == 400)
        #expect(rendered.height == 300)
    }
}
