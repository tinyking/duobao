import Carbon
import Foundation
import SwiftData
import Testing
@testable import DuobaoCore

@MainActor
private final class MockModule: DuobaoModule {
    let id: DuobaoModuleID
    let displayName: String
    let subtitle: String = "测试模块"
    let systemImage: String = "star"
    let capabilities: [String] = ["能力 A"]
    let defaultHotkey: HotkeyDescriptor? = nil

    var activateCount = 0
    var deactivateCount = 0
    var openCount = 0
    var closeCount = 0

    init(id: DuobaoModuleID, displayName: String) {
        self.id = id
        self.displayName = displayName
    }

    func activate() { activateCount += 1 }
    func deactivate() { deactivateCount += 1 }
    func openPanel() { openCount += 1 }
    func closePanel() { closeCount += 1 }
}

@Suite("DuobaoCore Tests")
struct DuobaoCoreTests {
    @Test("Default screenshot hotkey formats as ⌃⌥⌘S")
    func defaultScreenshotHotkeyDisplay() {
        let hotkey = HotkeyDescriptor.defaultScreenshot
        #expect(hotkey.displayString == "⌃⌥⌘S")
        #expect(hotkey.keyCode == UInt32(kVK_ANSI_S))
    }

    @Test("ModuleRegistry enables, disables, and dispatches modules")
    @MainActor
    func moduleRegistryLifecycle() {
        let suiteName = "com.yourname.duobao.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let registry = ModuleRegistry(preferences: preferences)

        let screenshot = MockModule(id: .screenshot, displayName: "截图")
        let downloader = MockModule(id: .downloader, displayName: "下载")

        registry.register(screenshot)
        registry.register(downloader)

        #expect(registry.modules.count == 2)
        #expect(registry.enabledModules.count == 2)
        #expect(screenshot.activateCount == 1)

        registry.setEnabled(false, for: .downloader)
        #expect(registry.isEnabled(.downloader) == false)
        #expect(registry.enabledModules.count == 1)
        #expect(downloader.deactivateCount == 1)
        #expect(downloader.closeCount == 1)

        registry.openPanel(for: .downloader)
        #expect(downloader.openCount == 0)

        registry.openPanel(for: .screenshot)
        #expect(screenshot.openCount == 1)
    }

    @Test("SwiftData in-memory ModelContainer initializes all schemas")
    @MainActor
    func swiftDataContainerCreation() throws {
        let container = try DuobaoStorage.makeModelContainer(inMemory: true)
        let context = ModelContext(container)

        let task = DownloadTaskEntity(
            urlString: "https://example.com/archive.zip",
            fileName: "archive.zip",
            destinationPath: "/tmp/archive.zip"
        )
        context.insert(task)
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<DownloadTaskEntity>())
        #expect(fetched.count == 1)
        #expect(fetched.first?.fileName == "archive.zip")
    }
}
