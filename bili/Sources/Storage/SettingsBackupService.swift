import CoreFoundation
import Foundation
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum SettingsBackupValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case stringArray([String])
    case intArray([Int])
    case stringDictionary([String: String])
    case data(Data)

    init?(userDefaultsObject object: Any) {
        if let number = object as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
                return
            }
            if CFNumberIsFloatType(number) {
                self = .double(number.doubleValue)
                return
            }
            self = .int(number.intValue)
            return
        }
        if let string = object as? String {
            self = .string(string)
            return
        }
        if let stringArray = object as? [String] {
            self = .stringArray(stringArray)
            return
        }
        if let intArray = object as? [Int] {
            self = .intArray(intArray)
            return
        }
        if let stringDictionary = object as? [String: String] {
            self = .stringDictionary(stringDictionary)
            return
        }
        if let data = object as? Data {
            self = .data(data)
            return
        }
        return nil
    }

    var userDefaultsObject: Any {
        switch self {
        case .bool(let value):
            return value
        case .int(let value):
            return value
        case .double(let value):
            return value
        case .string(let value):
            return value
        case .stringArray(let value):
            return value
        case .intArray(let value):
            return value
        case .stringDictionary(let value):
            return value
        case .data(let value):
            return value
        }
    }
}

nonisolated struct SettingsBackupArchive: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let exportedAt: Date
    let appVersion: String
    let buildNumber: String
    let entries: [String: SettingsBackupValue]
}

nonisolated enum SettingsBackupKeyFilter {
    private static let forbiddenTokens = [
        // 账号、登录态与敏感凭证
        "cookie",
        "token",
        "session",
        "credential",
        "account",
        "auth",
        "buvid",
        "accesskey",
        "wbi",
        "deviceid",
        "draft",
        // 临时缓存、播放进度、诊断与迁移标记
        "cdnprobesnapshot",
        "progressbybvid",
        "watchlater",
        "warmcache",
        "snapshot",
        "selftest",
        "cursor",
        "exposure",
        "migration",
        "performance.sessions",
        "ui-tests",
    ]

    static func isEligibleKey(_ key: String) -> Bool {
        guard key.hasPrefix("cc.bili.") else { return false }
        let lower = key.lowercased()
        return !forbiddenTokens.contains { lower.contains($0) }
    }
}

nonisolated enum SettingsBackupServiceError: LocalizedError, Equatable {
    case unsupportedSchemaVersion(Int)
    case emptyBackup
    case invalidJSON(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version):
            return "不支持的备份格式版本（v\(version)），请更新应用后再试。"
        case .emptyBackup:
            return "备份文件中没有可恢复的有效设置项。"
        case .invalidJSON(let message):
            return "备份文件格式无效：\(message)"
        }
    }
}

nonisolated enum SettingsBackupService {
    static func exportArchive(
        from userDefaults: UserDefaults = .standard,
        appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
        buildNumber: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1",
        exportedAt: Date = Date()
    ) -> SettingsBackupArchive {
        var entries: [String: SettingsBackupValue] = [:]
        for (key, value) in userDefaults.dictionaryRepresentation() {
            guard SettingsBackupKeyFilter.isEligibleKey(key),
                  let backupValue = SettingsBackupValue(userDefaultsObject: value)
            else {
                continue
            }
            entries[key] = backupValue
        }
        return SettingsBackupArchive(
            schemaVersion: SettingsBackupArchive.currentSchemaVersion,
            exportedAt: exportedAt,
            appVersion: appVersion,
            buildNumber: buildNumber,
            entries: entries
        )
    }

    static func exportableEntryCount(in userDefaults: UserDefaults = .standard) -> Int {
        exportArchive(from: userDefaults).entries.count
    }

    static func encodeJSON(_ archive: SettingsBackupArchive) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    static func decodeJSON(_ data: Data) throws -> SettingsBackupArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive: SettingsBackupArchive
        do {
            archive = try decoder.decode(SettingsBackupArchive.self, from: data)
        } catch {
            throw SettingsBackupServiceError.invalidJSON(error.localizedDescription)
        }
        guard (1...SettingsBackupArchive.currentSchemaVersion).contains(archive.schemaVersion) else {
            throw SettingsBackupServiceError.unsupportedSchemaVersion(archive.schemaVersion)
        }
        return archive
    }

    @discardableResult
    static func importArchive(
        _ archive: SettingsBackupArchive,
        into userDefaults: UserDefaults = .standard
    ) throws -> Int {
        guard (1...SettingsBackupArchive.currentSchemaVersion).contains(archive.schemaVersion) else {
            throw SettingsBackupServiceError.unsupportedSchemaVersion(archive.schemaVersion)
        }
        var appliedCount = 0
        for (key, value) in archive.entries where SettingsBackupKeyFilter.isEligibleKey(key) {
            userDefaults.set(value.userDefaultsObject, forKey: key)
            appliedCount += 1
        }
        guard appliedCount > 0 else {
            throw SettingsBackupServiceError.emptyBackup
        }
        return appliedCount
    }

    static func defaultExportFilename(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "ccswift-settings-\(formatter.string(from: date))"
    }
}

struct SettingsBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
