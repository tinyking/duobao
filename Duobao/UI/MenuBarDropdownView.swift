import AppKit
import DuobaoCore
import SwiftUI

/// 菜单栏下拉面板（对应图 5-1）
struct MenuBarDropdownView: View {
    let coordinator: AppCoordinator
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DuobaoTheme.spacingSM) {
            HStack {
                Label("多宝", systemImage: "square.grid.2x2.fill")
                    .font(.headline)
                Spacer()
                Button("主窗口") {
                    onDismiss()
                    coordinator.openLauncherWindow()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            .padding(.horizontal, DuobaoTheme.spacingSM)
            .padding(.top, DuobaoTheme.spacingXS)

            Divider()

            if coordinator.registry.enabledModules.isEmpty {
                Text("暂无已启用模块，请在设置中开启。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(DuobaoTheme.spacingMD)
            } else {
                VStack(spacing: DuobaoTheme.spacingXS) {
                    ForEach(coordinator.registry.enabledModules, id: \.id) { module in
                        moduleRow(for: module)
                    }
                }
            }

            Divider()

            HStack {
                Button {
                    onDismiss()
                    coordinator.openSettingsWindow()
                } label: {
                    Label("设置…", systemImage: "gearshape")
                }
                .buttonStyle(.borderless)

                Spacer()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("退出", systemImage: "power")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, DuobaoTheme.spacingSM)
            .padding(.bottom, DuobaoTheme.spacingXS)
        }
        .padding(DuobaoTheme.spacingSM)
        .frame(width: 280)
    }

    private func moduleRow(for module: any DuobaoModule) -> some View {
        Button {
            onDismiss()
            coordinator.registry.openPanel(for: module.id)
        } label: {
            HStack(spacing: DuobaoTheme.spacingSM) {
                Image(systemName: module.systemImage)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(module.displayName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(module.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let hotkey = coordinator.preferences.hotkey(for: module) {
                    Text(hotkey.displayString)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(DuobaoTheme.spacingSM)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            )
        }
        .buttonStyle(.plain)
    }
}
