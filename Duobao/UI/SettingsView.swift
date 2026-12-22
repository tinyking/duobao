import AppKit
import DuobaoCore
import SwiftUI

/// 设置中心（FR-CM-01 ~ FR-CM-06）
struct SettingsView: View {
    let coordinator: AppCoordinator

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("通用", systemImage: "gearshape") }

            shortcutsTab
                .tabItem { Label("快捷键", systemImage: "command") }

            modulesTab
                .tabItem { Label("模块", systemImage: "square.grid.2x2") }

            storageTab
                .tabItem { Label("存储", systemImage: "folder") }
        }
        .padding(DuobaoTheme.spacingMD)
        .frame(width: 520, height: 340)
    }

    private var generalTab: some View {
        Form {
            Toggle(
                "在 Dock 中显示应用图标",
                isOn: Binding(
                    get: { coordinator.preferences.showDockIcon },
                    set: { newValue in
                        coordinator.preferences.showDockIcon = newValue
                        coordinator.applyDockIconPolicy()
                    }
                )
            )

            Toggle(
                "登录 macOS 时自动启动（仅常驻菜单栏）",
                isOn: Binding(
                    get: { coordinator.preferences.launchAtLogin },
                    set: { coordinator.updateLaunchAtLogin($0) }
                )
            )

            Picker(
                "外观模式",
                selection: Binding(
                    get: { coordinator.preferences.appearanceMode },
                    set: { newValue in
                        coordinator.preferences.appearanceMode = newValue
                        coordinator.applyAppearanceMode()
                    }
                )
            ) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .formStyle(.grouped)
    }

    private var shortcutsTab: some View {
        Form {
            Section("模块全局快捷键（Carbon 热键）") {
                ForEach(coordinator.registry.modules, id: \.id) { module in
                    HStack {
                        Label(module.displayName, systemImage: module.systemImage)
                        Spacer()
                        Text(coordinator.preferences.hotkey(for: module)?.displayString ?? "未设置")
                            .font(.body.monospaced())
                            .foregroundStyle(.secondary)
                        Button("重置") {
                            coordinator.preferences.resetHotkey(for: module.id)
                            coordinator.refreshAllHotkeys()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var modulesTab: some View {
        Form {
            Section("按需启用或停用功能模块（停用后自动隐藏入口并注销热键）") {
                ForEach(coordinator.registry.modules, id: \.id) { module in
                    Toggle(
                        isOn: Binding(
                            get: { coordinator.registry.isEnabled(module.id) },
                            set: { coordinator.registry.setEnabled($0, for: module.id) }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(module.displayName)
                            Text(module.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var storageTab: some View {
        Form {
            Section("默认存储路径") {
                pathRow(
                    title: "下载目录",
                    path: coordinator.preferences.downloadDirectory
                ) { selected in
                    coordinator.preferences.downloadDirectory = selected
                }

                pathRow(
                    title: "截图保存目录",
                    path: coordinator.preferences.screenshotDirectory
                ) { selected in
                    coordinator.preferences.screenshotDirectory = selected
                }
            }
        }
        .formStyle(.grouped)
    }

    private func pathRow(title: String, path: String, onSelect: @escaping (String) -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("选择…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    onSelect(url.path)
                }
            }
        }
    }
}
