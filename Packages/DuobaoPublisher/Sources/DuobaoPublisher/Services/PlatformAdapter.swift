import AppKit
import DuobaoCore
import Foundation
import Observation

public enum PublishPlatformID: String, CaseIterable, Identifiable, Codable, Sendable {
    case wechatOfficial = "wechat_official"
    case xiaohongshu = "xiaohongshu"
    case zhihu = "zhihu"
    case juejin = "juejin"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wechatOfficial: return "微信公众号"
        case .xiaohongshu: return "小红书"
        case .zhihu: return "知乎"
        case .juejin: return "掘金"
        }
    }

    public var systemImage: String {
        switch self {
        case .wechatOfficial: return "message.badge.filled.fill"
        case .xiaohongshu: return "book.closed"
        case .zhihu: return "questionmark.bubble"
        case .juejin: return "chevron.left.forwardslash.chevron.right"
        }
    }

    public var modeDescription: String {
        "半自动发布（排版复制）"
    }
}

public struct PlatformPublishFeedback: Identifiable, Sendable {
    public let id: PublishPlatformID
    public let succeeded: Bool
    public let message: String

    public init(id: PublishPlatformID, succeeded: Bool, message: String) {
        self.id = id
        self.succeeded = succeeded
        self.message = message
    }
}

/// 自媒体平台状态与半自动发布服务骨架（FR-PB-01 ~ FR-PB-06）
@MainActor
@Observable
public final class PublisherService {
    private let keychain: KeychainService

    public var selectedPlatforms: Set<PublishPlatformID> = [.wechatOfficial, .xiaohongshu]
    public private(set) var feedbackByPlatform: [PublishPlatformID: PlatformPublishFeedback] = [:]

    public init(keychain: KeychainService = KeychainService()) {
        self.keychain = keychain
    }

    public func isAccountConfigured(for platform: PublishPlatformID) -> Bool {
        keychain.hasSecret(for: "platform.\(platform.rawValue)")
    }

    /// 半自动分发：按平台整理排版并写入系统剪贴板，返回逐平台回执
    public func publishSemiAutomatically(title: String, markdownBody: String) {
        let formatted = "# \(title)\n\n\(markdownBody)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)

        feedbackByPlatform.removeAll()
        for platform in selectedPlatforms {
            feedbackByPlatform[platform] = PlatformPublishFeedback(
                id: platform,
                succeeded: true,
                message: "已按「\(platform.displayName)」格式复制到剪贴板，请前往页面粘贴确认"
            )
        }
    }
}
