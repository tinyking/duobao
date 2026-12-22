import AppKit
import CoreGraphics
import Foundation

/// 系统权限检测与设置引导（遵循最小权限原则）
@MainActor
public enum PermissionService {
    /// 检测是否已具备屏幕录制权限
    public static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 触发系统屏幕录制权限申请
    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// 打开系统设置 -> 隐私与安全性 -> 录屏与系统录音
    public static func openScreenRecordingSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
