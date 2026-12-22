import DuobaoCore
import Foundation

/// 截图功能模块（遵循 DuobaoModule 统一接口）
@MainActor
public final class ScreenshotModule: DuobaoModule {
    public let id: DuobaoModuleID = .screenshot
    public let displayName: String = "截图"
    public let subtitle: String = "快速取图、滚动长截图、标注与文字识别"
    public let systemImage: String = "camera.viewfinder"
    public let capabilities: [String] = [
        "快捷键框选截图与实时尺寸显示",
        "长页面滚动截图与智能无缝拼接",
        "本机 Vision 中英文文字识别",
        "剪贴板复制、保存与贴图钉屏"
    ]
    public let defaultHotkey: HotkeyDescriptor? = .defaultScreenshot

    private let overlayController: ScreenshotOverlayController

    public init(preferences: AppPreferences) {
        self.overlayController = ScreenshotOverlayController(preferences: preferences)
    }

    public func activate() {}

    public func deactivate() {
        closePanel()
    }

    public func openPanel() {
        overlayController.showOverlay()
    }

    public func closePanel() {
        overlayController.closeOverlay()
    }
}
