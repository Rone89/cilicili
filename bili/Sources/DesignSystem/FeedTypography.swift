import SwiftUI
import UIKit

enum AppManualFontSize: Int, CaseIterable, Identifiable {
    case extraSmall
    case small
    case medium
    case standard
    case large
    case extraLarge
    case extraExtraLarge
    case accessibility

    static let defaultValue: AppManualFontSize = .standard

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .extraSmall: return "最小"
        case .small: return "较小"
        case .medium: return "小"
        case .standard: return "标准"
        case .large: return "大"
        case .extraLarge: return "较大"
        case .extraExtraLarge: return "特大"
        case .accessibility: return "辅助大字"
        }
    }

    var contentSizeCategory: UIContentSizeCategory {
        switch self {
        case .extraSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .standard: return .large
        case .large: return .extraLarge
        case .extraLarge: return .extraExtraLarge
        case .extraExtraLarge: return .extraExtraExtraLarge
        case .accessibility: return .accessibilityMedium
        }
    }
}

enum AppTypography {
    enum Role: String, Hashable {
        case pageTitle
        case navigationTitle
        case sectionTitle
        case videoDetailTitle
        case feedVideoTitle
        case compactVideoTitle
        case homeCardTitle
        case homeSingleTitle
        case dynamicBody
        case author
        case compactAuthor
        case homeCardAuthor
        case homeCardMeta
        case commentAuthor
        case commentPreviewAuthor
        case commentBody
        case commentMeta
        case videoDetailMetaAuthor
        case videoDetailBody
        case videoDetailEntryValue
        case relatedVideoTitle
        case metadata
        case tertiaryMetadata
        case action
        case badge
        case liveRoomTitle
        case liveChatName
        case liveChatBody
        case messageName
        case messagePreview
        case messageBody
        case settingsRow
        case settingsSubtitle
        case diagnostic

        var pointSize: CGFloat {
            switch self {
            case .pageTitle:
                return 34
            case .navigationTitle, .sectionTitle, .videoDetailTitle, .dynamicBody, .messageBody:
                return 17
            case .liveRoomTitle, .messageName, .settingsRow, .homeSingleTitle:
                return 16
            case .feedVideoTitle, .author, .commentBody:
                return 15
            case .compactVideoTitle, .homeCardTitle, .commentAuthor, .liveChatBody, .messagePreview,
                 .videoDetailBody, .videoDetailEntryValue, .relatedVideoTitle:
                return 14
            case .liveChatName, .homeCardAuthor, .settingsSubtitle, .commentPreviewAuthor, .videoDetailMetaAuthor:
                return 13
            case .compactAuthor, .metadata, .homeCardMeta, .commentMeta, .action, .diagnostic:
                return 12
            case .tertiaryMetadata, .badge:
                return 11
            }
        }

        var design: Design {
            self == .diagnostic ? .monospaced : .default
        }

        var nativeTextStyle: Font.TextStyle {
            switch self {
            case .pageTitle:
                return .largeTitle
            case .videoDetailTitle, .navigationTitle, .sectionTitle, .feedVideoTitle, .homeSingleTitle, .liveRoomTitle, .messageName:
                return .headline
            case .compactVideoTitle, .homeCardTitle, .commentAuthor, .commentBody, .liveChatBody, .messagePreview,
                 .videoDetailBody, .videoDetailEntryValue, .relatedVideoTitle:
                return .subheadline
            case .dynamicBody, .messageBody, .settingsRow:
                return .body
            case .author:
                return .subheadline
            case .compactAuthor, .homeCardAuthor, .liveChatName, .videoDetailMetaAuthor:
                return .footnote
            case .metadata, .commentPreviewAuthor, .settingsSubtitle:
                return .footnote
            case .action:
                return .subheadline
            case .commentMeta, .homeCardMeta:
                return .caption
            case .tertiaryMetadata:
                return .caption
            case .badge:
                return .caption2
            case .diagnostic:
                return .caption
            }
        }

        var nativeUITextStyle: UIFont.TextStyle {
            switch self {
            case .pageTitle:
                return .largeTitle
            case .videoDetailTitle, .navigationTitle, .sectionTitle, .feedVideoTitle, .homeSingleTitle, .liveRoomTitle, .messageName:
                return .headline
            case .compactVideoTitle, .homeCardTitle, .commentAuthor, .commentBody, .liveChatBody, .messagePreview,
                 .videoDetailBody, .videoDetailEntryValue, .relatedVideoTitle:
                return .subheadline
            case .dynamicBody, .messageBody, .settingsRow:
                return .body
            case .author:
                return .subheadline
            case .compactAuthor, .homeCardAuthor, .liveChatName, .videoDetailMetaAuthor:
                return .footnote
            case .metadata, .commentPreviewAuthor, .settingsSubtitle:
                return .footnote
            case .action:
                return .subheadline
            case .commentMeta, .homeCardMeta:
                return .caption1
            case .tertiaryMetadata:
                return .caption1
            case .badge:
                return .caption2
            case .diagnostic:
                return .caption1
            }
        }

        var nativeWeight: Weight? {
            switch self {
            case .pageTitle:
                return .bold
            case .videoDetailTitle, .compactVideoTitle, .homeCardTitle, .homeSingleTitle,
                 .commentAuthor, .badge, .videoDetailMetaAuthor:
                return .semibold
            case .liveChatName, .homeCardAuthor, .commentPreviewAuthor, .videoDetailEntryValue, .relatedVideoTitle:
                return .medium
            default:
                return nil
            }
        }

        /// Roles whose HIG size sits between system text styles: a fixed base size
        /// scaled by the matching style's `UIFontMetrics`, so Dynamic Type still applies.
        var usesScaledCustomBase: Bool {
            switch self {
            case .commentAuthor, .videoDetailBody, .videoDetailEntryValue, .relatedVideoTitle,
                 .homeCardTitle, .homeSingleTitle, .homeCardAuthor, .homeCardMeta:
                return true
            default:
                return false
            }
        }

        func nativeFont() -> Font {
            if let nativeWeight {
                return .system(
                    nativeTextStyle,
                    design: design.swiftUIDesign,
                    weight: nativeWeight.swiftUIWeight
                )
            }
            return .system(nativeTextStyle, design: design.swiftUIDesign)
        }

        func uiFont(contentSizeCategory: UIContentSizeCategory) -> UIFont {
            let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
            if usesScaledCustomBase {
                let baseFont = UIFont.systemFont(ofSize: pointSize, weight: (nativeWeight ?? .regular).uiKitWeight)
                return UIFontMetrics(forTextStyle: nativeUITextStyle).scaledFont(for: baseFont, compatibleWith: traits)
            }
            let preferredFont = UIFont.preferredFont(
                forTextStyle: nativeUITextStyle,
                compatibleWith: traits
            )
            let weightedFont = nativeWeight.map {
                UIFont.systemFont(ofSize: preferredFont.pointSize, weight: $0.uiKitWeight)
            } ?? preferredFont
            guard let design = design.uiKitDesign,
                  let descriptor = weightedFont.fontDescriptor.withDesign(design)
            else {
                return weightedFont
            }
            return UIFont(descriptor: descriptor, size: preferredFont.pointSize)
        }

    }

    enum Weight: Equatable {
        case regular
        case medium
        case semibold
        case bold

        var swiftUIWeight: Font.Weight {
            switch self {
            case .regular: return .regular
            case .medium: return .medium
            case .semibold: return .semibold
            case .bold: return .bold
            }
        }

        var uiKitWeight: UIFont.Weight {
            switch self {
            case .regular: return .regular
            case .medium: return .medium
            case .semibold: return .semibold
            case .bold: return .bold
            }
        }
    }

    enum Design {
        case `default`
        case monospaced

        var swiftUIDesign: Font.Design {
            switch self {
            case .default: return .default
            case .monospaced: return .monospaced
            }
        }

        var uiKitDesign: UIFontDescriptor.SystemDesign? {
            switch self {
            case .default: return nil
            case .monospaced: return .monospaced
            }
        }
    }

}

private struct AppTypographyModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let role: AppTypography.Role

    func body(content: Content) -> some View {
        if role.usesScaledCustomBase {
            content.font(Font(role.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)))
        } else {
            content.font(role.nativeFont())
        }
    }
}

extension View {
    func appTypography(_ role: AppTypography.Role, fallback _: Font) -> some View {
        modifier(AppTypographyModifier(role: role))
    }

    func appTypography(_ role: AppTypography.Role) -> some View {
        modifier(AppTypographyModifier(role: role))
    }

}

extension DynamicTypeSize {
    var uiContentSizeCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        default: return .large
        }
    }
}

enum FeedTypography {
    static let primaryTextSize: CGFloat = 15
    // Modest extra leading for dynamic bodies, separate from paragraph spacing.
    static let bodyLineSpacing: CGFloat = 3

    static let bodyFont: Font = .system(size: primaryTextSize, weight: .regular)
    static let titleFont: Font = .system(size: primaryTextSize, weight: .semibold)

    static let bodyUIFont = UIFont.systemFont(ofSize: primaryTextSize, weight: .regular)
    static let titleUIFont = UIFont.systemFont(ofSize: primaryTextSize, weight: .semibold)
}

private struct StandardPageHorizontalContentMarginsModifier: ViewModifier {
    nonisolated private struct Metrics: Equatable, Sendable {
        let leadingMargin: CGFloat
        let trailingChromeClearance: CGFloat
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var metrics: Metrics?
    let baseInset: CGFloat?
    let maxContentWidth: CGFloat

    func body(content: Content) -> some View {
        let sizeClass = horizontalSizeClass
        let baseInset = baseInset
        let maxContentWidth = maxContentWidth
        let leadingMargin = metrics?.leadingMargin ?? baseInset ?? LibraryStore.standardPageHorizontalInset
        let trailingChromeClearance = metrics?.trailingChromeClearance ?? 0

        content
            .onGeometryChange(for: Metrics.self) { proxy in
                let width = AdaptiveLayoutPolicy.safeContentWidth(for: proxy).rounded(.down)
                let inset = baseInset ?? AdaptiveLayoutPolicy.horizontalInset(
                    for: width,
                    horizontalSizeClass: sizeClass,
                    containerHeight: proxy.size.height
                )
                return Metrics(
                    leadingMargin: AdaptiveLayoutPolicy.readableHorizontalContentMargin(
                        containerWidth: width,
                        baseInset: inset,
                        maxContentWidth: maxContentWidth
                    ),
                    trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
                )
            } action: { newMetrics in
                metrics = newMetrics
            }
            .contentMargins(.leading, leadingMargin, for: .scrollContent)
            .contentMargins(.trailing, leadingMargin + trailingChromeClearance, for: .scrollContent)
    }
}

extension View {
    /// Applies horizontal content inset to scroll content and caps readable width
    /// on large displays (Duo unfolded landscape, iPad) while preserving full-width
    /// scrolling and edge scroll indicators. Omit the inset to use the viewport's
    /// adaptive page inset.
    func standardPageHorizontalContentMargins(
        _ inset: CGFloat? = nil,
        maxContentWidth: CGFloat = AdaptiveLayoutPolicy.formListMaxWidth
    ) -> some View {
        modifier(
            StandardPageHorizontalContentMarginsModifier(
                baseInset: inset,
                maxContentWidth: maxContentWidth
            )
        )
    }
}
