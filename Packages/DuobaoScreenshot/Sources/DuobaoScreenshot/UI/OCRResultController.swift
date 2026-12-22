import AppKit
import CoreGraphics
import DuobaoCore
import Observation
import SwiftUI

@MainActor
@Observable
private final class OCRResultState {
    var text: String = ""
    var isLoading: Bool = true
    var errorMessage: String?
    var copiedNotice: Bool = false
}

/// 本机 Vision OCR 文字识别结果浮窗（FR-SC-06）
@MainActor
public final class OCRResultController {
    private let ocrService: OCRService
    private let state = OCRResultState()
    private var panelController: FloatingPanelController?

    public init(ocrService: OCRService = OCRService()) {
        self.ocrService = ocrService
    }

    public func recognizeAndPresent(image: CGImage) {
        state.text = ""
        state.errorMessage = nil
        state.isLoading = true
        state.copiedNotice = false

        if panelController == nil {
            panelController = FloatingPanelController(
                title: "多宝 · 文字识别 (OCR)",
                defaultSize: NSSize(width: 480, height: 340),
                minSize: NSSize(width: 360, height: 240)
            ) { [state] in
                OCRResultView(state: state)
            }
        }
        panelController?.show()

        Task { @MainActor [ocrService, state] in
            do {
                let recognized = try await ocrService.recognizeText(in: image)
                state.text = recognized.isEmpty ? "（未在选区中识别到文字）" : recognized
                state.isLoading = false
            } catch {
                state.errorMessage = error.localizedDescription
                state.isLoading = false
            }
        }
    }

    public func close() {
        panelController?.close()
    }
}

private struct OCRResultView: View {
    @Bindable var state: OCRResultState

    var body: some View {
        VStack(alignment: .leading, spacing: DuobaoTheme.spacingSM) {
            HStack {
                Label("本机中英文文字识别", systemImage: "text.viewfinder")
                    .font(.headline)
                Spacer()
                if state.copiedNotice {
                    Text("已复制到剪贴板")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            if state.isLoading {
                VStack(spacing: DuobaoTheme.spacingSM) {
                    ProgressView()
                    Text("正在使用 Apple Vision 识别文字…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = state.errorMessage {
                ContentUnavailableView(
                    "文字识别失败",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else {
                TextEditor(text: $state.text)
                    .font(.body)
                    .padding(DuobaoTheme.spacingXS)
                    .background(
                        RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
            }

            HStack {
                Text("数据完全在本机识别，不上传任何图片内容")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("复制全部文字", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.text, forType: .string)
                    state.copiedNotice = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.isLoading || state.text.isEmpty)
            }
        }
        .padding(DuobaoTheme.spacingMD)
    }
}
