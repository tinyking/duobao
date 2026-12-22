import CoreGraphics
import Foundation

public enum StitchResult: Sendable {
    /// 成功拼接新增内容，返回合并后的新图与新增像素高度
    case stitched(image: CGImage, appendedHeight: Int)
    /// 画面未发生明显向下滚动（或已到达底部）
    case unchanged
    /// 未能找到可靠的重叠区域（例如滚动跨度超过单屏高度）
    case noOverlapFound
}

/// 高性能纵向图像拼接引擎（用于滚动截图）
public struct ImageStitcher: Sendable {
    /// 允许的最大输出高度（像素），防止超长页面导致内存暴涨
    public let maxOutputHeight: Int
    /// 用于重叠匹配的模板条带高度（像素）
    public let templateBandHeight: Int
    /// 平均像素通道绝对差阈值（0~255），越小越严格
    public let matchTolerance: Double

    public init(
        maxOutputHeight: Int = 20_000,
        templateBandHeight: Int = 48,
        matchTolerance: Double = 10.0
    ) {
        self.maxOutputHeight = maxOutputHeight
        self.templateBandHeight = templateBandHeight
        self.matchTolerance = matchTolerance
    }

    /// 将新捕获的一帧向下拼接到已有长图底部
    public func stitch(base: CGImage, nextFrame: CGImage) -> StitchResult {
        guard base.width == nextFrame.width, base.width > 0, nextFrame.height > 0 else {
            return .noOverlapFound
        }
        guard base.height < maxOutputHeight else {
            return .unchanged
        }

        let width = base.width
        let compareHeight = min(base.height, nextFrame.height)
        let bandHeight = min(templateBandHeight, max(12, compareHeight / 4))
        guard compareHeight > bandHeight + 4 else {
            return .noOverlapFound
        }

        // 仅提取 base 的底部窗口与 nextFrame 全图到 RGBA 缓冲区
        let baseTailHeight = min(base.height, nextFrame.height)
        let baseTailOriginY = base.height - baseTailHeight

        guard let baseTail = extractRGBA(from: base, cropY: baseTailOriginY, cropHeight: baseTailHeight),
              let nextBuf = extractRGBA(from: nextFrame, cropY: 0, cropHeight: nextFrame.height) else {
            return .noOverlapFound
        }

        // 如果两帧几乎完全一致，说明尚未滚动或已触底
        if baseTailHeight == nextFrame.height {
            let fullDiff = meanAbsoluteDifference(
                bufA: baseTail, rowA: 0,
                bufB: nextBuf, rowB: 0,
                width: width,
                rows: nextFrame.height,
                sampleStepX: max(1, width / 64),
                sampleStepY: max(1, nextFrame.height / 32)
            )
            if fullDiff < 2.0 {
                return .unchanged
            }
        }

        // 在 base 底部上方略微留白（避开可能存在的底部悬浮栏），取一条模板带
        let bottomMargin = min(16, max(0, (baseTailHeight - bandHeight) / 8))
        let templateRowInTail = baseTailHeight - bandHeight - bottomMargin
        guard templateRowInTail >= 0 else {
            return .noOverlapFound
        }

        // 在 nextFrame 中搜索与该模板带最匹配的行（向下滚动时，模板带在 nextFrame 中的 y 会更小）
        let maxSearchY = min(nextFrame.height - bandHeight, templateRowInTail)
        guard maxSearchY >= 0 else {
            return .noOverlapFound
        }

        let coarseStepX = max(1, width / 48)
        let coarseStepY = max(1, bandHeight / 12)

        var bestY = -1
        var bestScore = Double.greatestFiniteMagnitude

        // 第一阶段：粗搜索所有可能行
        for candidateY in 0...maxSearchY {
            let score = meanAbsoluteDifference(
                bufA: baseTail, rowA: templateRowInTail,
                bufB: nextBuf, rowB: candidateY,
                width: width,
                rows: bandHeight,
                sampleStepX: coarseStepX,
                sampleStepY: coarseStepY
            )
            if score < bestScore {
                bestScore = score
                bestY = candidateY
            }
        }

        guard bestY >= 0 else {
            return .noOverlapFound
        }

        // 第二阶段：在最优位置附近精细校验
        let fineStart = max(0, bestY - 2)
        let fineEnd = min(maxSearchY, bestY + 2)
        var refinedY = bestY
        var refinedScore = Double.greatestFiniteMagnitude

        for candidateY in fineStart...fineEnd {
            let score = meanAbsoluteDifference(
                bufA: baseTail, rowA: templateRowInTail,
                bufB: nextBuf, rowB: candidateY,
                width: width,
                rows: bandHeight,
                sampleStepX: max(1, width / 128),
                sampleStepY: 2
            )
            if score < refinedScore {
                refinedScore = score
                refinedY = candidateY
            }
        }

        guard refinedScore <= matchTolerance else {
            return .noOverlapFound
        }

        // 计算向下滚动的真实增量像素：
        // baseTail 中 templateRowInTail 对应 nextFrame 中的 refinedY，
        // 因此新画面向下移动了 scrollDelta = templateRowInTail - refinedY
        let scrollDelta = templateRowInTail - refinedY
        guard scrollDelta > 2 else {
            return .unchanged
        }

        // 拼接时：保留 base 到 templateRowInTail + bandHeight 的上部，
        // 下方接上 nextFrame 从 refinedY + bandHeight 到末尾的新内容
        let keepBaseHeight = baseTailOriginY + templateRowInTail + bandHeight
        let nextAppendStartY = refinedY + bandHeight
        let rawAppendHeight = nextFrame.height - nextAppendStartY
        guard rawAppendHeight > 0 else {
            return .unchanged
        }

        let finalHeight = min(maxOutputHeight, keepBaseHeight + rawAppendHeight)
        let actualAppendHeight = finalHeight - keepBaseHeight
        guard actualAppendHeight > 0 else {
            return .unchanged
        }

        guard let stitched = compositeVertical(
            topImage: base,
            keepTopHeight: keepBaseHeight,
            bottomImage: nextFrame,
            bottomCropStartY: nextAppendStartY,
            appendHeight: actualAppendHeight
        ) else {
            return .noOverlapFound
        }

        return .stitched(image: stitched, appendedHeight: scrollDelta)
    }

    // MARK: - Pixel Helpers

    private func extractRGBA(from image: CGImage, cropY: Int, cropHeight: Int) -> [UInt8]? {
        let width = image.width
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * cropHeight)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        guard let cropped = image.cropping(to: CGRect(x: 0, y: cropY, width: width, height: cropHeight)),
              let context = CGContext(
                  data: &buffer,
                  width: width,
                  height: cropHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
              ) else {
            return nil
        }

        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: cropHeight))
        return buffer
    }

    private func meanAbsoluteDifference(
        bufA: [UInt8],
        rowA: Int,
        bufB: [UInt8],
        rowB: Int,
        width: Int,
        rows: Int,
        sampleStepX: Int,
        sampleStepY: Int
    ) -> Double {
        let bytesPerRow = width * 4
        var totalDiff: Int = 0
        var sampleCount: Int = 0

        var r = 0
        while r < rows {
            let offsetA = (rowA + r) * bytesPerRow
            let offsetB = (rowB + r) * bytesPerRow
            var x = 0
            while x < width {
                let idxA = offsetA + x * 4
                let idxB = offsetB + x * 4
                totalDiff += abs(Int(bufA[idxA]) - Int(bufB[idxB]))
                totalDiff += abs(Int(bufA[idxA + 1]) - Int(bufB[idxB + 1]))
                totalDiff += abs(Int(bufA[idxA + 2]) - Int(bufB[idxB + 2]))
                sampleCount += 3
                x += sampleStepX
            }
            r += sampleStepY
        }

        guard sampleCount > 0 else { return Double.greatestFiniteMagnitude }
        return Double(totalDiff) / Double(sampleCount)
    }

    private func compositeVertical(
        topImage: CGImage,
        keepTopHeight: Int,
        bottomImage: CGImage,
        bottomCropStartY: Int,
        appendHeight: Int
    ) -> CGImage? {
        let width = topImage.width
        let totalHeight = keepTopHeight + appendHeight
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        guard let topCropped = topImage.cropping(to: CGRect(x: 0, y: 0, width: width, height: keepTopHeight)),
              let bottomCropped = bottomImage.cropping(to: CGRect(x: 0, y: bottomCropStartY, width: width, height: appendHeight)),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: totalHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
              ) else {
            return nil
        }

        // CGContext 原点在左下角：topCropped 绘制在上方，bottomCropped 绘制在下方
        context.draw(topCropped, in: CGRect(x: 0, y: appendHeight, width: width, height: keepTopHeight))
        context.draw(bottomCropped, in: CGRect(x: 0, y: 0, width: width, height: appendHeight))
        return context.makeImage()
    }
}
