import Foundation
import SwiftUI
import UIKit

struct DailyPicksProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var viewModel: DailyPicksViewModel
    let onOpenOwnerSpace: (VideoOwner) -> Void

    @State private var selectedWindow: DailyPicksProfileWindow = .all
    @State private var newKeywordText = ""

    private var summary: DailyPicksProfileSummary {
        viewModel.profileSummary(for: selectedWindow)
    }

    private var insights: DailyPicksProfileInsights {
        summary.insights ?? .empty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Picker("统计时间范围", selection: $selectedWindow) {
                        ForEach(DailyPicksProfileWindow.allCases) { window in
                            Text(window.title).tag(window)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("dailyPicks.profile.windowPicker")

                    recommendationStyleSection
                    pinnedRegionsCatalogSection
                    boostedKeywordsSection

                    if summary.totalSignalCount == 0 {
                        emptyStateCard
                    } else {
                        overviewMetricsSection
                        signalSourceStrip
                        if !insights.topTags.isEmpty {
                            tagCloudSection
                        }
                        if !insights.regionBreakdown.isEmpty {
                            regionBreakdownSection
                        }
                        if insights.hourlyDistribution.reduce(0, +) > 0 {
                            hourlyDistributionSection
                        }
                        if !insights.topOwners.isEmpty {
                            topOwnersSection
                        }
                    }

                    privacyAndResetFooter
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("我的标签画像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(.primary)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("dailyPicks.profile.done")
                }
            }
        }
    }

    private var recommendationStyleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("推荐风格", systemImage: viewModel.recommendationStyle.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(viewModel.recommendationStyle.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(softBadgeTextColor)
            }

            Picker(
                "推荐风格",
                selection: Binding(
                    get: { viewModel.recommendationStyle },
                    set: { viewModel.updateRecommendationStyle($0) }
                )
            ) {
                ForEach(DailyPicksRecommendationStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("dailyPicks.profile.stylePicker")

            Text(viewModel.recommendationStyle.summaryDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var pinnedRegionsCatalogSection: some View {
        let chartRegions = DailyPicksRegion.allPrimary.filter(\.supportsRankingChart)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("主动置顶想看分区", systemImage: "pin")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("已置顶 \(viewModel.userPreferences.pinnedRegionIDs.count)/\(DailyPicksUserPreferences.maxPinnedRegions)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chartRegions) { region in
                        let isPinned = viewModel.userPreferences.isRegionPinned(region.id)
                        Button {
                            viewModel.togglePinRegion(regionID: region.id, title: region.title)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isPinned ? "pin.fill" : region.systemImage)
                                    .font(.caption2.weight(.semibold))
                                Text(region.title)
                                    .font(.footnote.weight(isPinned ? .semibold : .medium))
                            }
                            .foregroundStyle(isPinned ? softBadgeTextColor : .primary)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 34)
                            .background(
                                isPinned ? appTintColor.opacity(0.14) : Color(.tertiarySystemFill),
                                in: Capsule()
                            )
                            .overlay {
                                if isPinned {
                                    Capsule()
                                        .strokeBorder(appTintColor.opacity(0.32), lineWidth: 0.75)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isPinned ? "已置顶\(region.title)分区，轻点取消" : "置顶\(region.title)分区")
                    }
                }
            }

            Text("置顶分区将优先拉取分区榜单并排在「分区精选」最前；刷新后即可补充该分区高口碑内容。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var boostedKeywordsSection: some View {
        let keywords = viewModel.userPreferences.boostedKeywords
        let trimmedInput = newKeywordText.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("想看主题词", systemImage: "text.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("已添加 \(keywords.count)/\(DailyPicksUserPreferences.maxBoostedKeywords)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                TextField("输入想看关键词，如 SwiftUI、纪录片", text: $newKeywordText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .submitLabel(.done)
                    .onSubmit {
                        submitNewKeyword()
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityIdentifier("dailyPicks.profile.keywordField")

                Button {
                    submitNewKeyword()
                } label: {
                    Text("添加")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(trimmedInput.count >= 2 ? .white : .secondary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .background(
                            trimmedInput.count >= 2 ? appTintColor : Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(trimmedInput.count < 2)
                .accessibilityIdentifier("dailyPicks.profile.keywordAdd")
            }

            if !keywords.isEmpty {
                DailyPicksTagFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(keywords, id: \.self) { keyword in
                        Button {
                            viewModel.removeBoostedKeyword(keyword)
                        } label: {
                            HStack(spacing: 4) {
                                Text(keyword)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(softBadgeTextColor)
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(softBadgeTextColor.opacity(0.75))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(appTintColor.opacity(0.13), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除想看主题词 \(keyword)")
                    }
                }
            } else {
                Text("命中主题词的视频会获得主动加权并标注「关注主题」，轻点胶囊即可移除。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func submitNewKeyword() {
        if viewModel.addBoostedKeyword(newKeywordText) {
            newKeywordText = ""
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.text.rectangle")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(viewModel.sessionStore.isLoggedIn ? "当前时间范围内暂无足够观看记录" : "登录后解锁个人标签画像")
                .font(.headline)
                .foregroundStyle(.primary)
            Text(
                viewModel.sessionStore.isLoggedIn
                    ? "试试切换到「全部」范围，或在每日必看右上角点击「重新拉取并生成」采集最新偏好信号。"
                    : "登录后将仅在本机分析你的观看历史、收藏、稍后再看与关注列表，生成专属主题标签云与观看习惯。"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var overviewMetricsSection: some View {
        HStack(spacing: 10) {
            metricTile(
                title: "平均完播率",
                value: insights.averageCompletionRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                icon: "checkmark.circle")
            metricTile(
                title: "偏好时长",
                value: formattedPreferredDuration(summary.preferredDurationSeconds),
                icon: "clock")
            metricTile(
                title: "活跃时段",
                value: shortPeakHour(insights.peakHourRangeLabel),
                icon: "moon.stars")
        }
    }

    private func metricTile(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var signalSourceStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                signalBadge("历史 \(summary.historySampleCount)")
                signalBadge("收藏 \(summary.favoriteCount)")
                signalBadge("稍后再看 \(summary.watchLaterCount)")
                signalBadge("关注 \(summary.followingCount)")
            }
            Text(
                "已采样真实视频标签 \(insights.realTagSampledCount) 条 · 本地已追踪 \(viewModel.trackedGrowthSnapshotCount) 条增长快照"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func signalBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary)
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private var tagCloudSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("主题标签云", systemImage: "tag")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("轻点标签可减少推荐")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            DailyPicksTagFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(insights.topTags) { tag in
                    let isMuted = viewModel.negativeFeedback.isTagMuted(tag.name)
                    Button {
                        viewModel.toggleTagMute(tag.name)
                    } label: {
                        HStack(spacing: 4) {
                            if isMuted {
                                Image(systemName: "eye.slash")
                                    .font(.caption2.weight(.semibold))
                            } else if tag.isRealTag {
                                Image(systemName: "number")
                                    .font(.caption2.weight(.semibold))
                            }
                            Text(tag.name)
                                .font(.footnote.weight(tag.weight >= 0.65 && !isMuted ? .semibold : .medium))
                                .strikethrough(isMuted)
                                .lineLimit(1)
                        }
                        .foregroundStyle(isMuted ? .secondary : (tag.isRealTag ? softBadgeTextColor : .primary))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            isMuted
                                ? Color(.tertiarySystemFill)
                                : (tag.isRealTag
                                    ? appTintColor.opacity(0.10 + tag.weight * 0.12)
                                    : Color(.tertiarySystemFill)),
                            in: Capsule()
                        )
                        .overlay {
                            if tag.isRealTag, !isMuted {
                                Capsule()
                                    .strokeBorder(appTintColor.opacity(0.24), lineWidth: 0.75)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isMuted ? "已减少推荐标签 \(tag.name)，轻点恢复" : "标签 \(tag.name)，轻点减少推荐")
                }
            }

            let visibleTagKeys = Set(insights.topTags.map { DailyPicksProfileBuilder.normalizedTagKey($0.name) })
            let extraMutedTags = viewModel.negativeFeedback.penalizedKeywordWeights
                .filter { $0.value >= 0.99 && !visibleTagKeys.contains(DailyPicksProfileBuilder.normalizedTagKey($0.key)) }
                .map(\.key)
                .sorted()
            if !extraMutedTags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已单独减少推荐的标签（轻点恢复）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DailyPicksTagFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(extraMutedTags, id: \.self) { tag in
                            Button {
                                viewModel.toggleTagMute(tag)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.caption2.weight(.semibold))
                                    Text(tag)
                                        .font(.footnote)
                                        .strikethrough()
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var regionBreakdownSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("分区偏好", systemImage: "square.grid.2x2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("可置顶或减少推荐")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(insights.regionBreakdown) { stat in
                let isMuted = viewModel.negativeFeedback.isRegionPenalized(stat.regionID)
                let isPinned = viewModel.userPreferences.isRegionPinned(stat.regionID)
                HStack(spacing: 10) {
                    Image(systemName: stat.systemImage)
                        .font(.subheadline)
                        .foregroundStyle(isMuted ? .secondary : appTintColor)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(stat.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(isMuted ? .secondary : .primary)
                                .strikethrough(isMuted)
                            if isPinned {
                                Text("已置顶")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(softBadgeTextColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(appTintColor.opacity(0.12), in: Capsule())
                            }
                            Spacer()
                            Text("\(Int((stat.share * 100).rounded()))%")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color(.tertiarySystemFill))
                                Capsule()
                                    .fill(isMuted ? Color.secondary.opacity(0.35) : appTintColor)
                                    .frame(width: max(6, geo.size.width * CGFloat(stat.share)))
                            }
                        }
                        .frame(height: 6)
                    }
                    Button {
                        viewModel.togglePinRegion(regionID: stat.regionID, title: stat.title)
                    } label: {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.subheadline)
                            .foregroundStyle(isPinned ? appTintColor : .secondary)
                            .frame(width: 32, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isPinned ? "取消置顶\(stat.title)分区" : "置顶\(stat.title)分区")

                    Button {
                        viewModel.toggleRegionPenalty(regionID: stat.regionID, title: stat.title)
                    } label: {
                        Image(systemName: isMuted ? "arrow.uturn.backward.circle" : "eye.slash")
                            .font(.subheadline)
                            .foregroundStyle(isMuted ? appTintColor : .secondary)
                            .frame(width: 32, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isMuted ? "恢复推荐\(stat.title)分区" : "减少推荐\(stat.title)分区")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var hourlyDistributionSection: some View {
        let maxCount = max(insights.hourlyDistribution.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("观看时段分布", systemImage: "chart.bar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if let peak = insights.peakHourRangeLabel {
                    Text("高峰 \(peak)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { hour in
                    let count = hour < insights.hourlyDistribution.count ? insights.hourlyDistribution[hour] : 0
                    let ratio = Double(count) / Double(maxCount)
                    let isPeak = ratio >= 0.72 && count > 0
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(isPeak ? appTintColor : (count > 0 ? appTintColor.opacity(0.36) : Color(.tertiarySystemFill)))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, CGFloat(ratio) * 58))
                }
            }
            .frame(height: 62, alignment: .bottom)

            HStack {
                Text("00:00")
                Spacer()
                Text("06:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("18:00")
                Spacer()
                Text("23:00")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var topOwnersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("常看 UP 主", systemImage: "person.2")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            ForEach(Array(insights.topOwners.enumerated()), id: \.element.id) { index, owner in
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

    private var privacyAndResetFooter: some View {
        VStack(spacing: 10) {
            Button {
                Haptics.light()
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    viewModel.isWeeklyReportSheetPresented = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .foregroundStyle(appTintColor)
                    Text("查看每周观看周报与数据备份")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    if viewModel.hasUnreadWeeklyReport {
                        Text("新")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(appTintColor, in: Capsule())
                    } else if !viewModel.archivedWeeklyReports.isEmpty {
                        Text("\(viewModel.archivedWeeklyReports.count) 周")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            dailyReminderCard

            if !viewModel.negativeFeedback.isEmpty {
                Button {
                    viewModel.resetNegativeFeedback()
                } label: {
                    Text("重置全部不感兴趣 / 降权偏好（\(viewModel.negativeFeedback.totalAdjustmentCount) 项）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(appTintColor)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(
                            Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Text("所有观看标签、偏好权重与增长快照均仅保存在本机，不会上传到任何第三方服务器，也不会对 B 站账号执行写操作。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
    }

    private var dailyReminderCard: some View {
        let libraryStore = viewModel.libraryStore
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { libraryStore.dailyPicksReminderEnabled },
                    set: { next in
                        Task { await viewModel.setDailyReminderEnabled(next) }
                    }
                )
            ) {
                Label("每日必看定时提醒", systemImage: "bell.badge")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .tint(appTintColor)
            .accessibilityIdentifier("dailyPicks.profile.reminderToggle")

            if libraryStore.dailyPicksReminderEnabled {
                DatePicker(
                    "每日提醒时间",
                    selection: Binding(
                        get: { libraryStore.dailyPicksReminderDate },
                        set: { date in
                            let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                            Task {
                                await viewModel.updateDailyReminderTime(
                                    hour: comps.hour ?? 20, minute: comps.minute ?? 0)
                            }
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .font(.footnote)
                .accessibilityIdentifier("dailyPicks.profile.reminderTime")
            }

            if viewModel.reminderPermissionDenied {
                HStack(spacing: 6) {
                    Text("系统通知权限未开启")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("前往系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appTintColor)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func formattedPreferredDuration(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        if seconds < 60 { return "约 \(seconds) 秒" }
        let minutes = Int((Double(seconds) / 60.0).rounded())
        return "约 \(minutes) 分钟"
    }

    private func shortPeakHour(_ label: String?) -> String {
        guard let label, !label.isEmpty else { return "—" }
        return label.replacingOccurrences(of: " ", with: "\n").components(separatedBy: "\n").first ?? label
    }
}

private struct DailyPicksTagFlowLayout: Layout {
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
