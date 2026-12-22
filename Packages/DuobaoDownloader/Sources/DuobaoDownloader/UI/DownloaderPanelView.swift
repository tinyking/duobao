import AppKit
import DuobaoCore
import SwiftUI

/// 下载面板：左右双栏主从布局（对应图 5-4）
public struct DownloaderPanelView: View {
    @Bindable var manager: BackgroundDownloadManager
    let preferences: AppPreferences
    let onToggleAlwaysOnTop: (Bool) -> Void

    @State private var selectedTaskID: UUID?
    @State private var showingNewTaskSheet = false
    @State private var newURLText = ""
    @State private var isAlwaysOnTop = false

    public init(
        manager: BackgroundDownloadManager,
        preferences: AppPreferences,
        onToggleAlwaysOnTop: @escaping (Bool) -> Void = { _ in }
    ) {
        self.manager = manager
        self.preferences = preferences
        self.onToggleAlwaysOnTop = onToggleAlwaysOnTop
    }

    private var selectedTask: DownloadTaskItem? {
        manager.tasks.first { $0.id == selectedTaskID }
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HSplitView {
                taskListColumn
                    .frame(minWidth: 280, idealWidth: 320)
                taskDetailColumn
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showingNewTaskSheet) {
            newTaskSheet
        }
    }

    private var toolbar: some View {
        HStack(spacing: DuobaoTheme.spacingSM) {
            Button("新建任务", systemImage: "plus") {
                prefillURLFromClipboardIfAvailable()
                showingNewTaskSheet = true
            }
            .buttonStyle(.borderedProminent)

            Button("暂停/继续", systemImage: "playpause") {
                if let id = selectedTaskID {
                    manager.togglePause(id: id)
                }
            }
            .disabled(selectedTask == nil || selectedTask?.state == .completed)

            Spacer()

            Toggle(isOn: $isAlwaysOnTop) {
                Label("置顶", systemImage: isAlwaysOnTop ? "pin.fill" : "pin")
            }
            .toggleStyle(.button)
            .help("开启后窗口始终浮于其他应用之上；关闭后可自由切换其他应用")
            .onChange(of: isAlwaysOnTop) { _, newValue in
                onToggleAlwaysOnTop(newValue)
            }

            Button("清理已完成", systemImage: "trash") {
                manager.clearCompleted()
            }
            .disabled(!manager.tasks.contains { $0.state == .completed })
        }
        .padding(.horizontal, DuobaoTheme.spacingMD)
        .padding(.vertical, DuobaoTheme.spacingSM)
    }

    private var taskListColumn: some View {
        Group {
            if manager.tasks.isEmpty {
                ContentUnavailableView(
                    "暂无下载任务",
                    systemImage: "arrow.down.circle",
                    description: Text("支持文件直链以及 YouTube / B 站等视频链接")
                )
            } else {
                List(manager.tasks, selection: $selectedTaskID) { task in
                    VStack(alignment: .leading, spacing: DuobaoTheme.spacingXS) {
                        HStack {
                            Text(task.fileName)
                                .font(.headline)
                                .lineLimit(1)
                            Spacer()
                            Text(task.state.rawValue)
                                .font(.caption)
                                .foregroundStyle(colorForState(task.state))
                        }

                        if task.state == .preparing || task.state == .merging || (task.state == .downloading && task.totalBytes == 0) {
                            ProgressView()
                                .progressViewStyle(.linear)
                        } else {
                            ProgressView(value: task.progress)
                                .progressViewStyle(.linear)
                        }

                        HStack {
                            Text(task.statusDetail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            if task.speedBytesPerSecond > 0 {
                                Text("\(ByteCountFormatter.string(fromByteCount: task.speedBytesPerSecond, countStyle: .file))/s")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, DuobaoTheme.spacingXS)
                    .tag(task.id)
                }
                .listStyle(.inset)
            }
        }
    }

    private var taskDetailColumn: some View {
        Group {
            if let task = selectedTask {
                Form {
                    Section("任务详情") {
                        LabeledContent("文件名", value: task.fileName)
                        LabeledContent("引擎", value: task.engine.rawValue)
                        LabeledContent("状态", value: "\(task.state.rawValue) · \(task.statusDetail)")
                        LabeledContent("下载地址", value: task.urlString)
                        LabeledContent("保存路径", value: task.destinationPath)
                        LabeledContent(
                            "文件大小",
                            value: task.totalBytes > 0
                                ? ByteCountFormatter.string(fromByteCount: task.totalBytes, countStyle: .file)
                                : "计算中…"
                        )
                        LabeledContent(
                            "已下载",
                            value: ByteCountFormatter.string(fromByteCount: task.downloadedBytes, countStyle: .file)
                        )
                        LabeledContent(
                            "实时速度",
                            value: task.speedBytesPerSecond > 0
                                ? "\(ByteCountFormatter.string(fromByteCount: task.speedBytesPerSecond, countStyle: .file))/s"
                                : "--"
                        )
                        LabeledContent("预计剩余", value: task.formattedETA)
                    }

                    if let errorMessage = task.errorMessage {
                        Section("错误信息") {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                        }
                    }

                    Section {
                        HStack {
                            if task.state != .completed {
                                Button(task.state == .paused || task.state == .failed ? "继续 / 重试" : "暂停下载") {
                                    manager.togglePause(id: task.id)
                                }
                            } else {
                                Button("在访达中显示", systemImage: "folder") {
                                    let url = URL(fileURLWithPath: task.destinationPath)
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                                .buttonStyle(.borderedProminent)
                            }

                            Button("删除任务", role: .destructive) {
                                manager.remove(id: task.id)
                                selectedTaskID = nil
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            } else {
                ContentUnavailableView(
                    "选择任务查看详情",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("在左侧任务列表中选择一项以查看进度、速度、剩余时间与保存路径")
                )
            }
        }
    }

    private var newTaskSheet: some View {
        VStack(alignment: .leading, spacing: DuobaoTheme.spacingMD) {
            Text("新建下载任务")
                .font(.headline)

            TextField("粘贴文件直链或 YouTube / B 站视频链接", text: $newURLText)
                .textFieldStyle(.roundedBorder)

            Text("保存目录：\(preferences.downloadDirectory)")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("取消") {
                    showingNewTaskSheet = false
                    newURLText = ""
                }
                .keyboardShortcut(.cancelAction)

                Button("开始下载") {
                    manager.enqueue(urlString: newURLText, destinationDirectory: preferences.downloadDirectory)
                    selectedTaskID = manager.tasks.first?.id
                    showingNewTaskSheet = false
                    newURLText = ""
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(newURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(DuobaoTheme.spacingLG)
        .frame(width: 460)
    }

    private func prefillURLFromClipboardIfAvailable() {
        guard newURLText.isEmpty,
              let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              clip.hasPrefix("http://") || clip.hasPrefix("https://") else {
            return
        }
        newURLText = clip
    }

    private func colorForState(_ state: DownloadTaskState) -> Color {
        switch state {
        case .completed: return .green
        case .failed: return .red
        case .downloading, .merging: return .accentColor
        default: return .secondary
        }
    }
}
