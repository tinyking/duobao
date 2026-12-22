import AppKit
import SwiftUI

/// 支持可选置顶与 Esc 快速关闭的通用功能面板窗口
public final class DuobaoFloatingPanel: NSPanel {
    public var onEscapePressed: (() -> Void)?

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func cancelOperation(_ sender: Any?) {
        if let onEscapePressed {
            onEscapePressed()
        } else {
            close()
        }
    }
}

/// 承载任意 SwiftUI 视图的功能面板控制器（默认常规层级，可按需切换置顶）
@MainActor
public final class FloatingPanelController {
    private var panel: DuobaoFloatingPanel?
    private let title: String
    private let defaultSize: NSSize
    private let minSize: NSSize
    private var alwaysOnTop: Bool
    private let contentBuilder: () -> AnyView

    public init<Content: View>(
        title: String,
        defaultSize: NSSize = NSSize(width: 760, height: 520),
        minSize: NSSize = NSSize(width: 560, height: 380),
        alwaysOnTop: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.defaultSize = defaultSize
        self.minSize = minSize
        self.alwaysOnTop = alwaysOnTop
        self.contentBuilder = { AnyView(content()) }
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public var isAlwaysOnTop: Bool {
        alwaysOnTop
    }

    public func setAlwaysOnTop(_ enabled: Bool) {
        alwaysOnTop = enabled
        panel?.isFloatingPanel = enabled
        panel?.level = enabled ? .floating : .normal
    }

    public func show() {
        let targetPanel = ensurePanel()
        targetPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func close() {
        panel?.close()
    }

    public func toggle() {
        if isVisible {
            close()
        } else {
            show()
        }
    }

    private func ensurePanel() -> DuobaoFloatingPanel {
        if let panel {
            return panel
        }

        let styleMask: NSWindow.StyleMask = [
            .titled,
            .closable,
            .miniaturizable,
            .resizable
        ]

        let newPanel = DuobaoFloatingPanel(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        newPanel.title = title
        newPanel.minSize = minSize
        newPanel.isFloatingPanel = alwaysOnTop
        newPanel.level = alwaysOnTop ? .floating : .normal
        newPanel.collectionBehavior = [.fullScreenAuxiliary]
        newPanel.isReleasedWhenClosed = false
        newPanel.hidesOnDeactivate = false
        newPanel.center()
        newPanel.contentView = NSHostingView(rootView: contentBuilder())
        newPanel.onEscapePressed = { [weak newPanel] in
            newPanel?.close()
        }

        self.panel = newPanel
        return newPanel
    }
}
