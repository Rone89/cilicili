import Foundation
import SwiftUI
import UIKit

struct DailyPicksProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var viewModel: DailyPicksViewModel
    let onOpenOwnerSpace: (VideoOwner) -> Void

    @State private var selectedWindow: DailyPicksProfileWindow = .all
    @State private var renderSnapshot: DailyPicksProfileRenderSnapshot?
    @State private var showsSignalDetails = false
    @State private var showsPinCatalog = false
    @State private var showsPreferencesEditor = false
    @State private var showsResetFeedbackConfirmation = false

    var body: some View {
        let activeSnapshot = renderSnapshot ?? viewModel.cachedProfileSnapshot(for: selectedWindow)
        let summary = activeSnapshot?.summary ?? Self.emptySummary
        let insights = summary.insights ?? .empty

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

                    if summary.totalSignalCount == 0 {
                        emptyStateCard
                        preferencesControlSection(alwaysExpanded: true)
                    } else {
                        heroProfileCard(
                            summary: summary,
                            insights: insights,
                            personaTitle: activeSnapshot?.personaTitle ?? "本机兴趣画像",
                            personaSubtitle: activeSnapshot?.personaSubtitle ?? "",
                            trackedCount: activeSnapshot?.trackedGrowthSnapshotCount ?? 0)

                        if !insights.topTags.isEmpty {
                            tagCloudSection(insights: insights)
                        }
                        if !insights.regionBreakdown.isEmpty {
                            regionBreakdownSection(insights: insights)
                        }
                        if insights.hourlyDistribution.reduce(0, +) > 0 {
                            DailyPicksInteractiveHourlyChart(
                                distribution: insights.hourlyDistribution,
                                peakLabel: insights.peakHourRangeLabel,
                                accentColor: appTintColor,
                                softBadgeTextColor: softBadgeTextColor)
                        }
                        if !insights.topOwners.isEmpty {
                            DailyPicksTopOwnersCard(title: "常看 UP 主", owners: insights.topOwners) { owner in
                                dismiss()
                                onOpenOwnerSpace(owner)
                            }
                        }

                        preferencesControlSection(alwaysExpanded: false)
                    }

                    privacyAndResetFooter
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readableListMaxWidth)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("兴趣画像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        DailyPicksWeeklyReportContentView(
                            viewModel: viewModel,
                            onOpenOwnerSpace: onOpenOwnerSpace,
                            dismissContainer: { dismiss() },
                            isPushedInNavigationStack: true)
                    } label: {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(.primary)
                            .overlay(alignment: .topTrailing) {
                                if viewModel.hasUnreadWeeklyReport {
                                    Circle()
                                        .fill(Color.red)
                                        .frame(width: 7, height: 7)
                                        .offset(x: 2, y: -2)
                                }
                            }
                    }
                    .tint(.primary)
                    .foregroundStyle(.primary)
                    .accessibilityLabel(viewModel.hasUnreadWeeklyReport ? "每周观看周报，有新周报" : "每周观看周报")
                    .accessibilityIdentifier("dailyPicks.profile.weeklyReport")
                }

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
            .task(id: "\(selectedWindow.rawValue)|\(viewModel.profileDataRevisionToken)") {
                let loaded = await viewModel.loadProfileSnapshot(for: selectedWindow)
                if !Task.isCancelled {
                    renderSnapshot = loaded
                }
            }
            .onDisappear {
                viewModel.flushPendingSheetFeedbackRecompute()
            }
            .confirmationDialog(
                "重置全部不感兴趣与降权偏好？",
                isPresented: $showsResetFeedbackConfirmation,
                titleVisibility: .visible
            ) {
                Button("重置全部偏好（\(viewModel.negativeFeedback.totalAdjustmentCount) 项）", role: .destructive) {
                    viewModel.resetNegativeFeedback()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将清空已降权的标签、分区和点踩视频记录，不会影响置顶分区与想看主题词。")
            }
        }
    }

    private func heroProfileCard(
        summary: DailyPicksProfileSummary,
        insights: DailyPicksProfileInsights,
        personaTitle: String,
        personaSubtitle: String,
        trackedCount: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.bold))
                    Text("本机兴趣画像")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(softBadgeTextColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(appTintColor.opacity(0.12), in: Capsule())

                Text(personaTitle)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if !personaSubtitle.isEmpty {
                    Text(personaSubtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    heroMetricsContent(summary: summary, insights: insights)
                }
            } else {
                HStack(spacing: 8) {
                    heroMetricsContent(summary: summary, insights: insights)
                }
            }

            Divider()

            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    showsSignalDetails.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(
                        "历史 \(summary.historySampleCount) · 收藏 \(summary.favoriteCount) · 稍后再看 \(summary.watchLaterCount) · 关注 \(summary.followingCount)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    Spacer(minLength: 4)
                    HStack(spacing: 3) {
                        Text("明细")
                        Image(systemName: showsSignalDetails ? "chevron.up" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(softBadgeTextColor)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showsSignalDetails {
                VStack(alignment: .leading, spacing: 8) {
                    DailyPicksCachedFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        signalBadge("历史 \(summary.historySampleCount)")
                        signalBadge("收藏 \(summary.favoriteCount)")
                        signalBadge("稍后再看 \(summary.watchLaterCount)")
                        signalBadge("关注 \(summary.followingCount)")
                    }
                    Text("已采样真实视频标签 \(insights.realTagSampledCount) 条 · 本地已追踪 \(trackedCount) 条增长快照")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Color(.secondarySystemGroupedBackground)
                RadialGradient(
                    colors: [appTintColor.opacity(0.09), .clear],
                    center: .topLeading,
                    startRadius: 8,
                    endRadius: 240)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    @ViewBuilder
    private func heroMetricsContent(
        summary: DailyPicksProfileSummary,
        insights: DailyPicksProfileInsights
    ) -> some View {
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

    private func metricTile(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .contentTransition(reduceMotion ? .identity : .numericText())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func signalBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary)
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
    }

    private func tagCloudSection(insights: DailyPicksProfileInsights) -> some View {
        let visibleTagKeys = Set(insights.topTags.map { DailyPicksProfileBuilder.normalizedTagKey($0.name) })
        let extraMutedTags = viewModel.negativeFeedback.penalizedKeywordWeights
            .filter { $0.value >= 0.99 && !visibleTagKeys.contains(DailyPicksProfileBuilder.normalizedTagKey($0.key)) }
            .map(\.key)
            .sorted()
        let mutedVisibleCount = insights.topTags.filter { viewModel.negativeFeedback.isTagMuted($0.name) }.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("主题标签云", systemImage: "tag")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(mutedVisibleCount > 0 ? "已降权 \(mutedVisibleCount) 项（轻点恢复）" : "轻点标签可减少推荐")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            DailyPicksCachedFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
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
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isMuted ? "已减少推荐标签 \(tag.name)，轻点恢复" : "标签 \(tag.name)，轻点减少推荐")
                }
            }

            if !extraMutedTags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已单独减少推荐的标签（轻点恢复）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DailyPicksCachedFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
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
                                .frame(minHeight: 40)
                                .contentShape(Rectangle())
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

    private func regionBreakdownSection(insights: DailyPicksProfileInsights) -> some View {
        let chartRegions = DailyPicksRegion.allPrimary.filter(\.supportsRankingChart)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("分区偏好", systemImage: "square.grid.2x2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        showsPinCatalog.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pin")
                            .font(.caption2.weight(.semibold))
                        Text("置顶管理 \(viewModel.userPreferences.pinnedRegionIDs.count)/\(DailyPicksUserPreferences.maxPinnedRegions)")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(softBadgeTextColor)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
                    .background(appTintColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("管理置顶分区，当前已置顶 \(viewModel.userPreferences.pinnedRegionIDs.count) 个")
            }

            if showsPinCatalog {
                VStack(alignment: .leading, spacing: 8) {
                    Text("置顶分区将优先拉取榜单并排在「分区精选」最前")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 38)
                                    .background(
                                        isPinned ? appTintColor.opacity(0.14) : Color(.secondarySystemGroupedBackground),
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
                                .frame(minHeight: 44)
                                .accessibilityLabel(isPinned ? "已置顶\(region.title)分区，轻点取消" : "置顶\(region.title)分区")
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            VStack(spacing: 0) {
                ForEach(Array(insights.regionBreakdown.enumerated()), id: \.element.id) { index, stat in
                    let isMuted = viewModel.negativeFeedback.isRegionPenalized(stat.regionID)
                    let isPinned = viewModel.userPreferences.isRegionPinned(stat.regionID)
                    if index > 0 {
                        Divider().padding(.leading, 30)
                    }
                    HStack(spacing: 10) {
                        Image(systemName: stat.systemImage)
                            .font(.subheadline)
                            .foregroundStyle(isMuted ? .secondary : appTintColor)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 5) {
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
                                if isMuted {
                                    Text("已降权")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color(.tertiarySystemFill), in: Capsule())
                                }
                                Spacer()
                                Text("\(Int((stat.share * 100).rounded()))%")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            DailyPicksProportionalBar(
                                share: stat.share,
                                fillColor: isMuted ? Color.secondary.opacity(0.35) : appTintColor)
                        }

                        Menu {
                            Button {
                                viewModel.togglePinRegion(regionID: stat.regionID, title: stat.title)
                            } label: {
                                Label(
                                    isPinned ? "取消置顶此分区" : "置顶此分区",
                                    systemImage: isPinned ? "pin.slash" : "pin")
                            }
                            Button {
                                viewModel.toggleRegionPenalty(regionID: stat.regionID, title: stat.title)
                            } label: {
                                Label(
                                    isMuted ? "恢复此分区推荐" : "减少此分区推荐",
                                    systemImage: isMuted ? "arrow.uturn.backward.circle" : "eye.slash")
                            }
                        } label: {
                            Image(systemName: isPinned ? "pin.fill" : (isMuted ? "eye.slash" : "ellipsis.circle"))
                                .font(.body)
                                .foregroundStyle(isPinned ? softBadgeTextColor : .secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("调整\(stat.title)分区偏好")
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func preferencesControlSection(alwaysExpanded: Bool) -> some View {
        let isExpanded = alwaysExpanded || showsPreferencesEditor
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                guard !alwaysExpanded else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    showsPreferencesEditor.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Label("推荐偏好调控", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(viewModel.recommendationStyle.title) · \(viewModel.userPreferences.boostedKeywords.count) 词")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if !alwaysExpanded {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Menu {
                        ForEach(DailyPicksRecommendationStyle.allCases) { style in
                            Button {
                                viewModel.updateRecommendationStyle(style)
                            } label: {
                                if style == viewModel.recommendationStyle {
                                    Label(style.title, systemImage: "checkmark")
                                } else {
                                    Text(style.title)
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Label("推荐风格", systemImage: viewModel.recommendationStyle.systemImage)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(viewModel.recommendationStyle.title)
                                .font(.subheadline)
                                .foregroundStyle(softBadgeTextColor)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("dailyPicks.profile.stylePicker")

                    Text(viewModel.recommendationStyle.summaryDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                DailyPicksBoostedKeywordEditor(viewModel: viewModel)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

    private var privacyAndResetFooter: some View {
        VStack(spacing: 10) {
            if !viewModel.negativeFeedback.isEmpty {
                Button {
                    showsResetFeedbackConfirmation = true
                } label: {
                    Text("重置全部不感兴趣 / 降权偏好（\(viewModel.negativeFeedback.totalAdjustmentCount) 项）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(softBadgeTextColor)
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

    private static let emptySummary = DailyPicksProfileSummary(
        historySampleCount: 0,
        favoriteCount: 0,
        watchLaterCount: 0,
        followingCount: 0,
        topRegionTitles: [],
        preferredDurationSeconds: nil,
        insights: .empty)
}

/// Isolated subview owning `newKeywordText` so typing never re-renders the parent profile sheet.
private struct DailyPicksBoostedKeywordEditor: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var viewModel: DailyPicksViewModel

    @State private var newKeywordText = ""

    var body: some View {
        let keywords = viewModel.userPreferences.boostedKeywords
        let trimmedInput = newKeywordText.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("想看主题词", systemImage: "text.badge.plus")
                    .font(.subheadline.weight(.medium))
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
                    .frame(minHeight: 44)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("dailyPicks.profile.keywordField")

                Button {
                    submitNewKeyword()
                } label: {
                    Text("添加")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(trimmedInput.count >= 2 ? .white : .secondary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(
                            trimmedInput.count >= 2 ? appTintColor : Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(trimmedInput.count < 2)
                .accessibilityIdentifier("dailyPicks.profile.keywordAdd")
            }

            if !keywords.isEmpty {
                DailyPicksCachedFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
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
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(appTintColor.opacity(0.13), in: Capsule())
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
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
    }

    private func submitNewKeyword() {
        if viewModel.addBoostedKeyword(newKeywordText) {
            newKeywordText = ""
        }
    }
}

struct DailyPicksTopOwnersCard: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    let title: LocalizedStringKey
    let owners: [DailyPicksOwnerStat]
    let onOpenOwnerSpace: (VideoOwner) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "person.2")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            VStack(spacing: 0) {
                ForEach(Array(owners.enumerated()), id: \.element.id) { index, owner in
                    if index > 0 {
                        Divider().padding(.leading, 32)
                    }
                    Button {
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
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
