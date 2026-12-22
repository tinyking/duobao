import AppKit
import DuobaoCore
import DuobaoDownloader
import DuobaoPublisher
import DuobaoScreenshot
import Observation
import ServiceManagement
import SwiftData
import SwiftUI

/// 主应用协调器：装配所有功能模块、绑定全局热键、管理主窗口与设置窗口
@MainActor
@Observable
final class AppCoordinator {
    let preferences: AppPreferences
    let registry: ModuleRegistry
    let hotkeyManager: HotkeyManager
    let modelContainer: ModelContainer?

    private var launcherWindow: NSWindow?
    private var settingsWindow: NSWindow?

    init() {
        let preferences = AppPreferences()
        self.preferences = preferences
        self.registry = ModuleRegistry(preferences: preferences)
        self.hotkeyManager = HotkeyManager()
        self.modelContainer = try? DuobaoStorage.makeModelContainer()

        registerModules()
        bindModuleLifecycle()
        refreshAllHotkeys()
    }

    private func registerModules() {
        registry.register(ScreenshotModule(preferences: preferences))
        registry.register(DownloaderModule(preferences: preferences))
        registry.register(PublisherModule())
    }

    private func bindModuleLifecycle() {
        registry.onModuleEnabledChanged = { [weak self] _, _ in
            self?.refreshAllHotkeys()
        }
    }

    func refreshAllHotkeys() {
        hotkeyManager.unregisterAll()
        for module in registry.enabledModules {
            if let descriptor = preferences.hotkey(for: module) {
                hotkeyManager.register(descriptor, for: module.id) { [weak self] in
                    self?.registry.openPanel(for: module.id)
                }
            }
        }
    }

    func applySystemPreferences() {
        applyDockIconPolicy()
        applyAppearanceMode()
    }

    func applyDockIconPolicy() {
        let policy: NSApplication.ActivationPolicy = preferences.showDockIcon ? .regular : .accessory
        NSApp.setActivationPolicy(policy)
    }

    func applyAppearanceMode() {
        switch preferences.appearanceMode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func updateLaunchAtLogin(_ enabled: Bool) {
        preferences.launchAtLogin = enabled
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // 个人本地未签名/开发态运行可能会拒绝注册，保持容错
        }
    }

    func openLauncherWindow() {
        if let window = launcherWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 460),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "多宝"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(
            rootView: LauncherWindowView(coordinator: self)
        )
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.launcherWindow = window
    }

    func openSettingsWindow() {
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "多宝设置"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(
            rootView: SettingsView(coordinator: self)
        )
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }

    func shutdown() {
        hotkeyManager.unregisterAll()
        registry.deactivateAll()
    }
}
