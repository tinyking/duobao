import AppKit
import DuobaoCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()

    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator.applySystemPreferences()
        setupStatusBar()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.shutdown()
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "多宝")
            button.toolTip = "多宝"
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        self.statusItem = item

        popover.behavior = .transient
        popover.contentSize = NSSize(width: 280, height: 320)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarDropdownView(
                coordinator: coordinator,
                onDismiss: { [weak self] in
                    self?.popover.performClose(nil)
                }
            )
        )
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
