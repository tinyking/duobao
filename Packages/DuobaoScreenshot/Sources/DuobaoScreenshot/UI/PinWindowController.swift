import AppKit
import CoreGraphics
import DuobaoCore
import SwiftUI

/// 贴图钉屏窗口管理器（FR-SC-07：可同时钉多个浮层，支持拖动、缩放、复制与关闭）
@MainActor
public final class PinWindowManager {
    private var pinnedPanels: [UUID: DuobaoFloatingPanel] = [:]

    public init() {}

    public func pin(image: CGImage, initialScreenRect: CGRect) {
        let id = UUID()
        let clampedWidth = max(120, min(initialScreenRect.width, 1100))
        let aspect = CGFloat(image.height) / max(1, CGFloat(image.width))
        let clampedHeight = max(80, clampedWidth * aspect)
        let frame = CGRect(
            x: initialScreenRect.minX,
            y: initialScreenRect.minY,
            width: clampedWidth,
            height: clampedHeight
        )

        let panel = DuobaoFloatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.aspectRatio = NSSize(width: image.width, height: image.height)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onEscapePressed = { [weak self] in
            self?.close(id: id)
        }

        let view = PinnedImageView(
            image: image,
            onCopy: {
                ScreenshotOutputService.copyToClipboard(image)
            },
            onScale: { [weak panel] factor in
                guard let panel else { return }
                var newFrame = panel.frame
                let targetWidth = max(120, min(newFrame.width * factor, 1600))
                let targetHeight = targetWidth * aspect
                let dx = (targetWidth - newFrame.width) / 2
                let dy = (targetHeight - newFrame.height) / 2
                newFrame = CGRect(
                    x: newFrame.minX - dx,
                    y: newFrame.minY - dy,
                    width: targetWidth,
                    height: targetHeight
                )
                panel.setFrame(newFrame, display: true, animate: false)
            },
            onClose: { [weak self] in
                self?.close(id: id)
            }
        )

        panel.contentView = NSHostingView(rootView: view)
        panel.orderFrontRegardless()
        pinnedPanels[id] = panel
    }

    public func close(id: UUID) {
        guard let panel = pinnedPanels.removeValue(forKey: id) else { return }
        panel.orderOut(nil)
        panel.close()
    }

    public func closeAll() {
        for (_, panel) in pinnedPanels {
            panel.orderOut(nil)
            panel.close()
        }
        pinnedPanels.removeAll()
    }
}

private struct PinnedImageView: View {
    let image: CGImage
    let onCopy: () -> Void
    let onScale: (CGFloat) -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(decorative: image, scale: 2.0)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.accentColor.opacity(isHovering ? 0.9 : 0.35), lineWidth: 1.5)
                )

            if isHovering {
                HStack(spacing: 4) {
                    Button {
                        onScale(0.9)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .help("缩小")

                    Button {
                        onScale(1.1)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .help("放大")

                    Button {
                        onCopy()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .help("复制图片")

                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .help("关闭贴图 (Esc)")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(6)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                .padding(8)
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .onTapGesture(count: 2) {
            onClose()
        }
    }
}
