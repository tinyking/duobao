import AppKit
import CoreGraphics
import DuobaoCore
import Observation
import SwiftUI

/// 截图模块标注工具类型（FR-SC-04）
public enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case rectangle = "矩形"
    case ellipse = "椭圆"
    case arrow = "箭头"
    case brush = "画笔"
    case text = "文字"
    case mosaic = "马赛克"
    case stepNumber = "序号"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .brush: return "scribble"
        case .text: return "textformat"
        case .mosaic: return "square.grid.3x3"
        case .stepNumber: return "1.circle"
        }
    }
}

/// 多显示器共享状态：在全局 AppKit 坐标系下维护统一选区，实现选框跨屏平滑拖动与工具栏自动跟随
@MainActor
@Observable
private final class MultiScreenOverlayCoordinator {
    var activeDisplayID: CGDirectDisplayID
    /// 当前选区在 AppKit 全局屏幕坐标系中的矩形（跨显示器共享）
    var selectionGlobalRect: CGRect?
    let canvasState = AnnotationCanvasState()
    let unionScreenBounds: CGRect

    init(initialDisplayID: CGDirectDisplayID, screens: [NSScreen]) {
        self.activeDisplayID = initialDisplayID
        self.unionScreenBounds = screens.reduce(CGRect.null) { $0.union($1.frame) }
    }

    func updateActiveDisplay(for globalRect: CGRect) {
        let center = CGPoint(x: globalRect.midX, y: globalRect.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }),
           let id = ScreenCaptureService.displayID(for: screen) {
            activeDisplayID = id
        }
    }
}

/// 截图面板全屏覆盖控制器（支持多显示器独立冻结、选框 8 方向缩放、跨屏移动、7 种标注与撤销重做、OCR、贴图钉屏与滚动截图）
@MainActor
public final class ScreenshotOverlayController {
    private var panels: [CGDirectDisplayID: DuobaoFloatingPanel] = [:]
    private var frozenImagesByDisplay: [CGDirectDisplayID: CGImage] = [:]
    private let preferences: AppPreferences
    private let captureService: ScreenCaptureService
    private let scrollingController: ScrollingCaptureController
    private let pinManager: PinWindowManager
    private let ocrController: OCRResultController

    public init(
        preferences: AppPreferences,
        captureService: ScreenCaptureService = ScreenCaptureService()
    ) {
        self.preferences = preferences
        self.captureService = captureService
        self.scrollingController = ScrollingCaptureController(
            preferences: preferences,
            captureService: captureService
        )
        self.pinManager = PinWindowManager()
        self.ocrController = OCRResultController()
    }

    public func showOverlay() {
        closeOverlayOnly()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let hasPermission = await self.captureService.checkLivePermission()
            let frozenImages: [CGDirectDisplayID: CGImage] = hasPermission
                ? ((try? await self.captureService.captureAllDisplays()) ?? [:])
                : [:]
            self.frozenImagesByDisplay = frozenImages
            self.presentOverlays(hasPermission: hasPermission, frozenImages: frozenImages)
        }
    }

    public func closeOverlay() {
        closeOverlayOnly()
        scrollingController.close()
    }

    private func closeOverlayOnly() {
        NSCursor.arrow.set()
        for (_, panel) in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
    }

    private func presentOverlays(hasPermission: Bool, frozenImages: [CGDirectDisplayID: CGImage]) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let mouseLocation = NSEvent.mouseLocation
        let cursorScreen = screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? screens[0]
        let initialDisplayID = ScreenCaptureService.displayID(for: cursorScreen) ?? 0
        let coordinator = MultiScreenOverlayCoordinator(initialDisplayID: initialDisplayID, screens: screens)

        if !hasPermission {
            createOverlayPanel(
                for: cursorScreen,
                displayID: initialDisplayID,
                frozenImage: nil,
                hasPermission: false,
                coordinator: coordinator
            )
            panels[initialDisplayID]?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        for screen in screens {
            let displayID = ScreenCaptureService.displayID(for: screen) ?? 0
            createOverlayPanel(
                for: screen,
                displayID: displayID,
                frozenImage: frozenImages[displayID],
                hasPermission: true,
                coordinator: coordinator
            )
        }

        for (displayID, panel) in panels where displayID != initialDisplayID {
            panel.orderFrontRegardless()
        }
        panels[initialDisplayID]?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func createOverlayPanel(
        for screen: NSScreen,
        displayID: CGDirectDisplayID,
        frozenImage: CGImage?,
        hasPermission: Bool,
        coordinator: MultiScreenOverlayCoordinator
    ) {
        let screenFrame = screen.frame
        let scale = screen.backingScaleFactor

        let overlayPanel = DuobaoFloatingPanel(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlayPanel.level = .screenSaver
        overlayPanel.isOpaque = false
        overlayPanel.backgroundColor = .clear
        overlayPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        overlayPanel.onEscapePressed = { [weak self] in
            self?.closeOverlay()
        }

        let rootView = ScreenshotOverlayView(
            displayID: displayID,
            screenFrame: screenFrame,
            backingScaleFactor: scale,
            frozenImage: frozenImage,
            hasPermission: hasPermission,
            coordinator: coordinator,
            onFocusDisplay: { [weak self] targetID in
                self?.panels[targetID]?.makeKeyAndOrderFront(nil)
            },
            onRequestPermission: { [weak self] in
                self?.closeOverlay()
                PermissionService.requestScreenRecordingPermission()
                PermissionService.openScreenRecordingSettings()
            },
            onCopyRegion: { [weak self] globalRect, annotations in
                self?.outputRegion(globalRect: globalRect, annotations: annotations, mode: .copy)
            },
            onSaveRegion: { [weak self] globalRect, annotations in
                self?.outputRegion(globalRect: globalRect, annotations: annotations, mode: .save)
            },
            onPinRegion: { [weak self] globalRect, annotations in
                self?.outputRegion(globalRect: globalRect, annotations: annotations, mode: .pin)
            },
            onOCRRegion: { [weak self] globalRect, annotations in
                self?.outputRegion(globalRect: globalRect, annotations: annotations, mode: .ocr)
            },
            onStartScrollingCapture: { [weak self] globalRect in
                guard let self else { return }
                self.closeOverlayOnly()
                self.scrollingController.start(region: globalRect)
            },
            onClose: { [weak self] in
                self?.closeOverlayOnly()
            }
        )
        overlayPanel.contentView = NSHostingView(rootView: rootView)
        panels[displayID] = overlayPanel
    }

    private enum OutputMode {
        case copy
        case save
        case pin
        case ocr
    }

    private func outputRegion(
        globalRect: CGRect,
        annotations: [AnnotationElement],
        mode: OutputMode
    ) {
        let frozenSnapshot = self.frozenImagesByDisplay
        closeOverlayOnly()

        Task { @MainActor [weak self, captureService, preferences] in
            guard let self else { return }

            let center = CGPoint(x: globalRect.midX, y: globalRect.midY)
            let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main

            var croppedBase: CGImage?
            if let targetScreen,
               let displayID = ScreenCaptureService.displayID(for: targetScreen),
               let frozenImage = frozenSnapshot[displayID] {
                let clampedGlobal = globalRect.intersection(targetScreen.frame)
                if !clampedGlobal.isNull, clampedGlobal.width >= 4, clampedGlobal.height >= 4 {
                    let localRect = SelectionGeometry.toLocalRect(clampedGlobal, in: targetScreen.frame)
                    croppedBase = Self.crop(frozenImage: frozenImage, viewRect: localRect, screenSize: targetScreen.frame.size)
                }
            }

            if croppedBase == nil {
                croppedBase = try? await captureService.captureRegion(globalRect)
            }

            guard let base = croppedBase else { return }
            let finalImage = AnnotationRenderer.render(
                baseImage: base,
                selectionSizeInPoints: globalRect.size,
                annotations: annotations
            )

            switch mode {
            case .copy:
                ScreenshotOutputService.copyToClipboard(finalImage)
            case .save:
                if let savedURL = try? ScreenshotOutputService.saveAsPNG(
                    finalImage,
                    directory: preferences.screenshotDirectory
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([savedURL])
                }
            case .pin:
                self.pinManager.pin(image: finalImage, initialScreenRect: globalRect)
            case .ocr:
                self.ocrController.recognizeAndPresent(image: finalImage)
            }
        }
    }

    private static func crop(frozenImage: CGImage, viewRect: CGRect, screenSize: CGSize) -> CGImage? {
        guard screenSize.width > 0, screenSize.height > 0 else { return nil }
        let scaleX = CGFloat(frozenImage.width) / screenSize.width
        let scaleY = CGFloat(frozenImage.height) / screenSize.height
        let pixelRect = CGRect(
            x: max(0, (viewRect.minX * scaleX).rounded()),
            y: max(0, (viewRect.minY * scaleY).rounded()),
            width: max(1, (viewRect.width * scaleX).rounded()),
            height: max(1, (viewRect.height * scaleY).rounded())
        )
        return frozenImage.cropping(to: pixelRect)
    }
}

// MARK: - Overlay View

private enum SelectionDragMode {
    case creating(startGlobal: CGPoint)
    case moving(initialGlobalRect: CGRect, startMouseGlobal: CGPoint)
    case resizing(handle: ResizeHandle, initialGlobalRect: CGRect, startMouseGlobal: CGPoint)
}

private struct ScreenshotOverlayView: View {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let backingScaleFactor: CGFloat
    let frozenImage: CGImage?
    let hasPermission: Bool
    @Bindable var coordinator: MultiScreenOverlayCoordinator

    let onFocusDisplay: (CGDirectDisplayID) -> Void
    let onRequestPermission: () -> Void
    let onCopyRegion: (CGRect, [AnnotationElement]) -> Void
    let onSaveRegion: (CGRect, [AnnotationElement]) -> Void
    let onPinRegion: (CGRect, [AnnotationElement]) -> Void
    let onOCRRegion: (CGRect, [AnnotationElement]) -> Void
    let onStartScrollingCapture: (CGRect) -> Void
    let onClose: () -> Void

    @State private var dragMode: SelectionDragMode?

    // 实时绘制中的临时元素（选区局部坐标）
    @State private var draftElement: AnnotationElement?
    @State private var brushDraftPoints: [CGPoint] = []

    // 文字标注行内输入状态（选区局部坐标）
    @State private var pendingTextOrigin: CGPoint?
    @State private var pendingTextValue: String = ""
    @FocusState private var isTextFieldFocused: Bool

    private var screenSize: CGSize { screenFrame.size }
    private var canvasState: AnnotationCanvasState { coordinator.canvasState }
    private var isActiveScreen: Bool { coordinator.activeDisplayID == displayID }

    /// 当前全局选区映射到本屏幕局部坐标系中的矩形（可能部分或全部落在本屏）
    private var localSelectionRect: CGRect? {
        guard let globalRect = coordinator.selectionGlobalRect,
              globalRect.width >= 10, globalRect.height >= 10 else {
            return nil
        }
        let local = SelectionGeometry.toLocalRect(globalRect, in: screenFrame)
        let screenBounds = CGRect(origin: .zero, size: screenSize)
        return local.intersects(screenBounds) ? local : nil
    }

    private var effectiveGlobalSelection: CGRect {
        if let globalRect = coordinator.selectionGlobalRect,
           globalRect.width >= 20, globalRect.height >= 20 {
            return globalRect
        }
        let width = min(900, screenSize.width * 0.6)
        let height = min(640, screenSize.height * 0.65)
        let localDefault = CGRect(
            x: (screenSize.width - width) / 2,
            y: (screenSize.height - height) / 2,
            width: width,
            height: height
        )
        return SelectionGeometry.toGlobalRect(localDefault, in: screenFrame)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let frozenImage {
                Image(decorative: frozenImage, scale: backingScaleFactor)
                    .resizable()
                    .frame(width: screenSize.width, height: screenSize.height)
                    .ignoresSafeArea()
            }

            dimmingLayer
                .ignoresSafeArea()
                .gesture(selectionInteractionGesture)
                .onContinuousHover { phase in
                    updateHoverCursor(phase)
                }

            if !hasPermission {
                permissionBanner
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if let localRect = localSelectionRect {
                    selectionVisualAndCanvas(for: localRect)
                } else if isActiveScreen, coordinator.selectionGlobalRect == nil {
                    hintBanner
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if isActiveScreen {
                    toolbarContainer
                }
            }
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "zZ")) { press in
            guard isActiveScreen, press.modifiers.contains(.command) else { return .ignored }
            if press.modifiers.contains(.shift) {
                canvasState.redo()
            } else {
                canvasState.undo()
            }
            return .handled
        }
    }

    private var dimmingLayer: some View {
        Canvas { context, size in
            var fullPath = Path(CGRect(origin: .zero, size: size))
            if let localRect = localSelectionRect {
                fullPath.addRect(localRect)
            }
            context.fill(
                fullPath,
                with: .color(Color.black.opacity(0.38)),
                style: FillStyle(eoFill: true)
            )
        }
    }

    // MARK: - Unified Selection Create / Move / Resize Gesture

    private var selectionInteractionGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                let currentMouseGlobal = NSEvent.mouseLocation

                if dragMode == nil {
                    commitPendingTextIfNeeded()
                    canvasState.activeTool = nil

                    if let localRect = localSelectionRect,
                       let globalRect = coordinator.selectionGlobalRect {
                        if let handle = SelectionGeometry.hitTestHandle(at: value.startLocation, in: localRect, tolerance: 12) {
                            dragMode = .resizing(
                                handle: handle,
                                initialGlobalRect: globalRect,
                                startMouseGlobal: currentMouseGlobal
                            )
                        } else if localRect.contains(value.startLocation) {
                            NSCursor.closedHand.set()
                            dragMode = .moving(
                                initialGlobalRect: globalRect,
                                startMouseGlobal: currentMouseGlobal
                            )
                        } else {
                            canvasState.clear()
                            dragMode = .creating(startGlobal: currentMouseGlobal)
                        }
                    } else {
                        canvasState.clear()
                        dragMode = .creating(startGlobal: currentMouseGlobal)
                    }
                }

                guard let mode = dragMode else { return }

                switch mode {
                case .creating(let startGlobal):
                    let rect = CGRect(
                        x: min(startGlobal.x, currentMouseGlobal.x),
                        y: min(startGlobal.y, currentMouseGlobal.y),
                        width: abs(currentMouseGlobal.x - startGlobal.x),
                        height: abs(currentMouseGlobal.y - startGlobal.y)
                    )
                    coordinator.selectionGlobalRect = rect
                    coordinator.updateActiveDisplay(for: rect)

                case .moving(let initialGlobalRect, let startMouseGlobal):
                    let dx = currentMouseGlobal.x - startMouseGlobal.x
                    let dy = currentMouseGlobal.y - startMouseGlobal.y
                    let moved = SelectionGeometry.movedRect(
                        initialGlobalRect: initialGlobalRect,
                        deltaX: dx,
                        deltaY: dy,
                        unionScreenBounds: coordinator.unionScreenBounds
                    )
                    coordinator.selectionGlobalRect = moved
                    coordinator.updateActiveDisplay(for: moved)

                case .resizing(let handle, let initialGlobalRect, let startMouseGlobal):
                    let dx = currentMouseGlobal.x - startMouseGlobal.x
                    let dy = currentMouseGlobal.y - startMouseGlobal.y
                    let resized = SelectionGeometry.resizedRect(
                        initialGlobalRect: initialGlobalRect,
                        handle: handle,
                        deltaX: dx,
                        deltaY: dy
                    )
                    coordinator.selectionGlobalRect = resized
                    coordinator.updateActiveDisplay(for: resized)
                }
            }
            .onEnded { _ in
                dragMode = nil
                NSCursor.arrow.set()
                onFocusDisplay(coordinator.activeDisplayID)
            }
    }

    private func updateHoverCursor(_ phase: HoverPhase) {
        guard dragMode == nil else { return }
        switch phase {
        case .ended:
            NSCursor.arrow.set()
        case .active(let location):
            if canvasState.activeTool != nil {
                NSCursor.crosshair.set()
                return
            }
            guard let localRect = localSelectionRect else {
                NSCursor.crosshair.set()
                return
            }
            if let handle = SelectionGeometry.hitTestHandle(at: location, in: localRect, tolerance: 12) {
                switch handle {
                case .left, .right:
                    NSCursor.resizeLeftRight.set()
                case .top, .bottom:
                    NSCursor.resizeUpDown.set()
                case .topLeft, .topRight, .bottomLeft, .bottomRight:
                    NSCursor.crosshair.set()
                }
            } else if localRect.contains(location) {
                NSCursor.openHand.set()
            } else {
                NSCursor.crosshair.set()
            }
        }
    }

    // MARK: - Selection Visuals, Resize Handles & Annotation Canvas

    private func selectionVisualAndCanvas(for rect: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            // 标注渲染层：仅在选中标注工具时拦截手势，未选标注工具时穿透给底层选框移动/缩放手势
            Canvas { context, _ in
                for element in canvasState.annotations {
                    drawPreview(element, in: &context)
                }
                if let draftElement {
                    drawPreview(draftElement, in: &context)
                }
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .gesture(annotationGesture(in: rect))
            .allowsHitTesting(canvasState.activeTool != nil)
            .overlay(alignment: .topLeading) {
                if isActiveScreen, let origin = pendingTextOrigin {
                    inlineTextInput(at: origin, bounds: rect.size)
                }
            }
            .position(x: rect.midX, y: rect.midY)

            // 选区边框
            Rectangle()
                .stroke(Color.accentColor, lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)

            // 8 个边框调整控制点（未选中标注工具时显示）
            if canvasState.activeTool == nil {
                ForEach(ResizeHandle.allCases) { handle in
                    let pt = SelectionGeometry.handlePoint(handle, in: rect)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                        .overlay(
                            Circle()
                                .stroke(Color.accentColor, lineWidth: 1.8)
                        )
                        .shadow(color: .black.opacity(0.35), radius: 2)
                        .position(x: pt.x, y: pt.y)
                        .allowsHitTesting(false)
                }
            }

            // 选区尺寸与操作提示标签（仅在活动屏显示）
            if isActiveScreen {
                let badgeX = min(max(74, rect.minX + 74), screenSize.width - 74)
                let badgeY = max(16, rect.minY - 16)
                Text("\(Int(rect.width)) × \(Int(rect.height))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .position(x: badgeX, y: badgeY)
                    .allowsHitTesting(false)
            }
        }
    }

    private func annotationGesture(in rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                guard let tool = canvasState.activeTool else { return }

                let start = clampPoint(value.startLocation, to: rect.size)
                let current = clampPoint(value.location, to: rect.size)

                switch tool {
                case .rectangle:
                    draftElement = .rectangle(
                        rect: normalizedRect(from: start, to: current),
                        color: canvasState.selectedColor,
                        lineWidth: canvasState.lineWidth
                    )
                case .ellipse:
                    draftElement = .ellipse(
                        rect: normalizedRect(from: start, to: current),
                        color: canvasState.selectedColor,
                        lineWidth: canvasState.lineWidth
                    )
                case .arrow:
                    draftElement = .arrow(
                        start: start,
                        end: current,
                        color: canvasState.selectedColor,
                        lineWidth: canvasState.lineWidth
                    )
                case .brush:
                    if brushDraftPoints.isEmpty {
                        brushDraftPoints = [start]
                    }
                    brushDraftPoints.append(current)
                    draftElement = .brush(
                        points: brushDraftPoints,
                        color: canvasState.selectedColor,
                        lineWidth: canvasState.lineWidth
                    )
                case .mosaic:
                    draftElement = .mosaic(
                        rect: normalizedRect(from: start, to: current),
                        blockSize: 12
                    )
                case .text, .stepNumber:
                    break
                }
            }
            .onEnded { value in
                guard let tool = canvasState.activeTool else { return }
                let end = clampPoint(value.location, to: rect.size)

                switch tool {
                case .text:
                    commitPendingTextIfNeeded()
                    pendingTextOrigin = end
                    pendingTextValue = ""
                    isTextFieldFocused = true

                case .stepNumber:
                    commitPendingTextIfNeeded()
                    canvasState.append(
                        .stepNumber(
                            center: end,
                            number: canvasState.nextStepNumber,
                            color: canvasState.selectedColor
                        )
                    )

                case .rectangle, .ellipse, .mosaic:
                    if let draft = draftElement {
                        let start = clampPoint(value.startLocation, to: rect.size)
                        if hypot(end.x - start.x, end.y - start.y) >= 4 {
                            canvasState.append(draft)
                        }
                    }
                    draftElement = nil

                case .arrow:
                    if let draft = draftElement {
                        let start = clampPoint(value.startLocation, to: rect.size)
                        if hypot(end.x - start.x, end.y - start.y) >= 6 {
                            canvasState.append(draft)
                        }
                    }
                    draftElement = nil

                case .brush:
                    if brushDraftPoints.count >= 2, let draft = draftElement {
                        canvasState.append(draft)
                    }
                    brushDraftPoints = []
                    draftElement = nil
                }
            }
    }

    private func inlineTextInput(at origin: CGPoint, bounds: CGSize) -> some View {
        let clampedX = min(max(8, origin.x), max(8, bounds.width - 180))
        let clampedY = min(max(8, origin.y), max(8, bounds.height - 34))

        return TextField("输入文字，回车确认", text: $pendingTextValue)
            .textFieldStyle(.plain)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(canvasState.selectedColor.swiftUIColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(width: 180)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(canvasState.selectedColor.swiftUIColor, lineWidth: 1)
            )
            .focused($isTextFieldFocused)
            .onSubmit {
                commitPendingTextIfNeeded()
            }
            .offset(x: clampedX, y: clampedY)
    }

    private func commitPendingTextIfNeeded() {
        guard let origin = pendingTextOrigin else { return }
        let trimmed = pendingTextValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            canvasState.append(
                .text(
                    origin: origin,
                    content: trimmed,
                    color: canvasState.selectedColor,
                    fontSize: 18
                )
            )
        }
        pendingTextOrigin = nil
        pendingTextValue = ""
    }

    // MARK: - Preview Drawing

    private func drawPreview(_ element: AnnotationElement, in context: inout GraphicsContext) {
        switch element {
        case .rectangle(_, let rect, let color, let lineWidth):
            context.stroke(Path(rect), with: .color(color.swiftUIColor), lineWidth: lineWidth)

        case .ellipse(_, let rect, let color, let lineWidth):
            context.stroke(Path(ellipseIn: rect), with: .color(color.swiftUIColor), lineWidth: lineWidth)

        case .arrow(_, let start, let end, let color, let lineWidth):
            let dx = end.x - start.x
            let dy = end.y - start.y
            guard hypot(dx, dy) > 2 else { return }
            let angle = atan2(dy, dx)
            let headLength = max(14, lineWidth * 4.2)
            let headAngle: CGFloat = .pi / 6.5

            var shaft = Path()
            shaft.move(to: start)
            shaft.addLine(to: CGPoint(
                x: end.x - cos(angle) * headLength * 0.72,
                y: end.y - sin(angle) * headLength * 0.72
            ))
            context.stroke(
                shaft,
                with: .color(color.swiftUIColor),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )

            var head = Path()
            head.move(to: end)
            head.addLine(to: CGPoint(
                x: end.x - headLength * cos(angle - headAngle),
                y: end.y - headLength * sin(angle - headAngle)
            ))
            head.addLine(to: CGPoint(
                x: end.x - headLength * cos(angle + headAngle),
                y: end.y - headLength * sin(angle + headAngle)
            ))
            head.closeSubpath()
            context.fill(head, with: .color(color.swiftUIColor))

        case .brush(_, let points, let color, let lineWidth):
            guard points.count >= 2 else { return }
            var path = Path()
            path.move(to: points[0])
            for pt in points.dropFirst() {
                path.addLine(to: pt)
            }
            context.stroke(
                path,
                with: .color(color.swiftUIColor),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )

        case .text(_, let origin, let content, let color, let fontSize):
            let text = Text(content)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundColor(color.swiftUIColor)
            context.draw(text, at: origin, anchor: .topLeading)

        case .mosaic(_, let rect, let blockSize):
            let step = CGFloat(max(8, blockSize))
            var y = rect.minY
            var rowIdx = 0
            while y < rect.maxY {
                var x = rect.minX
                var colIdx = 0
                while x < rect.maxX {
                    let cell = CGRect(
                        x: x,
                        y: y,
                        width: min(step, rect.maxX - x),
                        height: min(step, rect.maxY - y)
                    )
                    let shade = (rowIdx + colIdx).isMultiple(of: 2) ? 0.25 : 0.45
                    context.fill(Path(cell), with: .color(Color.gray.opacity(shade + 0.35)))
                    x += step
                    colIdx += 1
                }
                y += step
                rowIdx += 1
            }

        case .stepNumber(_, let center, let number, let color):
            let radius: CGFloat = 13
            let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: circleRect), with: .color(color.swiftUIColor))
            context.stroke(Path(ellipseIn: circleRect), with: .color(.white), lineWidth: 1.5)
            let label = Text("\(number)")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
            context.draw(label, at: center, anchor: .center)
        }
    }

    // MARK: - Toolbars & Banners

    private var toolbarContainer: some View {
        let anchor = localSelectionRect
        let showStyleBar = canvasState.activeTool != nil && canvasState.activeTool != .mosaic
        let totalHeight: CGFloat = showStyleBar ? 88 : 44

        let toolbarY: CGFloat = {
            if let rect = anchor {
                let below = rect.maxY + totalHeight / 2 + 12
                return below < screenSize.height - 24 ? below : max(totalHeight / 2 + 16, rect.minY - totalHeight / 2 - 12)
            }
            return screenSize.height - 72
        }()
        let toolbarX: CGFloat = {
            if let rect = anchor {
                return min(max(420, rect.midX), screenSize.width - 420)
            }
            return screenSize.width / 2
        }()

        return VStack(spacing: 6) {
            if showStyleBar {
                stylePickerBar
            }
            mainToolbar
        }
        .position(x: toolbarX, y: toolbarY)
    }

    private var stylePickerBar: some View {
        HStack(spacing: DuobaoTheme.spacingSM) {
            HStack(spacing: 6) {
                ForEach(AnnotationColor.allCases) { color in
                    Button {
                        canvasState.selectedColor = color
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(
                                        canvasState.selectedColor == color ? Color.primary : Color.gray.opacity(0.4),
                                        lineWidth: canvasState.selectedColor == color ? 2 : 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()
                .frame(height: 16)

            HStack(spacing: 6) {
                ForEach([CGFloat(2), CGFloat(4), CGFloat(6)], id: \.self) { width in
                    Button {
                        canvasState.lineWidth = width
                    } label: {
                        Circle()
                            .fill(canvasState.lineWidth == width ? Color.accentColor : Color.secondary)
                            .frame(width: width + 4, height: width + 4)
                    }
                    .buttonStyle(.plain)
                    .help("线宽 \(Int(width))pt")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius))
        .shadow(radius: 6)
    }

    private var mainToolbar: some View {
        HStack(spacing: 6) {
            ForEach(AnnotationTool.allCases) { tool in
                Button {
                    commitPendingTextIfNeeded()
                    if coordinator.selectionGlobalRect == nil {
                        coordinator.selectionGlobalRect = effectiveGlobalSelection
                    }
                    canvasState.activeTool = (canvasState.activeTool == tool) ? nil : tool
                } label: {
                    Image(systemName: tool.systemImage)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .tint(canvasState.activeTool == tool ? .accentColor : .secondary)
                .help(tool.rawValue)
            }

            Divider()
                .frame(height: 20)

            Button {
                commitPendingTextIfNeeded()
                canvasState.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.bordered)
            .disabled(!canvasState.canUndo)
            .help("撤销 (⌘Z)")

            Button {
                commitPendingTextIfNeeded()
                canvasState.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(.bordered)
            .disabled(!canvasState.canRedo)
            .help("重做 (⇧⌘Z)")

            Divider()
                .frame(height: 20)

            Button("滚动截图", systemImage: "arrow.up.and.down.square") {
                commitPendingTextIfNeeded()
                onStartScrollingCapture(effectiveGlobalSelection)
            }
            .buttonStyle(.bordered)
            .help("对当前选区进行长页面滚动截图")

            Button("OCR", systemImage: "text.viewfinder") {
                commitPendingTextIfNeeded()
                onOCRRegion(effectiveGlobalSelection, canvasState.annotations)
            }
            .buttonStyle(.bordered)
            .help("识别选区中的中英文文字")

            Button("钉屏", systemImage: "pin") {
                commitPendingTextIfNeeded()
                onPinRegion(effectiveGlobalSelection, canvasState.annotations)
            }
            .buttonStyle(.bordered)
            .help("将截图固定悬浮在屏幕上")

            Button("复制", systemImage: "doc.on.doc") {
                commitPendingTextIfNeeded()
                onCopyRegion(effectiveGlobalSelection, canvasState.annotations)
            }
            .buttonStyle(.borderedProminent)

            Button("保存", systemImage: "square.and.arrow.down") {
                commitPendingTextIfNeeded()
                onSaveRegion(effectiveGlobalSelection, canvasState.annotations)
            }
            .buttonStyle(.bordered)

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.bordered)
            .help("取消 (Esc)")
        }
        .padding(.horizontal, DuobaoTheme.spacingMD)
        .padding(.vertical, DuobaoTheme.spacingSM)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius))
        .shadow(radius: 8)
    }

    private var hintBanner: some View {
        VStack(spacing: DuobaoTheme.spacingSM) {
            Image(systemName: "viewfinder")
                .font(.system(size: 32))
                .foregroundStyle(.white)
            Text("拖拽鼠标框选截图区域")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text("选定后可拖动边框调整大小，或按住框内跨屏移动 · 按 Esc 退出")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(DuobaoTheme.spacingLG)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius))
        .allowsHitTesting(false)
    }

    private var permissionBanner: some View {
        VStack(spacing: DuobaoTheme.spacingSM) {
            Label("需要屏幕录制权限", systemImage: "exclamationmark.shield")
                .font(.headline)
            Text("首次使用截图与滚动截图功能需在「系统设置 → 隐私与安全性 → 录屏与系统录音」中授权多宝。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            HStack(spacing: DuobaoTheme.spacingSM) {
                Button("前往系统设置", action: onRequestPermission)
                    .buttonStyle(.borderedProminent)
                Button("取消 (Esc)", action: onClose)
                    .buttonStyle(.bordered)
            }
        }
        .padding(DuobaoTheme.spacingLG)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius))
    }

    private func clampPoint(_ pt: CGPoint, to size: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(0, pt.x), size.width),
            y: min(max(0, pt.y), size.height)
        )
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }
}
