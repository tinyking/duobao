import AppKit
import CoreGraphics
import Foundation
import Observation
import SwiftUI

/// 标注颜色预设
public enum AnnotationColor: String, CaseIterable, Identifiable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue
    case white

    public var id: String { rawValue }

    public var swiftUIColor: Color {
        switch self {
        case .red: return Color(red: 0.96, green: 0.26, blue: 0.21)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.0)
        case .yellow: return Color(red: 1.0, green: 0.80, blue: 0.0)
        case .green: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .blue: return Color(red: 0.0, green: 0.48, blue: 1.0)
        case .white: return .white
        }
    }

    public var nsColor: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 0.96, green: 0.26, blue: 0.21, alpha: 1)
        case .orange: return NSColor(srgbRed: 1.0, green: 0.58, blue: 0.0, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1.0, green: 0.80, blue: 0.0, alpha: 1)
        case .green: return NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1)
        case .white: return NSColor.white
        }
    }
}

/// 单个标注元素（坐标均为选区局部点坐标，左上角为原点）
public enum AnnotationElement: Identifiable, Sendable {
    case rectangle(id: UUID = UUID(), rect: CGRect, color: AnnotationColor, lineWidth: CGFloat)
    case ellipse(id: UUID = UUID(), rect: CGRect, color: AnnotationColor, lineWidth: CGFloat)
    case arrow(id: UUID = UUID(), start: CGPoint, end: CGPoint, color: AnnotationColor, lineWidth: CGFloat)
    case brush(id: UUID = UUID(), points: [CGPoint], color: AnnotationColor, lineWidth: CGFloat)
    case text(id: UUID = UUID(), origin: CGPoint, content: String, color: AnnotationColor, fontSize: CGFloat)
    case mosaic(id: UUID = UUID(), rect: CGRect, blockSize: Int)
    case stepNumber(id: UUID = UUID(), center: CGPoint, number: Int, color: AnnotationColor)

    public var id: UUID {
        switch self {
        case .rectangle(let id, _, _, _),
             .ellipse(let id, _, _, _),
             .arrow(let id, _, _, _, _),
             .brush(let id, _, _, _),
             .text(let id, _, _, _, _),
             .mosaic(let id, _, _),
             .stepNumber(let id, _, _, _):
            return id
        }
    }
}

/// 截图标注画布状态（支持撤销/重做与序号自增）
@MainActor
@Observable
public final class AnnotationCanvasState {
    public var activeTool: AnnotationTool?
    public var selectedColor: AnnotationColor = .red
    public var lineWidth: CGFloat = 3.0

    public private(set) var annotations: [AnnotationElement] = []
    public private(set) var redoStack: [AnnotationElement] = []

    public init() {}

    public var canUndo: Bool { !annotations.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var nextStepNumber: Int {
        let existingMax = annotations.compactMap { element -> Int? in
            if case .stepNumber(_, _, let n, _) = element { return n }
            return nil
        }.max() ?? 0
        return existingMax + 1
    }

    public func append(_ element: AnnotationElement) {
        annotations.append(element)
        redoStack.removeAll()
    }

    public func undo() {
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
    }

    public func redo() {
        guard let restored = redoStack.popLast() else { return }
        annotations.append(restored)
    }

    public func clear() {
        annotations.removeAll()
        redoStack.removeAll()
    }
}

/// 将选区内的全部标注（含马赛克像素化、矢量图形、文字、序号）合成到目标 CGImage
public enum AnnotationRenderer {
    public static func render(
        baseImage: CGImage,
        selectionSizeInPoints: CGSize,
        annotations: [AnnotationElement]
    ) -> CGImage {
        guard !annotations.isEmpty,
              selectionSizeInPoints.width > 0,
              selectionSizeInPoints.height > 0 else {
            return baseImage
        }

        let pixelWidth = baseImage.width
        let pixelHeight = baseImage.height
        let scaleX = CGFloat(pixelWidth) / selectionSizeInPoints.width
        let scaleY = CGFloat(pixelHeight) / selectionSizeInPoints.height
        let scale = (scaleX + scaleY) / 2.0

        let bytesPerRow = pixelWidth * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * pixelHeight)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        guard let context = CGContext(
            data: &buffer,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return baseImage
        }

        // 绘制底图（CGContext 默认左下角为原点）
        context.draw(baseImage, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        // 第一遍：先对底层像素执行马赛克打码（直接操作 RGBA 缓冲区，左上角原点）
        for element in annotations {
            if case .mosaic(_, let rect, let blockSize) = element {
                applyMosaic(
                    buffer: &buffer,
                    imageWidth: pixelWidth,
                    imageHeight: pixelHeight,
                    rectInPoints: rect,
                    scaleX: scaleX,
                    scaleY: scaleY,
                    blockSize: max(6, Int(CGFloat(blockSize) * scale))
                )
            }
        }

        // 翻转坐标系为左上角原点，便于与 SwiftUI 点坐标完全一致地绘制矢量标注与文字
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scaleX, y: -scaleY)

        for element in annotations {
            switch element {
            case .rectangle(_, let rect, let color, let lineWidth):
                context.setStrokeColor(color.nsColor.cgColor)
                context.setLineWidth(lineWidth)
                context.stroke(rect)

            case .ellipse(_, let rect, let color, let lineWidth):
                context.setStrokeColor(color.nsColor.cgColor)
                context.setLineWidth(lineWidth)
                context.strokeEllipse(in: rect)

            case .arrow(_, let start, let end, let color, let lineWidth):
                drawArrow(in: context, from: start, to: end, color: color.nsColor.cgColor, lineWidth: lineWidth)

            case .brush(_, let points, let color, let lineWidth):
                guard points.count >= 2 else { continue }
                context.setStrokeColor(color.nsColor.cgColor)
                context.setLineWidth(lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.beginPath()
                context.move(to: points[0])
                for pt in points.dropFirst() {
                    context.addLine(to: pt)
                }
                context.strokePath()

            case .text(_, let origin, let content, let color, let fontSize):
                drawText(in: context, content: content, at: origin, color: color.nsColor, fontSize: fontSize)

            case .mosaic:
                break // 已在第一遍处理

            case .stepNumber(_, let center, let number, let color):
                drawStepBadge(in: context, center: center, number: number, color: color.nsColor)
            }
        }

        context.restoreGState()
        return context.makeImage() ?? baseImage
    }

    private static func applyMosaic(
        buffer: inout [UInt8],
        imageWidth: Int,
        imageHeight: Int,
        rectInPoints: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat,
        blockSize: Int
    ) {
        let minX = max(0, Int((rectInPoints.minX * scaleX).rounded(.down)))
        let minY = max(0, Int((rectInPoints.minY * scaleY).rounded(.down)))
        let maxX = min(imageWidth, Int((rectInPoints.maxX * scaleX).rounded(.up)))
        let maxY = min(imageHeight, Int((rectInPoints.maxY * scaleY).rounded(.up)))
        guard minX < maxX, minY < maxY else { return }

        let bytesPerRow = imageWidth * 4
        var y = minY
        while y < maxY {
            let blockEndY = min(maxY, y + blockSize)
            var x = minX
            while x < maxX {
                let blockEndX = min(maxX, x + blockSize)

                var sumR = 0
                var sumG = 0
                var sumB = 0
                var count = 0

                for py in y..<blockEndY {
                    let rowOffset = py * bytesPerRow
                    for px in x..<blockEndX {
                        let idx = rowOffset + px * 4
                        sumR += Int(buffer[idx])
                        sumG += Int(buffer[idx + 1])
                        sumB += Int(buffer[idx + 2])
                        count += 1
                    }
                }

                if count > 0 {
                    let avgR = UInt8(sumR / count)
                    let avgG = UInt8(sumG / count)
                    let avgB = UInt8(sumB / count)

                    for py in y..<blockEndY {
                        let rowOffset = py * bytesPerRow
                        for px in x..<blockEndX {
                            let idx = rowOffset + px * 4
                            buffer[idx] = avgR
                            buffer[idx + 1] = avgG
                            buffer[idx + 2] = avgB
                        }
                    }
                }
                x += blockSize
            }
            y += blockSize
        }
    }

    private static func drawArrow(
        in context: CGContext,
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2 else { return }

        let angle = atan2(dy, dx)
        let headLength = max(14, lineWidth * 4.2)
        let headAngle: CGFloat = .pi / 6.5

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * headLength * 0.72,
            y: end.y - sin(angle) * headLength * 0.72
        )

        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.beginPath()
        context.move(to: start)
        context.addLine(to: shaftEnd)
        context.strokePath()

        let wing1 = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let wing2 = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )

        context.setFillColor(color)
        context.beginPath()
        context.move(to: end)
        context.addLine(to: wing1)
        context.addLine(to: wing2)
        context.closePath()
        context.fillPath()
    }

    private static func drawText(
        in context: CGContext,
        content: String,
        at origin: CGPoint,
        color: NSColor,
        fontSize: CGFloat
    ) {
        guard !content.isEmpty else { return }
        let nsContext = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color,
            .shadow: shadow
        ]
        (content as NSString).draw(at: origin, withAttributes: attributes)

        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawStepBadge(
        in context: CGContext,
        center: CGPoint,
        number: Int,
        color: NSColor
    ) {
        let radius: CGFloat = 13
        let circleRect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        context.setFillColor(color.cgColor)
        context.fillEllipse(in: circleRect)

        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1.5)
        context.strokeEllipse(in: circleRect)

        let nsContext = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext

        let label = "\(number)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attributes)
        let textOrigin = CGPoint(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2
        )
        label.draw(at: textOrigin, withAttributes: attributes)

        NSGraphicsContext.restoreGraphicsState()
    }
}
