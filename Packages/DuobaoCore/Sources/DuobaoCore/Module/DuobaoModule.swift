import Foundation

/// 统一模块标识
public enum DuobaoModuleID: String, CaseIterable, Codable, Sendable, Identifiable {
    case screenshot
    case downloader
    case publisher

    public var id: String { rawValue }
}

/// 所有多宝功能模块必须遵循的统一接口（通用层与功能层的唯一契约）
@MainActor
public protocol DuobaoModule: AnyObject, Identifiable {
    var id: DuobaoModuleID { get }
    var displayName: String { get }
    var subtitle: String { get }
    var systemImage: String { get }
    var capabilities: [String] { get }
    var defaultHotkey: HotkeyDescriptor? { get }

    /// 模块启用时调用
    func activate()
    /// 模块停用或应用退出时调用
    func deactivate()
    /// 打开模块主面板或触发模块主动作
    func openPanel()
    /// 关闭模块面板
    func closePanel()
}
