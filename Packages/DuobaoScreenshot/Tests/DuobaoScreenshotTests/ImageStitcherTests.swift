import CoreGraphics
import Testing
@testable import DuobaoScreenshot

@Suite("ImageStitcher Tests")
struct ImageStitcherTests {
    /// 生成一张带有唯一样式行纹的合成长图，再从中按滚动偏移截取模拟帧
    private func makeSyntheticPage(width: Int, height: Int) -> CGImage {
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 255, count: bytesPerRow * height)

        for y in 0..<height {
            // 每 16 像素一个不同颜色块 + 渐变纹理，确保纵向任意窗口都具有独特特征
            let block = y / 16
            let r = UInt8((block * 53 + y * 3) % 256)
            let g = UInt8((block * 97 + (y % 31) * 7) % 256)
            let b = UInt8((block * 131 + y) % 256)

            for x in 0..<width {
                let idx = y * bytesPerRow + x * 4
                let stripe = UInt8((x * 5 + y * 2) % 60)
                buffer[idx] = r &+ stripe
                buffer[idx + 1] = g
                buffer[idx + 2] = b
                buffer[idx + 3] = 255
            }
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

    @Test("Stitches two overlapping frames accurately")
    func stitchesTwoFrames() throws {
        let page = makeSyntheticPage(width: 240, height: 600)
        let frame1 = try #require(page.cropping(to: CGRect(x: 0, y: 0, width: 240, height: 300)))
        let frame2 = try #require(page.cropping(to: CGRect(x: 0, y: 120, width: 240, height: 300)))

        let stitcher = ImageStitcher()
        let result = stitcher.stitch(base: frame1, nextFrame: frame2)

        switch result {
        case .stitched(let image, let appendedHeight):
            #expect(appendedHeight == 120)
            #expect(image.width == 240)
            #expect(image.height == 420)
        default:
            Issue.record("Expected .stitched result, got \(result)")
        }
    }

    @Test("Detects unchanged frame without duplicating height")
    func detectsUnchangedFrame() throws {
        let page = makeSyntheticPage(width: 200, height: 300)
        let stitcher = ImageStitcher()
        let result = stitcher.stitch(base: page, nextFrame: page)

        switch result {
        case .unchanged:
            break
        default:
            Issue.record("Expected .unchanged result, got \(result)")
        }
    }

    @Test("Stitches three consecutive scrolling frames into exact page height")
    func stitchesMultipleFrames() throws {
        let page = makeSyntheticPage(width: 240, height: 660)
        let frame1 = try #require(page.cropping(to: CGRect(x: 0, y: 0, width: 240, height: 300)))
        let frame2 = try #require(page.cropping(to: CGRect(x: 0, y: 180, width: 240, height: 300)))
        let frame3 = try #require(page.cropping(to: CGRect(x: 0, y: 360, width: 240, height: 300)))

        let stitcher = ImageStitcher()

        guard case .stitched(let step1, let delta1) = stitcher.stitch(base: frame1, nextFrame: frame2) else {
            Issue.record("Step 1 failed to stitch")
            return
        }
        #expect(delta1 == 180)
        #expect(step1.height == 480)

        guard case .stitched(let step2, let delta2) = stitcher.stitch(base: step1, nextFrame: frame3) else {
            Issue.record("Step 2 failed to stitch")
            return
        }
        #expect(delta2 == 180)
        #expect(step2.height == 660)
    }
}
