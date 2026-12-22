import Carbon
import Foundation

/// 全局快捷键描述（基于 Carbon 键码与修饰键）
public struct HotkeyDescriptor: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// 截图模块默认快捷键：Control + Option + Command + S
    public static let defaultScreenshot = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_S),
        modifiers: UInt32(controlKey | optionKey | cmdKey)
    )

    /// 人类可读的快捷键展示，如 ⌃⌥⌘S
    public var displayString: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        result += Self.keyName(for: keyCode)
        return result
    }

    private static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Escape: return "⎋"
        default: return "Key(\(keyCode))"
        }
    }
}

/// 基于 Carbon RegisterEventHotKey 的全局热键管理器（不依赖辅助功能权限）
@MainActor
public final class HotkeyManager {
    private static let signature: OSType = 0x4442_484B // 'DBHK'

    private struct Registration {
        let hotKeyRef: EventHotKeyRef
        let moduleID: DuobaoModuleID
        let action: @MainActor () -> Void
    }

    private var eventHandlerRef: EventHandlerRef?
    private var nextID: UInt32 = 1
    private var registrationsByNumericID: [UInt32: Registration] = [:]
    private var numericIDByModule: [DuobaoModuleID: UInt32] = [:]

    public init() {
        installEventHandlerIfNeeded()
    }

    deinit {
        // Hotkeys are explicitly unregistered via unregisterAll() on app termination
    }

    @discardableResult
    public func register(
        _ descriptor: HotkeyDescriptor,
        for moduleID: DuobaoModuleID,
        action: @escaping @MainActor () -> Void
    ) -> Bool {
        unregister(for: moduleID)

        let numericID = nextID
        nextID &+= 1

        var hotKeyRef: EventHotKeyRef?
        let eventHotKeyID = EventHotKeyID(signature: Self.signature, id: numericID)
        let status = RegisterEventHotKey(
            descriptor.keyCode,
            descriptor.modifiers,
            eventHotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr, let hotKeyRef else {
            return false
        }

        registrationsByNumericID[numericID] = Registration(
            hotKeyRef: hotKeyRef,
            moduleID: moduleID,
            action: action
        )
        numericIDByModule[moduleID] = numericID
        return true
    }

    public func unregister(for moduleID: DuobaoModuleID) {
        guard let numericID = numericIDByModule.removeValue(forKey: moduleID),
              let registration = registrationsByNumericID.removeValue(forKey: numericID) else {
            return
        }
        UnregisterEventHotKey(registration.hotKeyRef)
    }

    public func unregisterAll() {
        for (_, registration) in registrationsByNumericID {
            UnregisterEventHotKey(registration.hotKeyRef)
        }
        registrationsByNumericID.removeAll()
        numericIDByModule.removeAll()
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }

            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotkeyManager.signature else {
                return noErr
            }

            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated {
                manager.handleHotKey(id: hotKeyID.id)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        registrationsByNumericID[id]?.action()
    }
}
