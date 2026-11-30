import SwiftUI
import UIKit

struct SettingsNavigationRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title: String
    let subtitle: String
    let systemImage: String
    var iconBackgroundColor: Color? = nil

    var body: some View {
        HStack(spacing: 13) {
            if let iconBackgroundColor {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconBackgroundColor)
                    .frame(width: 28, height: 28)
                    .background(
                        iconBackgroundColor.opacity(0.13),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: .regular))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(appTintColor)
                    .frame(width: 30, height: 30)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .appTypography(.settingsRow, fallback: .subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .appTypography(.settingsSubtitle, fallback: .caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct MineSettingsInfoTip: View {
    let text: String
    var subject: String? = nil
    @State private var isPresented = false

    static func accessibilityLabel(subject: String?, text: String) -> String {
        let trimmedSubject = subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prefix = trimmedSubject.isEmpty ? "说明：" : "\(trimmedSubject)的说明："
        return prefix + text
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Self.accessibilityLabel(subject: subject, text: text))
        .accessibilityIdentifier("mine.settings.infoTip")
        .popover(isPresented: $isPresented) {
            MineSettingsInfoBubble(text: text)
                .presentationCompactAdaptation(.popover)
        }
    }
}

struct MineSettingsInfoBubble: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let text: String

    static let baseFontSize: CGFloat = 14
    static let maxTextWidth: CGFloat = 280
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 12

    static func resolvedFont(for contentSizeCategory: UIContentSizeCategory = .large) -> UIFont {
        let base = UIFont.systemFont(ofSize: baseFontSize)
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        return UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: base, compatibleWith: traits)
    }

    static func textWidth(
        for text: String,
        contentSizeCategory: UIContentSizeCategory = .large,
        maxWidth: CGFloat = maxTextWidth
    ) -> CGFloat {
        let font = resolvedFont(for: contentSizeCategory)
        let measured = (text as NSString).boundingRect(
            with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).width
        return min(maxWidth, max(1, ceil(measured) + 1))
    }

    var body: some View {
        let category = dynamicTypeSize.uiContentSizeCategory
        let font = Self.resolvedFont(for: category)
        Text(text)
            .font(Font(font))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: Self.textWidth(for: text, contentSizeCategory: category), alignment: .leading)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, Self.verticalPadding)
    }
}

struct MineSettingsLabel: View {
    let title: String
    let info: String?

    init(_ title: String, systemImage _: String, info: String? = nil) {
        self.title = title
        self.info = info
    }

    var body: some View {
        if let info, !info.isEmpty {
            HStack(spacing: 0) {
                Text(title)
                MineSettingsInfoTip(text: info, subject: title)
            }
        } else {
            Text(title)
        }
    }
}

struct MineSettingsSectionHeader: View {
    let title: String
    let info: String?

    init(_ title: String, info: String? = nil) {
        self.title = title
        self.info = info
    }

    var body: some View {
        if let info, !info.isEmpty {
            HStack(spacing: 0) {
                Text(title)
                MineSettingsInfoTip(text: info, subject: title)
                    .textCase(nil)
            }
        } else {
            Text(title)
        }
    }
}

struct PlainSettingsNavigationRow: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .appTypography(.settingsRow, fallback: .subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Text(subtitle)
                .appTypography(.settingsSubtitle, fallback: .caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

struct MinePlaybackPreferenceChip: View {
    let title: String

    init(title: String, systemImage _: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .appTypography(.badge, fallback: .caption2.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
            .overlay {
                Capsule()
                    .stroke(Color(uiColor: .separator).opacity(0.10), lineWidth: 0.5)
            }
    }
}
