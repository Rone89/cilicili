import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DailyPicksBackupJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { SettingsBackupService.allowedImportContentTypes }
    static var writableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct DailyPicksWeeklyReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var viewModel: DailyPicksViewModel
    let onOpenOwnerSpace: (VideoOwner) -> Void

    @State private var selectedReportID: String?
    @State private var localBackupFiles: [LocalBackupFileEntry] = []
    @State private var showsClearAllConfirmation = false
    @State private var backupStatusMessage: String?

    private var reports: [DailyPicksWeeklyReport] {
        viewModel.allWeeklyReportsForDisplay
    }

    private var activeReport: DailyPicksWeeklyReport? {
        if let selectedReportID, let matched = reports.first(where: { $0.id == selectedReportID }) {
            return matched
        }
        return viewModel.archivedWeeklyReports.first ?? reports.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if reports.isEmpty {
                        emptyStateCard
                    } else {
                        if reports.count > 1 {
                            weekSelectorStrip
                        }
                        if let report = activeReport {
                            heroSummaryCard(report)
                            kpiGrid(report)
                            weekdayRhythmCard(report)
                            if !report.topRegions.isEmpty {
                                regionsShiftCard(report)
                            }
                            if !report.topTags.isEmpty {
                                tagsShiftCard(report)
                            }
                            if !report.topOwners.isEmpty {
                                ownersCard(report)
                            }
                        }
                    }

                    backupAndManagementSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("每周观看周报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let report = activeReport {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            ShareLink(item: report.shareSummaryText()) {
                                Label("分享文字摘要", systemImage: "doc.text")
                            }
                            Button {
                                shareWeeklyPosterImage(report)
                            } label: {
                                Label("生成周报卡片图片", systemImage: "photo")
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(.primary)
                        }
                        .tint(.primary)
                        .foregroundStyle(.primary)
                        .accessibilityLabel("分享本周周报")
                        .accessibilityIdentifier("dailyPicks.weekly.share")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(.primary)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("dailyPicks.weekly.done")
                }
            }
            .onAppear {
                if selectedReportID == nil {
                    selectedReportID = viewModel.archivedWeeklyReports.first?.id ?? reports.first?.id
                }
                viewModel.markLatestWeeklyReportViewed()
                refreshLocalBackupFiles()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                refreshLocalBackupFiles()
            }
            .confirmationDialog(
                "彻底清空全部本地每日必看数据？",
                isPresented: $showsClearAllConfirmation,
                titleVisibility: .visible
            ) {
                Button("彻底清空（含周报、快照与降权偏好）", role: .destructive) {
                    viewModel.clearAllLocalData()
                    selectedReportID = nil
                    backupStatusMessage = "已清空全部本地每日必看数据"
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("仅删除本机保存的每日必看历史副本、周报、增长快照和降权偏好，不会改动你的 B 站账号数据。")
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(viewModel.sessionStore.isLoggedIn ? "暂无可生成的周报数据" : "登录后自动生成每周观看周报")
                .font(.headline)
                .foregroundStyle(.primary)
            Text(
                viewModel.sessionStore.isLoggedIn
                    ? "当本机采集到你的观看历史后，每周一自动归档上一自然周（周一至周日）的完整周报，保留最近 12 周，并可实时预览本周趋势。"
                    : "登录账号后将在本机分析近 90 天观看记录，自动生成自然周周报与兴趣涨跌对比，所有数据均不出设备。"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var weekSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(reports) { report in
                    let isSelected = activeReport?.id == report.id
                    Button {
                        Haptics.light()
                        selectedReportID = report.id
                    } label: {
                        HStack(spacing: 5) {
                            if report.isInProgressPreview {
                                Image(systemName: "sparkles")
                                    .font(.caption2.weight(.semibold))
                            }
                            Text(report.isInProgressPreview ? "本周预览" : report.displayRange)
                                .font(.footnote.weight(isSelected ? .semibold : .medium))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? softBadgeTextColor : .primary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(
                            isSelected ? appTintColor.opacity(0.14) : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .overlay {
                            if isSelected {
                                Capsule()
                                    .strokeBorder(appTintColor.opacity(0.32), lineWidth: 0.75)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("dailyPicks.weekly.chip.\(report.id)")
                }
            }
        }
    }

    private func heroSummaryCard(_ report: DailyPicksWeeklyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(report.displayRange)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                Text(report.isInProgressPreview ? "本周进行中" : "自然周已归档")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(report.isInProgressPreview ? softBadgeTextColor : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        report.isInProgressPreview ? appTintColor.opacity(0.12) : Color(.tertiarySystemFill),
                        in: Capsule())
                Spacer()
                Text(report.weekKey)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text(report.summaryHeadline)
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if !report.highlights.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(report.highlights, id: \.self) { line in
                        HStack(alignment: .top, spacing: 6) {
                            Circle()
                                .fill(appTintColor)
                                .frame(width: 5, height: 5)
                                .padding(.top, 6)
                            Text(line)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func kpiGrid(_ report: DailyPicksWeeklyReport) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let durationText: String = {
            if report.estimatedWatchMinutes >= 60 {
                return String(format: "%.1f 小时", Double(report.estimatedWatchMinutes) / 60.0)
            }
            return "\(report.estimatedWatchMinutes) 分钟"
        }()
        let countDeltaText: String? = report.watchedCountDelta.flatMap { delta in
            delta == 0 ? "持平" : (delta > 0 ? "+\(delta)" : "\(delta)")
        }
        let completionDeltaText: String? = report.completionRateDelta.flatMap { delta in
            let pct = Int((delta * 100).rounded())
            return pct == 0 ? "持平" : (pct > 0 ? "+\(pct)%" : "\(pct)%")
        }

        return LazyVGrid(columns: columns, spacing: 10) {
            weeklyMetricTile(
                title: "观看视频",
                value: "\(report.watchedVideoCount) 条",
                deltaText: countDeltaText,
                deltaIsPositive: (report.watchedCountDelta ?? 0) >= 0,
                icon: "play.rectangle")
            weeklyMetricTile(
                title: "估算时长",
                value: durationText,
                deltaText: nil,
                deltaIsPositive: true,
                icon: "clock")
            weeklyMetricTile(
                title: "平均完播率",
                value: report.averageCompletionRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                deltaText: completionDeltaText,
                deltaIsPositive: (report.completionRateDelta ?? 0) >= 0,
                icon: "checkmark.circle")
            weeklyMetricTile(
                title: "活跃天数",
                value: "\(report.activeDaysCount) / 7 天",
                deltaText: nil,
                deltaIsPositive: true,
                icon: "calendar")
        }
    }

    private func weeklyMetricTile(
        title: String,
        value: String,
        deltaText: String?,
        deltaIsPositive: Bool,
        icon: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let deltaText {
                    Text(deltaText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(deltaText == "持平" ? Color.secondary : (deltaIsPositive ? Color.green : Color.orange))
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func weekdayRhythmCard(_ report: DailyPicksWeeklyReport) -> some View {
        let labels = ["一", "二", "三", "四", "五", "六", "日"]
        let counts = report.dailyCounts.count == 7 ? report.dailyCounts : Array(repeating: 0, count: 7)
        let maxCount = max(counts.max() ?? 1, 1)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("每日观看节奏", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if let peak = report.peakHourRangeLabel {
                    Text("常看 \(peak)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                ForEach(0..<7, id: \.self) { idx in
                    let count = counts[idx]
                    let ratio = Double(count) / Double(maxCount)
                    let isPeak = count == maxCount && count > 0
                    VStack(spacing: 4) {
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(isPeak ? softBadgeTextColor : .secondary)
                                .monospacedDigit()
                        } else {
                            Text(" ")
                                .font(.caption2)
                        }
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isPeak ? appTintColor : (count > 0 ? appTintColor.opacity(0.38) : Color(.tertiarySystemFill)))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(6, CGFloat(ratio) * 62))
                        Text("周\(labels[idx])")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 98, alignment: .bottom)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func regionsShiftCard(_ report: DailyPicksWeeklyReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("分区占比与涨跌", systemImage: "square.grid.2x2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("对比前一周")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(report.topRegions) { stat in
                HStack(spacing: 10) {
                    Image(systemName: stat.systemImage)
                        .font(.subheadline)
                        .foregroundStyle(appTintColor)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(stat.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            if let delta = stat.shareDelta {
                                let pts = Int((delta * 100).rounded())
                                if pts != 0 {
                                    Text(pts > 0 ? "+\(pts)%" : "\(pts)%")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(pts > 0 ? Color.green : Color.orange)
                                        .monospacedDigit()
                                }
                            }
                            Spacer()
                            Text("\(Int((stat.share * 100).rounded()))% · \(stat.sampleCount) 条")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color(.tertiarySystemFill))
                                Capsule()
                                    .fill(appTintColor)
                                    .frame(width: max(6, geo.size.width * CGFloat(stat.share)))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func tagsShiftCard(_ report: DailyPicksWeeklyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("本周喜好标签", systemImage: "tag")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("含新晋与权重变化")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            DailyPicksWeeklyTagFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(report.topTags) { tag in
                    HStack(spacing: 4) {
                        if tag.isNew {
                            Text("新")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(appTintColor, in: Capsule())
                        }
                        Text(tag.name)
                            .font(.footnote.weight(tag.isRealTag ? .semibold : .medium))
                            .foregroundStyle(tag.isRealTag ? softBadgeTextColor : .primary)
                            .lineLimit(1)
                        if !tag.isNew, let delta = tag.weightDelta, abs(delta) >= 0.12 {
                            Image(systemName: delta > 0 ? "arrow.up.right" : "arrow.down.right")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(delta > 0 ? Color.green : Color.orange)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        tag.isRealTag ? appTintColor.opacity(0.12) : Color(.tertiarySystemFill),
                        in: Capsule())
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func ownersCard(_ report: DailyPicksWeeklyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("本周常看 UP 主", systemImage: "person.2")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            ForEach(Array(report.topOwners.enumerated()), id: \.element.id) { index, owner in
                Button {
                    dismiss()
                    onOpenOwnerSpace(VideoOwner(mid: owner.mid, name: owner.name, face: nil))
                } label: {
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(index < 3 ? softBadgeTextColor : .secondary)
                            .monospacedDigit()
                            .frame(width: 22, height: 22)
                            .background(
                                index < 3 ? appTintColor.opacity(0.14) : Color(.tertiarySystemFill),
                                in: Circle())
                        Text(owner.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if owner.isFollowed {
                            Text("已关注")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(softBadgeTextColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appTintColor.opacity(0.11), in: Capsule())
                        }
                        Spacer(minLength: 4)
                        Text("\(owner.sampleCount) 条")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var backupAndManagementSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("本机周报与画像备份", systemImage: "externaldrive")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            HStack(spacing: 10) {
                Button {
                    exportDailyPicksBackup()
                } label: {
                    Label("导出 JSON", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dailyPicks.weekly.export")

                Button {
                    openDailyPicksFilePicker()
                } label: {
                    Label("导入恢复", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dailyPicks.weekly.import")
            }

            HStack(spacing: 10) {
                Button {
                    copyDailyPicksBackupToClipboard()
                } label: {
                    Label("复制 JSON", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dailyPicks.weekly.copy")

                Button {
                    importDailyPicksFromClipboard()
                } label: {
                    Label("剪贴板恢复", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dailyPicks.weekly.importClipboard")
            }

            if !localBackupFiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("应用「文件」目录备份（点击直接恢复）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    ForEach(localBackupFiles.prefix(5)) { entry in
                        Button {
                            importLocalDailyPicksBackup(entry)
                        } label: {
                            HStack(spacing: 8) {
                                Text(entry.filename)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(ByteCountFormatter.string(fromByteCount: entry.fileSizeBytes, countStyle: .file))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let backupStatusMessage {
                Text(backupStatusMessage)
                    .font(.caption)
                    .foregroundStyle(softBadgeTextColor)
            }

            Button(role: .destructive) {
                showsClearAllConfirmation = true
            } label: {
                Text("彻底清空全部本机每日必看数据")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 40)
            }
            .buttonStyle(.plain)

            Text("周报保留最近 12 个自然周并自动在每周首次打开时归档。导出文件为未加密纯文本 JSON（含本机历史副本、画像与周报），请仅保存在个人可信位置。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func shareWeeklyPosterImage(_ report: DailyPicksWeeklyReport) {
        let poster = DailyPicksWeeklyPosterCard(
            report: report,
            accentColor: appTintColor,
            isDarkMode: colorScheme == .dark)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3.0
        guard let image = renderer.uiImage else {
            backupStatusMessage = "生成周报卡片图片失败，请重试"
            return
        }
        guard let root = UIApplication.shared.playbackDetailForegroundKeyWindow?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController, !next.isBeingDismissed {
            presenter = next
        }
        let controller = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX, y: presenter.view.bounds.minY + 60, width: 1, height: 1)
            popover.permittedArrowDirections = .up
        }
        Haptics.success()
        presenter.present(controller, animated: true)
    }

    private func refreshLocalBackupFiles() {
        localBackupFiles = SettingsBackupService.listLocalBackupFiles(kind: .dailyPicks)
    }

    private func exportDailyPicksBackup() {
        do {
            let data = try viewModel.exportBackupJSONData()
            let filename = "cilicili-daily-picks-backup-\(DailyPicksDayKey.string()).json"
            let savedURL = try SettingsBackupService.saveLocalBackup(data: data, filename: filename)
            refreshLocalBackupFiles()
            Haptics.success()
            backupStatusMessage = "已导出并保存每日必看备份至「我的 iPhone → cilicili → Backups」"
            BackupDocumentPickerPresenter.shared.presentShareExport(fileURL: savedURL)
        } catch {
            backupStatusMessage = "生成备份失败：\(error.localizedDescription)"
        }
    }

    private func copyDailyPicksBackupToClipboard() {
        do {
            let data = try viewModel.exportBackupJSONData()
            UIPasteboard.general.string = String(decoding: data, as: UTF8.self)
            Haptics.success()
            backupStatusMessage = "已复制每日必看备份 JSON 到剪贴板"
        } catch {
            backupStatusMessage = "复制备份失败：\(error.localizedDescription)"
        }
    }

    private func openDailyPicksFilePicker() {
        BackupDocumentPickerPresenter.shared.presentImportPicker { outcome in
            switch outcome {
            case .cancelled:
                break
            case .failed(let error):
                backupStatusMessage = "导入失败：\(error.localizedDescription)"
            case .data(let data, _):
                handleImportedBackupData(data)
            }
        }
    }

    private func importDailyPicksFromClipboard() {
        let trimmed = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            backupStatusMessage = "剪贴板中没有可恢复的备份文本"
            return
        }
        handleImportedBackupData(Data(trimmed.utf8))
    }

    private func importLocalDailyPicksBackup(_ entry: LocalBackupFileEntry) {
        do {
            let data = try Data(contentsOf: entry.url)
            handleImportedBackupData(data)
        } catch {
            backupStatusMessage = "读取备份失败：\(error.localizedDescription)"
        }
    }

    private func handleImportedBackupData(_ data: Data) {
        do {
            let summary = try viewModel.importBackupJSONData(data)
            selectedReportID = viewModel.archivedWeeklyReports.first?.id ?? reports.first?.id
            Haptics.success()
            backupStatusMessage =
                "恢复成功：\(summary.weeklyReportCount) 份周报 · \(summary.historySignalCount) 条历史 · \(summary.snapshotBVIDCount) 条快照"
        } catch {
            backupStatusMessage = "导入失败：文件格式不兼容或已损坏"
        }
    }
}

private struct DailyPicksWeeklyTagFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 320
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
        return CGSize(width: maxWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
    }
}

/// Self-contained Apple-card poster view rendered via `ImageRenderer` at 3x Retina scale for sharing.
private struct DailyPicksWeeklyPosterCard: View {
    let report: DailyPicksWeeklyReport
    let accentColor: Color
    let isDarkMode: Bool

    var body: some View {
        let surfaceBG = isDarkMode ? Color(white: 0.11) : Color(white: 0.97)
        let cardBG = isDarkMode ? Color(white: 0.16) : Color.white
        let primaryText = isDarkMode ? Color.white : Color(white: 0.10)
        let secondaryText = isDarkMode ? Color(white: 0.68) : Color(white: 0.44)
        let durationText =
            report.estimatedWatchMinutes >= 60
            ? String(format: "%.1f 小时", Double(report.estimatedWatchMinutes) / 60.0)
            : "\(report.estimatedWatchMinutes) 分钟"
        let labels = ["一", "二", "三", "四", "五", "六", "日"]
        let counts = report.dailyCounts.count == 7 ? report.dailyCounts : Array(repeating: 0, count: 7)
        let maxCount = max(counts.max() ?? 1, 1)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accentColor)
                    Text("cilicili · 观看周报")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(primaryText)
                }
                Spacer()
                Text(report.weekKey)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .monospacedDigit()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(report.displayRange + (report.isInProgressPreview ? "（本周预览）" : ""))
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                Text(report.summaryHeadline)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                posterStat("观看", "\(report.watchedVideoCount) 条", cardBG: cardBG, primary: primaryText, secondary: secondaryText)
                posterStat("时长", durationText, cardBG: cardBG, primary: primaryText, secondary: secondaryText)
                posterStat(
                    "完播率",
                    report.averageCompletionRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                    cardBG: cardBG, primary: primaryText, secondary: secondaryText)
                posterStat("活跃", "\(report.activeDaysCount)/7 天", cardBG: cardBG, primary: primaryText, secondary: secondaryText)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("每日观看节奏")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(secondaryText)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(0..<7, id: \.self) { idx in
                        let c = counts[idx]
                        let ratio = Double(c) / Double(maxCount)
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(c == maxCount && c > 0 ? accentColor : (c > 0 ? accentColor.opacity(0.40) : secondaryText.opacity(0.2)))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(5, CGFloat(ratio) * 44))
                            Text(labels[idx])
                                .font(.caption2)
                                .foregroundStyle(secondaryText)
                        }
                    }
                }
                .frame(height: 62, alignment: .bottom)
            }
            .padding(12)
            .background(cardBG, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !report.topRegions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("常看分区")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(secondaryText)
                    ForEach(report.topRegions.prefix(3)) { region in
                        HStack {
                            Text(region.title)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(primaryText)
                            Spacer()
                            Text("\(Int((region.share * 100).rounded()))% · \(region.sampleCount) 条")
                                .font(.caption)
                                .foregroundStyle(secondaryText)
                                .monospacedDigit()
                        }
                    }
                }
                .padding(12)
                .background(cardBG, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if !report.topTags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(report.topTags.prefix(4)) { tag in
                        Text("#\(tag.name)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(accentColor.opacity(0.14), in: Capsule())
                            .lineLimit(1)
                    }
                }
            }

            HStack {
                Text("所有统计均在本地生成 · 不含个人账号信息")
                    .font(.caption2)
                    .foregroundStyle(secondaryText)
                Spacer()
            }
        }
        .padding(18)
        .frame(width: 390, alignment: .leading)
        .background(surfaceBG)
        .environment(\.colorScheme, isDarkMode ? .dark : .light)
    }

    private func posterStat(
        _ title: String,
        _ value: String,
        cardBG: Color,
        primary: Color,
        secondary: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(secondary)
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
