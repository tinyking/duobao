import Foundation
import Observation

/// 模块注册与调度中心：主应用仅通过此中心感知模块，不耦合具体模块实现
@MainActor
@Observable
public final class ModuleRegistry {
    public private(set) var modules: [any DuobaoModule] = []
    public let preferences: AppPreferences

    public var onModuleEnabledChanged: ((any DuobaoModule, Bool) -> Void)?

    public init(preferences: AppPreferences) {
        self.preferences = preferences
    }

    public func register(_ module: any DuobaoModule) {
        guard !modules.contains(where: { $0.id == module.id }) else { return }
        modules.append(module)
        if isEnabled(module.id) {
            module.activate()
        }
    }

    public var enabledModules: [any DuobaoModule] {
        modules.filter { isEnabled($0.id) }
    }

    public func module(for id: DuobaoModuleID) -> (any DuobaoModule)? {
        modules.first { $0.id == id }
    }

    public func isEnabled(_ id: DuobaoModuleID) -> Bool {
        !preferences.disabledModuleIDs.contains(id)
    }

    public func setEnabled(_ enabled: Bool, for id: DuobaoModuleID) {
        if enabled {
            preferences.disabledModuleIDs.remove(id)
        } else {
            preferences.disabledModuleIDs.insert(id)
        }
        guard let module = module(for: id) else { return }
        if enabled {
            module.activate()
        } else {
            module.closePanel()
            module.deactivate()
        }
        onModuleEnabledChanged?(module, enabled)
    }

    public func openPanel(for id: DuobaoModuleID) {
        guard isEnabled(id), let module = module(for: id) else { return }
        module.openPanel()
    }

    public func closeAllPanels() {
        for module in modules {
            module.closePanel()
        }
    }

    public func deactivateAll() {
        for module in modules {
            module.closePanel()
            module.deactivate()
        }
    }
}
