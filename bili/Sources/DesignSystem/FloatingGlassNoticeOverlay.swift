import SwiftUI
import UIKit

nonisolated struct SearchActionFeedbackNotice: Equatable {
    let id: UUID
    let isSuccess: Bool
    let message: String

    init(isSuccess: Bool, message: String) {
        self.id = UUID()
        self.isSuccess = isSuccess
        self.message = message
    }
}

nonisolated enum FloatingGlassNoticePolicy {
    static let successAutoDismissSeconds: TimeInterval = 2.4
    static let failureAutoDismissSeconds: TimeInterval = 4.2

    static func systemImage(isSuccess: Bool) -> String {
        isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    static func autoDismissSeconds(isSuccess: Bool) -> TimeInterval {
        isSuccess ? successAutoDismissSeconds : failureAutoDismissSeconds
    }

    static func shouldAutoDismiss(isVoiceOverRunning: Bool, isSwitchControlRunning: Bool) -> Bool {
        !isVoiceOverRunning && !isSwitchControlRunning
    }
}

private struct FloatingGlassNoticeOverlayModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var notice: SearchActionFeedbackNotice?
    let minimumHeight: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let notice {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        self.notice = nil
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: FloatingGlassNoticePolicy.systemImage(isSuccess: notice.isSuccess))
                            .foregroundStyle(notice.isSuccess ? Color.green : Color.orange)
                            .accessibilityHidden(true)
                        Text(notice.message)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: minimumHeight)
                    .biliGlassEffect(in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .accessibilityLabel(notice.message)
                .accessibilityHint("轻点关闭提示")
                .accessibilityAction(named: "关闭提示") { self.notice = nil }
                .task(id: notice.id) {
                    AccessibilityNotification.Announcement(notice.message).post()
                    guard FloatingGlassNoticePolicy.shouldAutoDismiss(
                        isVoiceOverRunning: UIAccessibility.isVoiceOverRunning,
                        isSwitchControlRunning: UIAccessibility.isSwitchControlRunning
                    ) else { return }
                    let delay = FloatingGlassNoticePolicy.autoDismissSeconds(isSuccess: notice.isSuccess)
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        if self.notice?.id == notice.id { self.notice = nil }
                    }
                }
            }
        }
    }
}

extension View {
    func floatingGlassNoticeOverlay(
        notice: Binding<SearchActionFeedbackNotice?>,
        minimumHeight: CGFloat
    ) -> some View {
        modifier(FloatingGlassNoticeOverlayModifier(notice: notice, minimumHeight: minimumHeight))
    }
}
