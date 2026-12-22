import DuobaoCore
import SwiftUI

/// 自媒体发布面板：双栏布局，窄窗自动叠合（对应图 5-5）
public struct PublisherPanelView: View {
    @Bindable var service: PublisherService

    @State private var titleText = ""
    @State private var markdownBody = ""
    @State private var statusBanner: String?

    public init(service: PublisherService) {
        self.service = service
    }

    public var body: some View {
        GeometryReader { geometry in
            let isCompact = geometry.size.width < 640
            if isCompact {
                ScrollView {
                    VStack(spacing: DuobaoTheme.spacingMD) {
                        editorColumn
                        Divider()
                        platformColumn
                    }
                    .padding(DuobaoTheme.spacingMD)
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    editorColumn
                        .padding(DuobaoTheme.spacingMD)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    platformColumn
                        .padding(DuobaoTheme.spacingMD)
                        .frame(width: 260)
                }
            }
        }
    }

    private var editorColumn: some View {
        VStack(alignment: .leading, spacing: DuobaoTheme.spacingSM) {
            Text("内容编辑（Markdown）")
                .font(.headline)

            TextField("输入文章标题…", text: $titleText)
                .textFieldStyle(.roundedBorder)
                .font(.title3.weight(.medium))

            TextEditor(text: $markdownBody)
                .font(.body.monospaced())
                .padding(DuobaoTheme.spacingXS)
                .background(
                    RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                )
                .frame(minHeight: 240)

            HStack {
                Label("配图区：支持拖入或粘贴图片（V1.0 接入）", systemImage: "photo.on.rectangle.angled")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(markdownBody.count) 字")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var platformColumn: some View {
        VStack(alignment: .leading, spacing: DuobaoTheme.spacingSM) {
            Text("目标平台")
                .font(.headline)

            ForEach(PublishPlatformID.allCases) { platform in
                platformCard(for: platform)
            }

            Spacer(minLength: DuobaoTheme.spacingSM)

            if let statusBanner {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(DuobaoTheme.spacingSM)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius))
            }

            Button {
                service.publishSemiAutomatically(title: titleText, markdownBody: markdownBody)
                statusBanner = "已为 \(service.selectedPlatforms.count) 个平台完成排版并复制到剪贴板。"
            } label: {
                Label("一键分发", systemImage: "paperplane.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(
                titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || service.selectedPlatforms.isEmpty
            )
        }
    }

    private func platformCard(for platform: PublishPlatformID) -> some View {
        let isSelected = service.selectedPlatforms.contains(platform)
        let isConfigured = service.isAccountConfigured(for: platform)
        let feedback = service.feedbackByPlatform[platform]

        return Button {
            if isSelected {
                service.selectedPlatforms.remove(platform)
            } else {
                service.selectedPlatforms.insert(platform)
            }
        } label: {
            VStack(alignment: .leading, spacing: DuobaoTheme.spacingXS) {
                HStack {
                    Image(systemName: platform.systemImage)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    Text(platform.displayName)
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }

                HStack {
                    Text(isConfigured ? "凭证已保存" : "半自动模式")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let feedback {
                        Image(systemName: feedback.succeeded ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(feedback.succeeded ? .green : .orange)
                            .font(.caption2)
                    }
                }
            }
            .padding(DuobaoTheme.spacingSM)
            .background(
                RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                    .fill(isSelected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                    .stroke(isSelected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
