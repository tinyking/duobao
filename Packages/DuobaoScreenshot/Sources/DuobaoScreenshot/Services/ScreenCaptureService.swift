import AppKit
import CoreGraphics
import DuobaoCore
import ScreenCaptureKit

public enum ScreenCaptureError: Error, LocalizedError, Sendable {
    case permissionDenied
    case noDisplayAvailable
    case invalidRegion

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得屏幕录制权限，请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中开启。"
        case .noDisplayAvailable:
            return "未检测到可用显示器。"
        case .invalidRegion:
            return "截图选区尺寸无效。"
        }
    }
}

/// 基于 ScreenCaptureKit 的屏幕与区域捕获服务
@MainActor
public final class ScreenCaptureService {
    public init() {}

    public func ensurePermission() -> Bool {
        if PermissionService.hasScreenRecordingPermission {
            return true
        }
        return PermissionService.requestScreenRecordingPermission()
    }

    /// 实时检测是否已获得屏幕录制权限（绕过 CGPreflightScreenCaptureAccess 的进程级缓存）
    public func checkLivePermission() async -> Bool {
        if PermissionService.hasScreenRecordingPermission {
            return true
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return !content.displays.isEmpty
        } catch {
            return false
        }
    }

    /// 按 CGDirectDisplayID 并发捕获所有已连接显示器的当前帧（多屏独立冻结，各自按本屏缩放倍率渲染）
    public func captureAllDisplays() async throws -> [CGDirectDisplayID: CGImage] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenCaptureError.permissionDenied
        }
        guard !content.displays.isEmpty else {
            throw ScreenCaptureError.noDisplayAvailable
        }

        let ownWindows = excludedDuobaoWindows(from: content)
        let screens = NSScreen.screens
        var results: [CGDirectDisplayID: CGImage] = [:]

        for screen in screens {
            guard let displayID = Self.displayID(for: screen),
                  let display = content.displays.first(where: { $0.displayID == displayID }) else {
                continue
            }
            let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
            let scale = screen.backingScaleFactor
            let config = SCStreamConfiguration()
            config.width = max(1, Int((CGFloat(display.width) * scale).rounded()))
            config.height = max(1, Int((CGFloat(display.height) * scale).rounded()))
            config.showsCursor = false

            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                results[displayID] = image
            }
        }

        return results
    }

    public static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// 捕获主显示器当前帧，用于冻结画面
    public func captureMainDisplay() async throws -> CGImage {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenCaptureError.permissionDenied
        }
        guard let display = content.displays.first else {
            throw ScreenCaptureError.noDisplayAvailable
        }

        let ownWindows = excludedDuobaoWindows(from: content)
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        let config = SCStreamConfiguration()
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// 捕获屏幕上指定矩形区域（使用 AppKit 全局坐标：左下角为原点），自动排除多宝自身悬浮窗
    public func captureRegion(_ screenRect: CGRect) async throws -> CGImage {
        guard screenRect.width >= 10, screenRect.height >= 10 else {
            throw ScreenCaptureError.invalidRegion
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenCaptureError.permissionDenied
        }
        guard let targetScreen = screenContaining(rect: screenRect) ?? NSScreen.main,
              let display = matchingDisplay(for: targetScreen, in: content.displays) else {
            throw ScreenCaptureError.noDisplayAvailable
        }

        let ownWindows = excludedDuobaoWindows(from: content)
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)

        // 将 AppKit 坐标（左下角原点）转换为 SCDisplay 局部坐标（左上角原点）
        let screenFrame = targetScreen.frame
        let localX = max(0, screenRect.minX - screenFrame.minX)
        let localY = max(0, screenFrame.maxY - screenRect.maxY)
        let clampedWidth = min(screenRect.width, screenFrame.width - localX)
        let clampedHeight = min(screenRect.height, screenFrame.height - localY)

        guard clampedWidth >= 10, clampedHeight >= 10 else {
            throw ScreenCaptureError.invalidRegion
        }

        let scale = targetScreen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: localX, y: localY, width: clampedWidth, height: clampedHeight)
        config.width = max(1, Int((clampedWidth * scale).rounded()))
        config.height = max(1, Int((clampedHeight * scale).rounded()))
        config.showsCursor = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func excludedDuobaoWindows(from content: SCShareableContent) -> [SCWindow] {
        let bundleID = Bundle.main.bundleIdentifier
        let pid = ProcessInfo.processInfo.processIdentifier
        return content.windows.filter { window in
            guard let app = window.owningApplication else { return false }
            if app.processID == pid { return true }
            if let bundleID, app.bundleIdentifier == bundleID { return true }
            return false
        }
    }

    private func screenContaining(rect: CGRect) -> NSScreen? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    private func matchingDisplay(for screen: NSScreen, in displays: [SCDisplay]) -> SCDisplay? {
        if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
           let matched = displays.first(where: { $0.displayID == screenNumber }) {
            return matched
        }
        return displays.first
    }
}
