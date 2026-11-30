import SwiftUI
import UIKit

struct PerformanceAcceptanceSelfTestView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @ObservedObject var libraryStore: LibraryStore
    @StateObject private var runner = PerformanceAcceptanceSelfTestRunner()
    @StateObject private var scrollBenchmark = PerformanceAcceptanceScrollBenchmarkController()
    @State private var didCopyReport = false
    @State private var resetCopyTask: Task<Void, Never>?

    var body: some View {
        Form {
            controlSection
            scrollBenchmarkPreviewSection

            if !runner.checks.isEmpty {
                resultsSection
            }

            if let report = runner.report {
                reportActionsSection(report: report)
                reportPreviewSection(report: report)
            }
        }
        .tint(libraryStore.appTintColor)
        .formStyle(.grouped)
        .standardPageHorizontalContentMargins(LibraryStore.standardPageHorizontalInset)
        .nativeTopScrollEdgeEffect()
        .navigationTitle("一键性能验收自测")
        .toolbarTitleDisplayMode(.inline)
        .onDisappear {
            runner.cancel()
            resetCopyTask?.cancel()
            resetCopyTask = nil
        }
    }

    private var controlSection: some View {
        Section {
            if runner.isRunning {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressView(
                        value: Double(runner.completedSteps),
                        total: Double(max(runner.totalSteps, 1))
                    )
                    HStack {
                        Text(runner.currentStepTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(runner.completedSteps)/\(runner.totalSteps)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                Button(role: .destructive) {
                    runner.cancel()
                } label: {
                    Label("取消自测", systemImage: "stop.circle")
                }
            } else {
                Button {
                    didCopyReport = false
                    runner.start(
                        api: dependencies.api,
                        libraryStore: libraryStore,
                        sessionStore: dependencies.sessionStore,
                        scrollBenchmark: scrollBenchmark
                    )
                } label: {
                    Label(
                        runner.report == nil ? "开始一键性能自测" : "重新运行性能自测",
                        systemImage: "play.circle.fill"
                    )
                    .font(.headline)
                }
                .accessibilityIdentifier("mine.diagnostics.performanceSelfTest.run")
            }

            if let report = runner.report {
                Button {
                    copyReport(report)
                } label: {
                    Label(
                        didCopyReport ? "已复制测试报告" : "一键复制测试报告",
                        systemImage: didCopyReport ? "checkmark.circle.fill" : "doc.on.doc.fill"
                    )
                    .font(.headline)
                }
                .accessibilityIdentifier("mine.diagnostics.performanceSelfTest.copyTop")
            }
        } header: {
            Text("自动验收")
        } footer: {
            Text("约 5–7 秒自动完成 13 项验收：冷启写盘与懒解码、快照隔离、动态模型缓存、图片缓存与格式化基准、卡顿探针门控、真实推荐/动态/评论接口耗时、2 秒高刷滚动帧率采样、CDN .webp 缩略图省流、冷启预热交接与评论 0ms 策略、首页冷启快照秒开与防跳动、CDN 防 PCDN/Akamai 签名与 256KB 吞吐实测、默认解码顺序与 AV1 硬解门控，以及冷启/播放日志脱敏摘要。所有写入项均使用隔离临时域，不影响真实配置；报告不含 Cookie、Token 或视频标题。")
        }
    }

    private var scrollBenchmarkPreviewSection: some View {
        Section("实机滚动帧率采样区") {
            PerformanceAcceptanceScrollTrackRepresentable(controller: scrollBenchmark)
                .frame(height: 116)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        }
    }

    private var resultsSection: some View {
        Section("检查明细（\(runner.checks.count)/\(runner.totalSteps)）") {
            ForEach(runner.checks) { check in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: check.status.systemImage)
                            .foregroundStyle(statusColor(check.status))
                        Text(check.title)
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 6)
                        Text(PerformanceAcceptanceReport.formatMs(check.elapsedMilliseconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text(check.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !check.metrics.isEmpty {
                        Text(check.metrics.map { "\($0.key)=\($0.value)" }.joined(separator: " · "))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func reportActionsSection(report: PerformanceAcceptanceReport) -> some View {
        let markdown = report.formattedMarkdownReport()
        return Section("汇总与导出") {
            LabeledContent("通过 / 警告 / 失败 / 跳过") {
                Text("\(report.passCount) / \(report.warnCount) / \(report.failCount) / \(report.skippedCount)")
                    .monospacedDigit()
            }
            LabeledContent("总耗时") {
                Text(PerformanceAcceptanceReport.formatMs(report.totalElapsedMilliseconds))
                    .monospacedDigit()
            }

            Button {
                copyReport(report)
            } label: {
                Label(
                    didCopyReport ? "已复制到剪贴板" : "一键复制完整测试报告",
                    systemImage: didCopyReport ? "checkmark" : "doc.on.doc"
                )
            }
            .accessibilityIdentifier("mine.diagnostics.performanceSelfTest.copyBottom")

            ShareLink(item: markdown) {
                Label("分享测试报告文本", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func reportPreviewSection(report: PerformanceAcceptanceReport) -> some View {
        Section("报告预览（可直接粘贴发送）") {
            Text(report.formattedMarkdownReport())
                .font(.caption2.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyReport(_ report: PerformanceAcceptanceReport) {
        UIPasteboard.general.string = report.formattedMarkdownReport()
        Haptics.success()
        didCopyReport = true
        resetCopyTask?.cancel()
        resetCopyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            didCopyReport = false
        }
    }

    private func statusColor(_ status: PerformanceAcceptanceCheckStatus) -> Color {
        switch status {
        case .pass: return .green
        case .warn: return .orange
        case .fail: return .red
        case .skipped: return .secondary
        }
    }
}

private struct PerformanceAcceptanceScrollTrackRepresentable: UIViewRepresentable {
    let controller: PerformanceAcceptanceScrollBenchmarkController

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.backgroundColor = .secondarySystemGroupedBackground
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -16),
        ])

        for row in 0..<24 {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.distribution = .fillEqually
            rowStack.spacing = 8
            for col in 0..<2 {
                let card = UIView()
                card.backgroundColor = .tertiarySystemFill
                card.layer.cornerRadius = 10
                card.layer.cornerCurve = .continuous
                card.heightAnchor.constraint(equalToConstant: 44).isActive = true

                let label = UILabel()
                label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                label.textColor = .secondaryLabel
                label.text = "滚动帧率采样卡片 #\(row * 2 + col + 1)"
                label.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(label)
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
                    label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
                    label.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                ])
                rowStack.addArrangedSubview(card)
            }
            stack.addArrangedSubview(rowStack)
        }

        controller.scrollView = scrollView
        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        controller.scrollView = uiView
    }
}
