import AppKit
import CoreGraphics
import Foundation
import Observation

/// 滚动截图采集会话：周期性抓取选区并后台无缝拼接，支持手动滚动与自动滚动两种模式
@MainActor
@Observable
public final class ScrollingCaptureSession {
    public private(set) var stitchedImage: CGImage?
    public private(set) var frameCount: Int = 0
    public private(set) var isCapturing: Bool = false
    public private(set) var isAutoScrolling: Bool = false
    public private(set) var statusMessage: String = "准备就绪"
    public private(set) var errorMessage: String?

    public var pixelWidth: Int { stitchedImage?.width ?? 0 }
    public var pixelHeight: Int { stitchedImage?.height ?? 0 }

    private let captureService: ScreenCaptureService
    private let stitcher: ImageStitcher
    private var captureRegion: CGRect = .zero
    private var captureTask: Task<Void, Never>?
    private var unchangedStreak: Int = 0

    public init(
        captureService: ScreenCaptureService = ScreenCaptureService(),
        stitcher: ImageStitcher = ImageStitcher()
    ) {
        self.captureService = captureService
        self.stitcher = stitcher
    }

    public func start(region: CGRect) {
        stop()
        self.captureRegion = region
        self.stitchedImage = nil
        self.frameCount = 0
        self.unchangedStreak = 0
        self.errorMessage = nil
        self.isCapturing = true
        self.isAutoScrolling = false
        self.statusMessage = "正在捕获首帧…"

        captureTask = Task { [weak self] in
            await self?.runCaptureLoop()
        }
    }

    public func toggleAutoScroll() {
        guard isCapturing else { return }
        isAutoScrolling.toggle()
        unchangedStreak = 0
        statusMessage = isAutoScrolling
            ? "自动向下滚动拼接中（触底自动停止）…"
            : "手动滚动模式：请缓慢向下滚动目标区域"
    }

    public func stop() {
        captureTask?.cancel()
        captureTask = nil
        isCapturing = false
        isAutoScrolling = false
    }

    private func runCaptureLoop() async {
        do {
            let firstFrame = try await captureService.captureRegion(captureRegion)
            guard !Task.isCancelled else { return }
            self.stitchedImage = firstFrame
            self.frameCount = 1
            self.statusMessage = "手动滚动模式：请缓慢向下滚动目标区域，或点击「自动滚动」"
        } catch {
            self.errorMessage = error.localizedDescription
            self.statusMessage = "捕获失败"
            self.isCapturing = false
            return
        }

        while !Task.isCancelled, isCapturing {
            if isAutoScrolling {
                sendDownwardScrollEvent(in: captureRegion)
                try? await Task.sleep(for: .milliseconds(320))
            } else {
                try? await Task.sleep(for: .milliseconds(180))
            }

            guard !Task.isCancelled, isCapturing, let currentBase = stitchedImage else { break }

            do {
                let nextFrame = try await captureService.captureRegion(captureRegion)
                guard !Task.isCancelled else { break }

                let stitcher = self.stitcher
                let result = await Task.detached(priority: .userInitiated) {
                    stitcher.stitch(base: currentBase, nextFrame: nextFrame)
                }.value

                guard !Task.isCancelled else { break }

                switch result {
                case .stitched(let merged, let appendedHeight):
                    self.stitchedImage = merged
                    self.frameCount += 1
                    self.unchangedStreak = 0
                    self.statusMessage = "已拼接 \(frameCount) 帧（+\(appendedHeight) px）"

                case .unchanged:
                    if isAutoScrolling {
                        unchangedStreak += 1
                        if unchangedStreak >= 3 {
                            isAutoScrolling = false
                            statusMessage = "已到达页面底部，共拼接 \(frameCount) 帧"
                        }
                    }

                case .noOverlapFound:
                    self.statusMessage = "滚动过快，未找到重叠区，请稍微回滚或放慢速度"
                }
            } catch {
                self.errorMessage = error.localizedDescription
                self.statusMessage = "捕获异常：\(error.localizedDescription)"
                break
            }
        }
    }

    /// 向选区中心发送一次向下滚动事件（将 AppKit 左下角坐标转换为 Quartz 左上角坐标）
    private func sendDownwardScrollEvent(in appKitRect: CGRect) {
        let primaryScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first
        guard let primaryHeight = primaryScreen?.frame.height else { return }
        let centerAppKit = CGPoint(x: appKitRect.midX, y: appKitRect.midY)
        let centerQuartz = CGPoint(x: centerAppKit.x, y: primaryHeight - centerAppKit.y)

        if let moveEvent = CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: centerQuartz,
            mouseButton: .left
        ) {
            moveEvent.post(tap: .cghidEventTap)
        }

        if let scrollEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: -160,
            wheel2: 0,
            wheel3: 0
        ) {
            scrollEvent.location = centerQuartz
            scrollEvent.post(tap: .cghidEventTap)
        }
    }
}
