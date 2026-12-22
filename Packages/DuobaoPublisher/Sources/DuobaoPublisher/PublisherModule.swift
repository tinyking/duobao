import AppKit
import DuobaoCore
import Foundation

/// 自媒体发布功能模块（遵循 DuobaoModule 统一接口）
@MainActor
public final class PublisherModule: DuobaoModule {
    public let id: DuobaoModuleID = .publisher
    public let displayName: String = "发布"
    public let subtitle: String = "Markdown 排版整理、多平台账号管理与半自动分发"
    public let systemImage: String = "paperplane"
    public let capabilities: [String] = [
        "标题、Markdown 正文与配图编辑",
        "系统钥匙串加密保存平台凭证",
        "多平台同时勾选与排版预览",
        "半自动一键分发与逐平台回执"
    ]
    public let defaultHotkey: HotkeyDescriptor? = nil

    public let publisherService: PublisherService
    private let panelController: FloatingPanelController

    public init() {
        let service = PublisherService()
        self.publisherService = service
        self.panelController = FloatingPanelController(
            title: "多宝 · 自媒体发布",
            defaultSize: NSSize(width: 820, height: 540),
            minSize: NSSize(width: 520, height: 420)
        ) {
            PublisherPanelView(service: service)
        }
    }

    public func activate() {}

    public func deactivate() {
        closePanel()
    }

    public func openPanel() {
        panelController.show()
    }

    public func closePanel() {
        panelController.close()
    }
}
