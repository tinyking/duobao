import AppKit
import DuobaoCore
import SwiftUI

/// 滚动截图悬浮控制器：鼠标穿透选区边框 + 实时预览与控制 HUD
@MainActor
public final class ScrollingCaptureController {
    private let session: ScrollingCaptureSession
    private let preferences: AppPreferences

    private var borderWindow: NSWindow?
    private var hudPanel: DuobaoFloatingPanel?
    private var escMonitor: Any?

    public init(
        preferences: AppPreferences,
        captureService: ScreenCaptureService = ScreenCaptureService()
    ) {
        self.preferences = preferences
        self.session = ScrollingCaptureSession(captureService: captureService)
    }

    public func start(region: CGRect) {
        close()

        showBorderWindow(around: region)
        showHUDPanel(near: region)
        installEscapeKeyMonitor()
        session.start(region: region)
    }

    public func close() {
        session.stop()
        if let escMonitor {
            NSEvent.removeMonitor(escMonitor)
            self.escMonitor = nil
        }
        borderWindow?.close()
        borderWindow = nil
        hudPanel?.close()
        hudPanel = nil
    }

    private func finishAndCopy() {
        session.stop()
        if let image = session.stitchedImage {
            ScreenshotOutputService.copyToClipboard(image)
        }
        close()
    }

    private func finishAndSave() {
        session.stop()
        if let image = session.stitchedImage {
            if let savedURL = try? ScreenshotOutputService.saveAsPNG(
                image,
                directory: preferences.screenshotDirectory,
                prefix: "Duobao-Scroll"
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([savedURL])
            }
        }
        close()
    }

    private func showBorderWindow(around region: CGRect) {
        let inset: CGFloat = 3
        let frame = region.insetBy(dx: -inset, dy: -inset)
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: ScrollingBorderView(borderWidth: inset))
        window.orderFrontRegardless()
        self.borderWindow = window
    }

    private func showHUDPanel(near region: CGRect) {
        let hudSize = NSSize(width: 460, height: 112)
        let center = CGPoint(x: region.midX, y: region.midY)
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
        let screenFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var originX = region.midX - hudSize.width / 2
        originX = max(screenFrame.minX + 12, min(originX, screenFrame.maxX - hudSize.width - 12))

        // 优先放在选区下方，空间不足则放在选区上方
        var originY = region.minY - hudSize.height - 12
        if originY < screenFrame.minY + 12 {
            originY = min(region.maxY + 12, screenFrame.maxY - hudSize.height - 12)
        }

        let panel = DuobaoFloatingPanel(
            contentRect: NSRect(origin: CGPoint(x: originX, y: originY), size: hudSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onEscapePressed = { [weak self] in
            self?.close()
        }

        panel.contentView = NSHostingView(
            rootView: ScrollingHUDView(
                session: session,
                onToggleAutoScroll: { [weak self] in self?.session.toggleAutoScroll() },
                onCopy: { [weak self] in self?.finishAndCopy() },
                onSave: { [weak self] in self?.finishAndSave() },
                onCancel: { [weak self] in self?.close() }
            )
        )
        panel.orderFrontRegardless()
        self.hudPanel = panel
    }

    private func installEscapeKeyMonitor() {
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                self?.close()
                return nil
            }
            return event
        }
    }
}

private struct ScrollingBorderView: View {
    let borderWidth: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .strokeBorder(
                Color.accentColor,
                style: StrokeStyle(lineWidth: borderWidth, dash: [8, 4])
            )
            .background(Color.clear)
    }
}

private struct ScrollingHUDView: View {
    @Bindable var session: ScrollingCaptureSession
    let onToggleAutoScroll: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: DuobaoTheme.spacingMD) {
            previewThumbnail

            VStack(alignment: .leading, spacing: DuobaoTheme.spacingXS) {
                HStack(spacing: DuobaoTheme.spacingSM) {
                    Label("滚动截图", systemImage: "arrow.up.and.down.square.fill")
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)

                    if session.pixelHeight > 0 {
                        Text("\(session.pixelWidth) × \(session.pixelHeight) px · \(session.frameCount) 帧")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(session.statusMessage)
                    .font(.caption)
                    .foregroundStyle(session.errorMessage != nil ? .red : .secondary)
                    .lineLimit(1)

                HStack(spacing: DuobaoTheme.spacingSM) {
                    Button(
                        session.isAutoScrolling ? "停止自动滚动" : "自动滚动",
                        systemImage: session.isAutoScrolling ? "pause.fill" : "arrow.down.circle"
                    ) {
                        onToggleAutoScroll()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("复制长图", systemImage: "doc.on.doc") {
                        onCopy()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(session.stitchedImage == nil)

                    Button("保存 PNG", systemImage: "square.and.arrow.down") {
                        onSave()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.stitchedImage == nil)

                    Button {
                        onCancel()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("取消 (Esc)")
                }
            }
        }
        .padding(DuobaoTheme.spacingMD)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        )
        .shadow(radius: 10)
    }

    private var previewThumbnail: some View {
        Group {
            if let cgImage = session.stitchedImage {
                Image(decorative: cgImage, scale: 2.0)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 80, alignment: .bottom)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(.quaternary)
                    .frame(width: 56, height: 80)
                    .overlay {
                        ProgressView()
                            .controlSize(.small)
                    }
            }
        }
    }
}
