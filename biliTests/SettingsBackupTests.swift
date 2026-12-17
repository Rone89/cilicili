import UniformTypeIdentifiers
import XCTest

@testable import bili

final class SettingsBackupTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "cc.bili.tests.settingsBackup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }
    func testKeyFilterIncludesPreferencesAndBlocksCredentialsAndCaches() {
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey("cc.bili.appearance.mode.v1"))
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey("cc.bili.playback.sponsorBlockEnabled.v1"))
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey("cc.bili.playback.historySyncThresholdSeconds.v1"))
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey("cc.bili.playback.cdnProbeRefreshPolicy.v1"))
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey("cc.bili.home.blockedUPNames.v1"))
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey("cc.bili.content.blockedCommentKeywords.v1"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("AppleLanguages"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.auth.cookie.v1"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.account.token"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.session.buvid"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.accountMessage.privateDeviceID.v1"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.accountMessage.privateDraft.1.2"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.persisted-wbi-keys.v1"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.playback.cdnProbeSnapshot.v1"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.playback.progressByBVID.v1"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.home.snapshot.recommend.guest-false"))
        XCTAssertFalse(SettingsBackupKeyFilter.isEligibleKey("cc.bili.appearance.tintColorDefaultToneMigration.v2"))
    }
    func testRoundTripPreservesAllSupportedTypesIncludingBoolVsInt() throws {
        let (sourceDefaults, sourceSuite) = makeIsolatedDefaults()
        let (destDefaults, destSuite) = makeIsolatedDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            destDefaults.removePersistentDomain(forName: destSuite)
        }
        let payloadData = Data([0x01, 0x02, 0xAB])
        sourceDefaults.set(true, forKey: "cc.bili.playback.sponsorBlockEnabled.v1")
        sourceDefaults.set(false, forKey: "cc.bili.privacy.incognitoModeEnabled.v1")
        sourceDefaults.set(1, forKey: "cc.bili.playback.preferredVideoQuality.v1")
        sourceDefaults.set(1.25, forKey: "cc.bili.playback.defaultPlaybackRate.v1")
        sourceDefaults.set("dark", forKey: "cc.bili.appearance.mode.v1")
        sourceDefaults.set(["ad", "promo"], forKey: "cc.bili.content.blockedCommentKeywords.v1")
        sourceDefaults.set([10, 20], forKey: "cc.bili.test.intArray.v1")
        sourceDefaults.set(["123": "Tester"], forKey: "cc.bili.home.blockedUPNames.v1")
        sourceDefaults.set(payloadData, forKey: "cc.bili.test.binary.v1")
        let archive = SettingsBackupService.exportArchive(from: sourceDefaults, appVersion: "2.0", buildNumber: "345")
        XCTAssertEqual(archive.entries["cc.bili.playback.sponsorBlockEnabled.v1"], .bool(true))
        XCTAssertEqual(archive.entries["cc.bili.privacy.incognitoModeEnabled.v1"], .bool(false))
        XCTAssertEqual(archive.entries["cc.bili.playback.preferredVideoQuality.v1"], .int(1))
        XCTAssertEqual(archive.entries["cc.bili.playback.defaultPlaybackRate.v1"], .double(1.25))
        XCTAssertEqual(archive.entries["cc.bili.appearance.mode.v1"], .string("dark"))
        let json = try SettingsBackupService.encodeJSON(archive)
        let decoded = try SettingsBackupService.decodeJSON(json)
        let appliedCount = try SettingsBackupService.importArchive(decoded, into: destDefaults)
        XCTAssertEqual(appliedCount, 9)
        XCTAssertEqual(destDefaults.object(forKey: "cc.bili.playback.sponsorBlockEnabled.v1") as? Bool, true)
        XCTAssertEqual(destDefaults.object(forKey: "cc.bili.privacy.incognitoModeEnabled.v1") as? Bool, false)
        XCTAssertEqual(destDefaults.object(forKey: "cc.bili.playback.preferredVideoQuality.v1") as? Int, 1)
        XCTAssertEqual(destDefaults.object(forKey: "cc.bili.playback.defaultPlaybackRate.v1") as? Double, 1.25)
        XCTAssertEqual(destDefaults.string(forKey: "cc.bili.appearance.mode.v1"), "dark")
        XCTAssertEqual(destDefaults.stringArray(forKey: "cc.bili.content.blockedCommentKeywords.v1"), ["ad", "promo"])
        XCTAssertEqual(destDefaults.array(forKey: "cc.bili.test.intArray.v1") as? [Int], [10, 20])
        XCTAssertEqual(
            destDefaults.dictionary(forKey: "cc.bili.home.blockedUPNames.v1") as? [String: String], ["123": "Tester"])
        XCTAssertEqual(destDefaults.data(forKey: "cc.bili.test.binary.v1"), payloadData)
    }
    func testImportRejectsTamperedCredentialKeysAndUnsupportedSchema() throws {
        let (destDefaults, destSuite) = makeIsolatedDefaults()
        defer { destDefaults.removePersistentDomain(forName: destSuite) }
        let tamperedArchive = SettingsBackupArchive(
            schemaVersion: 1, exportedAt: Date(), appVersion: "2.0", buildNumber: "345",
            entries: [
                "cc.bili.appearance.mode.v1": .string("light"), "cc.bili.auth.cookie.v1": .string("SESSDATA=evil"),
            ])
        let applied = try SettingsBackupService.importArchive(tamperedArchive, into: destDefaults)
        XCTAssertEqual(applied, 1)
        XCTAssertEqual(destDefaults.string(forKey: "cc.bili.appearance.mode.v1"), "light")
        XCTAssertNil(destDefaults.object(forKey: "cc.bili.auth.cookie.v1"))
        let futureArchive = SettingsBackupArchive(
            schemaVersion: 999, exportedAt: Date(), appVersion: "9.0", buildNumber: "999",
            entries: ["cc.bili.appearance.mode.v1": .string("dark")])
        XCTAssertThrowsError(try SettingsBackupService.importArchive(futureArchive, into: destDefaults)) { error in
            XCTAssertEqual(error as? SettingsBackupServiceError, .unsupportedSchemaVersion(999))
        }
    }
    @MainActor func testSponsorBlockToggleAndReloadPreferencesFromUserDefaults() throws {
        let (sourceDefaults, sourceSuite) = makeIsolatedDefaults()
        let (destDefaults, destSuite) = makeIsolatedDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            destDefaults.removePersistentDomain(forName: destSuite)
        }
        let sourceStore = LibraryStore(userDefaults: sourceDefaults)
        XCTAssertTrue(sourceStore.sponsorBlockEnabled)
        sourceStore.setSponsorBlockEnabled(false)
        sourceStore.setDefaultPlaybackRate(1.5)
        sourceStore.setIncognitoModeEnabled(true)
        sourceStore.addBlockedCommentKeyword("剧透")
        let archive = SettingsBackupService.exportArchive(from: sourceDefaults)
        let destStore = LibraryStore(userDefaults: destDefaults)
        XCTAssertTrue(destStore.sponsorBlockEnabled)
        XCTAssertEqual(destStore.defaultPlaybackRate, 1.0)
        XCTAssertFalse(destStore.incognitoModeEnabled)
        try SettingsBackupService.importArchive(archive, into: destDefaults)
        destStore.reloadPreferencesFromUserDefaults()
        XCTAssertFalse(destStore.sponsorBlockEnabled)
        XCTAssertEqual(destStore.defaultPlaybackRate, 1.5)
        XCTAssertTrue(destStore.incognitoModeEnabled)
        XCTAssertEqual(destStore.blockedCommentKeywords, ["剧透"])
    }
    @MainActor func testSponsorBlockServerMigrationAndExtendedSettingsBackupRoundTrip() throws {
        XCTAssertEqual(
            SponsorBlockServerPolicy.resolveServerURL("https://www.bsbsb.top"),
            SponsorBlockServerPolicy.defaultBaseURL)
        XCTAssertEqual(
            SponsorBlockServerPolicy.resolveServerURL("https://bsbsb.top/api/"),
            SponsorBlockServerPolicy.defaultBaseURL)
        XCTAssertEqual(
            SponsorBlockServerPolicy.normalizeServerURL("https://custom.sb.example")?.absoluteString,
            "https://custom.sb.example/api")
        XCTAssertNil(SponsorBlockServerPolicy.normalizeServerURL("ftp://invalid.example"))

        let (sourceDefaults, sourceSuite) = makeIsolatedDefaults()
        let (destDefaults, destSuite) = makeIsolatedDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            destDefaults.removePersistentDomain(forName: destSuite)
        }
        sourceDefaults.set("https://www.bsbsb.top", forKey: "cc.bili.playback.sponsorBlockServerURL.v1")
        let sourceStore = LibraryStore(userDefaults: sourceDefaults)
        XCTAssertEqual(sourceStore.sponsorBlockServerURL, "")
        XCTAssertEqual(sourceStore.sponsorBlockConfig.resolvedServerURL, SponsorBlockServerPolicy.defaultBaseURL)

        sourceStore.setSponsorBlockDataSourceMode(.localOnly)
        sourceStore.setSponsorBlockServerURL("https://my-sb.example.com")
        sourceStore.setSponsorBlockCategory(.filler, isEnabled: true)
        sourceStore.setSponsorBlockCategory(.intro, isEnabled: false)
        sourceStore.setSponsorBlockLocalDanmakuEnabled(false)
        sourceStore.setSponsorBlockLocalSubtitlesEnabled(false)

        let archive = SettingsBackupService.exportArchive(from: sourceDefaults)
        let destStore = LibraryStore(userDefaults: destDefaults)
        try SettingsBackupService.importArchive(archive, into: destDefaults)
        destStore.reloadPreferencesFromUserDefaults()

        XCTAssertEqual(destStore.sponsorBlockDataSourceMode, .localOnly)
        XCTAssertEqual(destStore.sponsorBlockServerURL, "https://my-sb.example.com/api")
        XCTAssertTrue(destStore.sponsorBlockEnabledCategories.contains(.filler))
        XCTAssertFalse(destStore.sponsorBlockEnabledCategories.contains(.intro))
        XCTAssertTrue(destStore.sponsorBlockLocalChaptersEnabled)
        XCTAssertTrue(destStore.sponsorBlockLocalCommentsEnabled)
        XCTAssertFalse(destStore.sponsorBlockLocalDanmakuEnabled)
        XCTAssertFalse(destStore.sponsorBlockLocalSubtitlesEnabled)
    }

    func testAllowedImportContentTypesCoversJSONTextDataAndDynamicFilesWhileKeepingFoldersBrowsable() {
        let allowed = SettingsBackupService.allowedImportContentTypes
        XCTAssertTrue(allowed.contains(.json))
        XCTAssertTrue(allowed.contains(.plainText))
        XCTAssertTrue(allowed.contains(.utf8PlainText))
        XCTAssertTrue(allowed.contains(.text))
        XCTAssertTrue(allowed.contains(.data))
        XCTAssertFalse(allowed.contains(.content))
        XCTAssertFalse(allowed.contains(.folder))
        XCTAssertFalse(allowed.contains(.directory))
        XCTAssertFalse(allowed.contains(.item))

        for type in allowed {
            XCTAssertFalse(UTType.folder.conforms(to: type), "Folder must not conform to \(type.identifier)")
            XCTAssertFalse(UTType.directory.conforms(to: type), "Directory must not conform to \(type.identifier)")
        }

        let probeTypes: [UTType] = [
            .json,
            UTType(filenameExtension: "json"),
            .plainText,
            .utf8PlainText,
            .data,
            UTType(filenameExtension: "ccbackup"),
        ].compactMap { $0 }

        for probe in probeTypes {
            XCTAssertTrue(
                allowed.contains(where: { probe.conforms(to: $0) }),
                "\(probe.identifier) should be selectable via allowedImportContentTypes"
            )
        }

        XCTAssertEqual(SettingsBackupDocument.writableContentTypes, [.json])
        XCTAssertEqual(SettingsBackupDocument.readableContentTypes, allowed)
        XCTAssertEqual(DailyPicksBackupJSONDocument.writableContentTypes, [.json])
        XCTAssertEqual(DailyPicksBackupJSONDocument.readableContentTypes, allowed)
    }

    func testDefaultExportFilenameHasJSONExtensionWithoutDoubling() {
        let name = SettingsBackupService.defaultExportFilename(date: Date(timeIntervalSince1970: 1_765_900_800))
        XCTAssertTrue(name.hasPrefix("ccswift-settings-"))
        XCTAssertTrue(name.hasSuffix(".json"))
        XCTAssertFalse(name.hasSuffix(".json.json"))
        XCTAssertEqual(
            URL(fileURLWithPath: "/tmp").appendingPathComponent(name, conformingTo: .json).lastPathComponent,
            name
        )
    }

    func testDecodeJSONAndReadBackupDataHandleBOMExtensionlessFilesAndInvalidJSON() throws {
        let (sourceDefaults, sourceSuite) = makeIsolatedDefaults()
        let (destDefaults, destSuite) = makeIsolatedDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            destDefaults.removePersistentDomain(forName: destSuite)
        }

        sourceDefaults.set("dark", forKey: "cc.bili.appearance.mode.v1")
        let archive = SettingsBackupService.exportArchive(from: sourceDefaults, appVersion: "2.2.2", buildNumber: "1029")
        let jsonData = try SettingsBackupService.encodeJSON(archive)
        let bomPrefixedData = Data([0xEF, 0xBB, 0xBF]) + jsonData

        let decodedFromBOM = try SettingsBackupService.decodeJSON(bomPrefixedData)
        XCTAssertEqual(decodedFromBOM.entries["cc.bili.appearance.mode.v1"], .string("dark"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SettingsBackupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let jsonFileURL = tempDir.appendingPathComponent("ccswift-settings-test.json")
        let extensionlessFileURL = tempDir.appendingPathComponent("ccswift-settings-legacy")
        try jsonData.write(to: jsonFileURL)
        try bomPrefixedData.write(to: extensionlessFileURL)

        let readJSON = try SettingsBackupService.readBackupData(from: jsonFileURL)
        let decodedJSONFile = try SettingsBackupService.decodeJSON(readJSON)
        XCTAssertEqual(decodedJSONFile.entries["cc.bili.appearance.mode.v1"], .string("dark"))

        let readLegacy = try SettingsBackupService.readBackupData(from: extensionlessFileURL)
        let decodedLegacyFile = try SettingsBackupService.decodeJSON(readLegacy)
        let applied = try SettingsBackupService.importArchive(decodedLegacyFile, into: destDefaults)
        XCTAssertEqual(applied, 1)
        XCTAssertEqual(destDefaults.string(forKey: "cc.bili.appearance.mode.v1"), "dark")

        XCTAssertThrowsError(try SettingsBackupService.decodeJSON(Data("not json".utf8))) { error in
            guard case SettingsBackupServiceError.invalidJSON = error else {
                XCTFail("Expected invalidJSON error, got \(error)")
                return
            }
        }

        let dailyArchive = DailyPicksBackupArchive(
            formatVersion: DailyPicksBackupArchive.currentFormatVersion,
            exportedAt: Date(timeIntervalSince1970: 1_765_900_800),
            appVersion: "2.2.2",
            negativeFeedback: .empty,
            userPreferences: .empty,
            statSnapshots: [:],
            videoTagCache: [:],
            archivedHistorySignals: [],
            weeklyReports: [],
            lastViewedWeeklyReportKey: nil
        )
        let dailyBOMData = Data([0xEF, 0xBB, 0xBF]) + (try dailyArchive.encodeJSONData())
        let decodedDaily = try DailyPicksBackupArchive.decodeJSONData(dailyBOMData)
        XCTAssertEqual(decodedDaily.appVersion, "2.2.2")
    }

    func testLocalBackupSaveListDeduplicateAndDeleteSeparatesSettingsAndDailyPicks() throws {
        let tempDocs = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalBackupDocs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDocs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDocs) }

        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("dark", forKey: "cc.bili.appearance.mode.v1")
        let settingsData = try SettingsBackupService.encodeJSON(
            SettingsBackupService.exportArchive(from: defaults, appVersion: "2.2.2", buildNumber: "1032")
        )

        let saved1 = try SettingsBackupService.saveLocalBackup(
            data: settingsData,
            filename: "ccswift-settings-20261218-0230.json",
            baseDocumentsURL: tempDocs
        )
        let saved2 = try SettingsBackupService.saveLocalBackup(
            data: settingsData,
            filename: "ccswift-settings-20261218-0230.json",
            baseDocumentsURL: tempDocs
        )
        XCTAssertEqual(saved1.lastPathComponent, "ccswift-settings-20261218-0230.json")
        XCTAssertEqual(saved2.lastPathComponent, "ccswift-settings-20261218-0230-2.json")

        let rootLegacySettings = tempDocs.appendingPathComponent("ccswift-settings-legacy")
        try settingsData.write(to: rootLegacySettings)

        let dailyURL = tempDocs.appendingPathComponent("cilicili-daily-picks-backup-2026-12-18.json")
        try Data(#"{"formatVersion":2,"weeklyReports":[]}"#.utf8).write(to: dailyURL)

        let settingsFiles = SettingsBackupService.listLocalBackupFiles(kind: .settings, baseDocumentsURL: tempDocs)
        XCTAssertEqual(settingsFiles.count, 3)
        XCTAssertFalse(settingsFiles.contains(where: { $0.filename == dailyURL.lastPathComponent }))
        XCTAssertTrue(settingsFiles.contains(where: { $0.filename == "ccswift-settings-legacy" && !$0.isInBackupsSubdirectory }))

        let dailyFiles = SettingsBackupService.listLocalBackupFiles(kind: .dailyPicks, baseDocumentsURL: tempDocs)
        XCTAssertEqual(dailyFiles.map(\.filename), ["cilicili-daily-picks-backup-2026-12-18.json"])

        try SettingsBackupService.deleteLocalBackup(at: saved2)
        let afterDelete = SettingsBackupService.listLocalBackupFiles(kind: .settings, baseDocumentsURL: tempDocs)
        XCTAssertEqual(afterDelete.count, 2)
    }

    func testClipboardJSONEncodeDecodeRoundTripAndEmptyError() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("dark", forKey: "cc.bili.appearance.mode.v1")
        let archive = SettingsBackupService.exportArchive(from: defaults, appVersion: "2.2.2", buildNumber: "1032")
        let jsonString = try SettingsBackupService.encodeJSONString(archive)

        let decoded = try SettingsBackupService.decodeJSON(fromText: "\n  \(jsonString)  \n")
        XCTAssertEqual(decoded.entries["cc.bili.appearance.mode.v1"], .string("dark"))

        XCTAssertThrowsError(try SettingsBackupService.decodeJSON(fromText: "   \n ")) { error in
            XCTAssertEqual(
                error as? SettingsBackupServiceError,
                .invalidJSON("剪贴板中没有可恢复的备份文本")
            )
        }
    }

    func testProvisioningBundleIDMismatchDetection() {
        let explicitPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>Entitlements</key><dict>
                <key>application-identifier</key><string>G933USCY46.app.bamboo2779.brussels691</string>
            </dict>
        </dict></plist>
        """
        let wrappedData = Data([0x30, 0x82, 0x01]) + Data(explicitPlist.utf8) + Data([0x00, 0x01])

        let mismatch = SettingsBackupService.parseProvisioningBundleIDMismatch(
            provisioningData: wrappedData,
            bundleIdentifier: "nsk-1695.v-team.cn"
        )
        XCTAssertEqual(mismatch?.bundleID, "nsk-1695.v-team.cn")
        XCTAssertEqual(mismatch?.profileAppID, "G933USCY46.app.bamboo2779.brussels691")

        XCTAssertNil(
            SettingsBackupService.parseProvisioningBundleIDMismatch(
                provisioningData: wrappedData,
                bundleIdentifier: "app.bamboo2779.brussels691"
            )
        )

        let wildcardPlist = """
        <plist version="1.0"><dict>
            <key>Entitlements</key><dict>
                <key>application-identifier</key><string>G933USCY46.com.example.*</string>
            </dict>
        </dict></plist>
        """
        XCTAssertNil(
            SettingsBackupService.parseProvisioningBundleIDMismatch(
                provisioningData: Data(wildcardPlist.utf8),
                bundleIdentifier: "com.example.cilicili"
            )
        )
        XCTAssertNotNil(
            SettingsBackupService.parseProvisioningBundleIDMismatch(
                provisioningData: Data(wildcardPlist.utf8),
                bundleIdentifier: "org.other.cilicili"
            )
        )
    }

    func testInfoPlistEnablesFilesAppDocumentSharing() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool, true)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool, true)
    }
}
