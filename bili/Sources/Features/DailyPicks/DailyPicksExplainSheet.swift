import Foundation
import SwiftUI

struct DailyPicksExplainSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var viewModel: DailyPicksViewModel
    let scored: DailyPicksScoredVideo

    private var breakdown: DailyPicksScoreBreakdown? { scored.scoreBreakdown }

    private var isRegionPinned: Bool {
        scored.primaryRegionID > 0 && viewModel.userPreferences.isRegionPinned(scored.primaryRegionID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    headerCard
                    if let breakdown {
                        scoreDimensionsCard(breakdown)
                        if !breakdown.highlights.isEmpty {
                            highlightsCard(breakdown)
                        }
                    }
                    quickTuningSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readableListMaxWidth)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("推荐依据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(.primary)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("dailyPicks.explain.done")
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(scored.video.title)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text(scored.reasonText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(softBadgeTextColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(appTintColor.opacity(0.13), in: Capsule())

                if scored.primaryRegionID > 0 {
                    Text(scored.primaryRegionTitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }

                Spacer(minLength: 4)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(String(format: "%.1f", scored.score))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(appTintColor)
                        .monospacedDigit()
                    Text("/ 100")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if !scored.sourceLabels.isEmpty || (scored.video.ownerName?.isEmpty == false) {
                HStack(spacing: 6) {
                    if let ownerName = scored.video.ownerName, !ownerName.isEmpty {
                        Label(ownerName, systemImage: "person.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !scored.sourceLabels.isEmpty {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text("来源：\(scored.sourceLabels.joined(separator: " / "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func scoreDimensionsCard(_ breakdown: DailyPicksScoreBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("综合打分拆解", systemImage: "chart.bar.doc.horizontal")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("风格：\(viewModel.recommendationStyle.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            dimensionRow(title: "个人兴趣匹配", score: breakdown.interestScore, maxScore: breakdown.interestMax)
            dimensionRow(title: "互动口碑质量", score: breakdown.qualityScore, maxScore: breakdown.qualityMax)
            dimensionRow(title: "近期增长动能", score: breakdown.growthScore, maxScore: breakdown.growthMax)
            dimensionRow(title: "榜单与多源汇聚", score: breakdown.authorityScore, maxScore: breakdown.authorityMax)
            dimensionRow(title: "发布新鲜度", score: breakdown.freshnessScore, maxScore: breakdown.freshnessMax)

            if abs(breakdown.adjustmentScore) >= 0.1 {
                HStack {
                    Text("时长与偏好微调")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(
                        breakdown.adjustmentScore > 0
                            ? String(format: "+%.1f 分", breakdown.adjustmentScore)
                            : String(format: "%.1f 分", breakdown.adjustmentScore)
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(breakdown.adjustmentScore > 0 ? Color.green : Color.orange)
                    .monospacedDigit()
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func dimensionRow(title: String, score: Double, maxScore: Double) -> some View {
        let ratio = maxScore > 0 ? min(max(score / maxScore, 0), 1) : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text(String(format: "%.1f / %.0f", score, maxScore))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(appTintColor)
                        .frame(width: max(4, geo.size.width * CGFloat(ratio)))
                }
            }
            .frame(height: 6)
        }
    }

    private func highlightsCard(_ breakdown: DailyPicksScoreBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("命中依据", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            ForEach(breakdown.highlights, id: \.self) { line in
                HStack(alignment: .top, spacing: 7) {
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var quickTuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("快捷调校本机偏好", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            if scored.primaryRegionID > 0 {
                HStack(spacing: 10) {
                    Button {
                        viewModel.togglePinRegion(regionID: scored.primaryRegionID, title: scored.primaryRegionTitle)
                        dismiss()
                    } label: {
                        Label(
                            isRegionPinned ? "取消置顶「\(scored.primaryRegionTitle)」" : "置顶「\(scored.primaryRegionTitle)」分区",
                            systemImage: isRegionPinned ? "pin.slash" : "pin"
                        )
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(isRegionPinned ? .secondary : softBadgeTextColor)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 42)
                        .background(
                            isRegionPinned ? Color(.tertiarySystemFill) : appTintColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.reduceRegion(for: scored.videoItem)
                        dismiss()
                    } label: {
                        Label("减少「\(scored.primaryRegionTitle)」", systemImage: "minus.circle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 42)
                            .background(
                                Color(.tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                Button {
                    viewModel.dislikeVideo(scored.videoItem)
                    dismiss()
                } label: {
                    Label("不感兴趣并替换", systemImage: "hand.thumbsdown")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 42)
                        .background(
                            Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                if let owner = scored.videoItem.owner, owner.mid > 0 {
                    Button(role: .destructive) {
                        viewModel.blockOwnerLocally(owner)
                        dismiss()
                    } label: {
                        Label("本机屏蔽 UP", systemImage: "person.crop.circle.badge.xmark")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 42)
                            .background(
                                Color.red.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
