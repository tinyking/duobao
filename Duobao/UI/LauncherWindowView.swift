import DuobaoCore
import SwiftUI

/// 主窗口功能启动器（对应图 5-2）
struct LauncherWindowView: View {
    let coordinator: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: DuobaoTheme.spacingLG) {
            header

            HStack(alignment: .top, spacing: DuobaoTheme.spacingMD) {
                ForEach(coordinator.registry.modules, id: \.id) { module in
                    moduleCard(for: module)
                }
            }

            Spacer(minLength: 0)

            footer
        }
        .padding(DuobaoTheme.spacingLG)
        .frame(minWidth: 740, minHeight: 420)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: DuobaoTheme.spacingXS) {
                Text("多宝 · 一格一功能，随手即用")
                    .font(.title2.weight(.semibold))
                Text("所有数据保存在本机，按需启停功能模块。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !PermissionService.hasScreenRecordingPermission {
                Button("授权屏幕录制", systemImage: "exclamationmark.shield") {
                    PermissionService.requestScreenRecordingPermission()
                    PermissionService.openScreenRecordingSettings()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func moduleCard(for module: any DuobaoModule) -> some View {
        let isEnabled = coordinator.registry.isEnabled(module.id)

        return VStack(alignment: .leading, spacing: DuobaoTheme.spacingSM) {
            HStack {
                Image(systemName: module.systemImage)
                    .font(.title2)
                    .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
                Spacer()
                if let hotkey = coordinator.preferences.hotkey(for: module) {
                    Text(hotkey.displayString)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                }
            }

            Text(module.displayName)
                .font(.headline)

            Text(module.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: DuobaoTheme.spacingXS) {
                ForEach(module.capabilities, id: \.self) { point in
                    Label(point, systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: DuobaoTheme.spacingSM)

            Button {
                coordinator.registry.openPanel(for: module.id)
            } label: {
                Text(isEnabled ? "打开\(module.displayName)" : "模块已停用")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!isEnabled)
        }
        .padding(DuobaoTheme.spacingMD)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DuobaoTheme.cornerRadius)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        )
        .opacity(isEnabled ? 1 : 0.6)
    }

    private var footer: some View {
        HStack {
            Text("快捷键提示：随时按下 Esc 可关闭当前浮动面板而不退出多宝。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("打开设置", systemImage: "gearshape") {
                coordinator.openSettingsWindow()
            }
            .buttonStyle(.bordered)
        }
    }
}
