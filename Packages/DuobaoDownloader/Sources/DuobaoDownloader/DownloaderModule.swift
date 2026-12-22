import AppKit
import DuobaoCore
import Foundation

/// 下载功能模块（遵循 DuobaoModule 统一接口）
@MainActor
public final class DownloaderModule: DuobaoModule {
    public let id: DuobaoModuleID = .downloader
    public let displayName: String = "下载"
    public let subtitle: String = "直链与 YouTube 等视频下载、断点续传与后台队列"
    public let systemImage: String = "arrow.down.circle"
    public let capabilities: [String] = [
        "支持文件直链与 YouTube / B 站视频解析",
        "实时进度条、下载速度与剩余时间",
        "支持暂停与断点续传",
        "关闭面板后持续在后台执行"
    ]
    public let defaultHotkey: HotkeyDescriptor? = nil

    public let downloadManager: BackgroundDownloadManager
    private var panelController: FloatingPanelController?
    private let preferences: AppPreferences

    public init(preferences: AppPreferences) {
        self.preferences = preferences
        self.downloadManager = BackgroundDownloadManager()
    }

    public func activate() {}

    public func deactivate() {
        closePanel()
    }

    public func openPanel() {
        if panelController == nil {
            let manager = self.downloadManager
            let prefs = self.preferences
            let controller = FloatingPanelController(
                title: "多宝 · 下载",
                defaultSize: NSSize(width: 820, height: 520),
                minSize: NSSize(width: 640, height: 420),
                alwaysOnTop: false
            ) { [weak self] in
                DownloaderPanelView(
                    manager: manager,
                    preferences: prefs,
                    onToggleAlwaysOnTop: { enabled in
                        self?.panelController?.setAlwaysOnTop(enabled)
                    }
                )
            }
            self.panelController = controller
        }
        panelController?.show()
    }

    public func closePanel() {
        panelController?.close()
    }
}
