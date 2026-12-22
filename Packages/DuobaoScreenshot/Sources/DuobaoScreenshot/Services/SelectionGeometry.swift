import CoreGraphics
import Foundation

/// 选区 8 方向调整控制点
public enum ResizeHandle: CaseIterable, Identifiable, Sendable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    public var id: String { "\(self)" }
}

/// 全局屏幕坐标（AppKit 左下角原点）与局部视图坐标（SwiftUI 左上角原点）之间的选区几何计算
public enum SelectionGeometry {
    public static let minimumSide: CGFloat = 20

    /// 全局 AppKit 坐标 -> 某块屏幕的 SwiftUI 局部坐标
    public static func toLocalRect(_ globalRect: CGRect, in screenFrame: CGRect) -> CGRect {
        CGRect(
            x: globalRect.minX - screenFrame.minX,
            y: screenFrame.maxY - globalRect.maxY,
            width: globalRect.width,
            height: globalRect.height
        )
    }

    /// 某块屏幕的 SwiftUI 局部坐标 -> 全局 AppKit 坐标
    public static func toGlobalRect(_ localRect: CGRect, in screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + localRect.minX,
            y: screenFrame.maxY - localRect.maxY,
            width: localRect.width,
            height: localRect.height
        )
    }

    /// 按全局 AppKit 位移向量平移选区（天然支持跨显示器拖动）
    public static func movedRect(
        initialGlobalRect: CGRect,
        deltaX: CGFloat,
        deltaY: CGFloat,
        unionScreenBounds: CGRect
    ) -> CGRect {
        var next = initialGlobalRect.offsetBy(dx: deltaX, dy: deltaY)
        if !unionScreenBounds.isEmpty {
            let maxX = unionScreenBounds.maxX - next.width
            let maxY = unionScreenBounds.maxY - next.height
            next.origin.x = min(max(unionScreenBounds.minX, next.origin.x), max(unionScreenBounds.minX, maxX))
            next.origin.y = min(max(unionScreenBounds.minY, next.origin.y), max(unionScreenBounds.minY, maxY))
        }
        return next
    }

    /// 按指定控制点与全局 AppKit 位移向量调整选区边框
    /// 注意：AppKit 坐标系中 y 向上增大，因此 top 对应 maxY，bottom 对应 minY
    public static func resizedRect(
        initialGlobalRect: CGRect,
        handle: ResizeHandle,
        deltaX: CGFloat,
        deltaY: CGFloat,
        minimumSide: CGFloat = SelectionGeometry.minimumSide
    ) -> CGRect {
        var minX = initialGlobalRect.minX
        var maxX = initialGlobalRect.maxX
        var minY = initialGlobalRect.minY
        var maxY = initialGlobalRect.maxY

        switch handle {
        case .left, .topLeft, .bottomLeft:
            minX = min(initialGlobalRect.minX + deltaX, maxX - minimumSide)
        default:
            break
        }

        switch handle {
        case .right, .topRight, .bottomRight:
            maxX = max(initialGlobalRect.maxX + deltaX, minX + minimumSide)
        default:
            break
        }

        switch handle {
        case .top, .topLeft, .topRight:
            maxY = max(initialGlobalRect.maxY + deltaY, minY + minimumSide)
        default:
            break
        }

        switch handle {
        case .bottom, .bottomLeft, .bottomRight:
            minY = min(initialGlobalRect.minY + deltaY, maxY - minimumSide)
        default:
            break
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 返回局部坐标系下各控制点的中心位置
    public static func handlePoint(_ handle: ResizeHandle, in localRect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: localRect.minX, y: localRect.minY)
        case .top: return CGPoint(x: localRect.midX, y: localRect.minY)
        case .topRight: return CGPoint(x: localRect.maxX, y: localRect.minY)
        case .right: return CGPoint(x: localRect.maxX, y: localRect.midY)
        case .bottomRight: return CGPoint(x: localRect.maxX, y: localRect.maxY)
        case .bottom: return CGPoint(x: localRect.midX, y: localRect.maxY)
        case .bottomLeft: return CGPoint(x: localRect.minX, y: localRect.maxY)
        case .left: return CGPoint(x: localRect.minX, y: localRect.midY)
        }
    }

    /// 命中检测：优先检测 8 个控制点，其次检测 4 条边框
    public static func hitTestHandle(at point: CGPoint, in localRect: CGRect, tolerance: CGFloat = 10) -> ResizeHandle? {
        for handle in ResizeHandle.allCases {
            let center = handlePoint(handle, in: localRect)
            if hypot(point.x - center.x, point.y - center.y) <= tolerance {
                return handle
            }
        }

        let nearLeft = abs(point.x - localRect.minX) <= tolerance && point.y >= localRect.minY && point.y <= localRect.maxY
        let nearRight = abs(point.x - localRect.maxX) <= tolerance && point.y >= localRect.minY && point.y <= localRect.maxY
        let nearTop = abs(point.y - localRect.minY) <= tolerance && point.x >= localRect.minX && point.x <= localRect.maxX
        let nearBottom = abs(point.y - localRect.maxY) <= tolerance && point.x >= localRect.minX && point.x <= localRect.maxX

        if nearTop && nearLeft { return .topLeft }
        if nearTop && nearRight { return .topRight }
        if nearBottom && nearLeft { return .bottomLeft }
        if nearBottom && nearRight { return .bottomRight }
        if nearTop { return .top }
        if nearBottom { return .bottom }
        if nearLeft { return .left }
        if nearRight { return .right }
        return nil
    }
}
