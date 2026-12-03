import SwiftUI
import UniformTypeIdentifiers

struct MineSettingsBackupView: View {
    @ObservedObject var libraryStore: LibraryStore

    @State private var exportableEntryCount = SettingsBackupService.exportableEntryCount()
    @State private var exportDocument: SettingsBackupDocument?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var pendingImportArchive: SettingsBackupArchive?
    @State private var isConfirmingImport = false
    @State private var statusMessage: String?
    @State private var statusIsError = false

    var body: some View {
        Form {
            Section {
                LabeledContent("可导出设置项") {
                    Text("\(exportableEntryCount) 项")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text("仅备份外观、播放偏好、弹幕、内容过滤、评论与隐私开关等本地设置；不包含登录 Cookie、账号凭证、私信草稿、缓存与播放进度，适合自签或换证重装后快速恢复。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("备份范围")
            }

            Section("备份与恢复") {
                Button {
                    prepareExport()
                } label: {
                    MineSettingsLabel("导出设置备份 (JSON)", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("mine.settings.backup.export")

                Button {
                    isImporting = true
                } label: {
                    MineSettingsLabel("从备份文件恢复", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("mine.settings.backup.import")
            }

            if let statusMessage {
                Section("状态") {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                }
            }
        }
        .tint(libraryStore.appTintColor)
        .formStyle(.grouped)
        .standardPageHorizontalContentMargins()
        .nativeTopScrollEdgeEffect()
        .hiddenInlineNavigationTitle()
        .onAppear {
            exportableEntryCount = SettingsBackupService.exportableEntryCount()
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .json,
            defaultFilename: SettingsBackupService.defaultExportFilename()
        ) { result in
            exportDocument = nil
            switch result {
            case .success:
                statusIsError = false
                statusMessage = "已导出 \(exportableEntryCount) 项设置备份。"
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    statusIsError = true
                    statusMessage = "导出失败：\(error.localizedDescription)"
                }
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImportSelection(result)
        }
        .alert("确认恢复设置备份", isPresented: $isConfirmingImport, presenting: pendingImportArchive) { archive in
            Button("取消", role: .cancel) {
                pendingImportArchive = nil
            }
            Button("覆盖并恢复", role: .destructive) {
                applyImport(archive)
            }
        } message: { archive in
            Text(importConfirmationMessage(for: archive))
        }
    }

    private func prepareExport() {
        do {
            let archive = SettingsBackupService.exportArchive()
            let data = try SettingsBackupService.encodeJSON(archive)
            exportableEntryCount = archive.entries.count
            exportDocument = SettingsBackupDocument(data: data)
            isExporting = true
            statusMessage = nil
        } catch {
            statusIsError = true
            statusMessage = "生成备份失败：\(error.localizedDescription)"
        }
    }

    private func handleImportSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                statusIsError = true
                statusMessage = "选择文件失败：\(error.localizedDescription)"
            }
        case .success(let urls):
            guard let url = urls.first else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let data = try Data(contentsOf: url)
                let archive = try SettingsBackupService.decodeJSON(data)
                pendingImportArchive = archive
                isConfirmingImport = true
                statusMessage = nil
            } catch {
                statusIsError = true
                statusMessage = error.localizedDescription
            }
        }
    }

    private func applyImport(_ archive: SettingsBackupArchive) {
        pendingImportArchive = nil
        do {
            let appliedCount = try SettingsBackupService.importArchive(archive)
            libraryStore.reloadPreferencesFromUserDefaults()
            exportableEntryCount = SettingsBackupService.exportableEntryCount()
            statusIsError = false
            statusMessage = "已恢复 \(appliedCount) 项设置并立即生效。"
        } catch {
            statusIsError = true
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    private func importConfirmationMessage(for archive: SettingsBackupArchive) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let exportedTime = formatter.string(from: archive.exportedAt)
        let eligibleCount = archive.entries.keys.filter(SettingsBackupKeyFilter.isEligibleKey).count
        return "备份时间：\(exportedTime)\n来源版本：v\(archive.appVersion) (\(archive.buildNumber))\n将覆盖当前 \(eligibleCount) 项本地设置（不会影响登录状态）。"
    }
}
