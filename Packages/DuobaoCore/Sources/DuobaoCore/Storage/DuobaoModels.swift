import Foundation
import Observation
import SwiftData

// MARK: - SwiftData Entities

@Model
public final class DownloadTaskEntity {
    @Attribute(.unique) public var taskID: UUID
    public var urlString: String
    public var fileName: String
    public var destinationPath: String
    public var totalBytes: Int64
    public var downloadedBytes: Int64
    public var statusRawValue: String
    public var resumeDataPath: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        taskID: UUID = UUID(),
        urlString: String,
        fileName: String,
        destinationPath: String,
        totalBytes: Int64 = 0,
        downloadedBytes: Int64 = 0,
        statusRawValue: String = "waiting",
        resumeDataPath: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.taskID = taskID
        self.urlString = urlString
        self.fileName = fileName
        self.destinationPath = destinationPath
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.statusRawValue = statusRawValue
        self.resumeDataPath = resumeDataPath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

@Model
public final class PublishRecordEntity {
    @Attribute(.unique) public var recordID: UUID
    public var title: String
    public var bodyMarkdown: String
    public var targetPlatforms: [String]
    public var resultSummary: String
    public var publishedAt: Date

    public init(
        recordID: UUID = UUID(),
        title: String,
        bodyMarkdown: String,
        targetPlatforms: [String],
        resultSummary: String,
        publishedAt: Date = Date()
    ) {
        self.recordID = recordID
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.targetPlatforms = targetPlatforms
        self.resultSummary = resultSummary
        self.publishedAt = publishedAt
    }
}

@Model
public final class ScreenshotHistoryEntity {
    @Attribute(.unique) public var itemID: UUID
    public var filePath: String
    public var width: Int
    public var height: Int
    public var createdAt: Date

    public init(
        itemID: UUID = UUID(),
        filePath: String,
        width: Int,
        height: Int,
        createdAt: Date = Date()
    ) {
        self.itemID = itemID
        self.filePath = filePath
        self.width = width
        self.height = height
        self.createdAt = createdAt
    }
}

// MARK: - ModelContainer Factory

public enum DuobaoStorage {
    public static func makeModelContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([
            DownloadTaskEntity.self,
            PublishRecordEntity.self,
            ScreenshotHistoryEntity.self
        ])
        let configuration = ModelConfiguration(
            "DuobaoStore",
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

// MARK: - App Preferences

public enum AppearanceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

@MainActor
@Observable
public final class AppPreferences {
    private let defaults: UserDefaults

    private enum Keys {
        static let showDockIcon = "duobao.showDockIcon"
        static let launchAtLogin = "duobao.launchAtLogin"
        static let appearanceMode = "duobao.appearanceMode"
        static let downloadDirectory = "duobao.downloadDirectory"
        static let screenshotDirectory = "duobao.screenshotDirectory"
        static let disabledModules = "duobao.disabledModules"
        static let customHotkeys = "duobao.customHotkeys"
    }

    public var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: Keys.showDockIcon) }
    }

    public var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Keys.launchAtLogin) }
    }

    public var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode) }
    }

    public var downloadDirectory: String {
        didSet { defaults.set(downloadDirectory, forKey: Keys.downloadDirectory) }
    }

    public var screenshotDirectory: String {
        didSet { defaults.set(screenshotDirectory, forKey: Keys.screenshotDirectory) }
    }

    public var disabledModuleIDs: Set<DuobaoModuleID> {
        didSet {
            let rawValues = disabledModuleIDs.map(\.rawValue).sorted()
            defaults.set(rawValues, forKey: Keys.disabledModules)
        }
    }

    public var customHotkeys: [DuobaoModuleID: HotkeyDescriptor] {
        didSet {
            let encoded = Dictionary(uniqueKeysWithValues: customHotkeys.map { ($0.key.rawValue, $0.value) })
            if let data = try? JSONEncoder().encode(encoded) {
                defaults.set(data, forKey: Keys.customHotkeys)
            }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.showDockIcon = defaults.object(forKey: Keys.showDockIcon) as? Bool ?? false
        self.launchAtLogin = defaults.object(forKey: Keys.launchAtLogin) as? Bool ?? false

        if let rawAppearance = defaults.string(forKey: Keys.appearanceMode),
           let mode = AppearanceMode(rawValue: rawAppearance) {
            self.appearanceMode = mode
        } else {
            self.appearanceMode = .system
        }

        let defaultDownloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Downloads"
        let defaultDesktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Desktop"

        self.downloadDirectory = defaults.string(forKey: Keys.downloadDirectory) ?? defaultDownloads
        self.screenshotDirectory = defaults.string(forKey: Keys.screenshotDirectory) ?? defaultDesktop

        let rawDisabled = defaults.stringArray(forKey: Keys.disabledModules) ?? []
        self.disabledModuleIDs = Set(rawDisabled.compactMap(DuobaoModuleID.init(rawValue:)))

        if let data = defaults.data(forKey: Keys.customHotkeys),
           let decoded = try? JSONDecoder().decode([String: HotkeyDescriptor].self, from: data) {
            var map: [DuobaoModuleID: HotkeyDescriptor] = [:]
            for (k, v) in decoded {
                if let id = DuobaoModuleID(rawValue: k) {
                    map[id] = v
                }
            }
            self.customHotkeys = map
        } else {
            self.customHotkeys = [:]
        }
    }

    public func hotkey(for module: any DuobaoModule) -> HotkeyDescriptor? {
        customHotkeys[module.id] ?? module.defaultHotkey
    }

    public func resetHotkey(for moduleID: DuobaoModuleID) {
        customHotkeys.removeValue(forKey: moduleID)
    }
}
