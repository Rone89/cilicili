import SwiftUI
import UIKit

enum AppManualFontSize: Int, CaseIterable, Identifiable {
    case extraSmall, small, medium, standard, large, extraLarge, extraExtraLarge, accessibility
    static let defaultValue: AppManualFontSize = .standard
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .extraSmall: "最小"
        case .small: "较小"
        case .medium: "小"
        case .standard: "标准"
        case .large: "大"
        case .extraLarge: "较大"
        case .extraExtraLarge: "特大"
        case .accessibility: "辅助大字"
        }
    }
    var contentSizeCategory: UIContentSizeCategory {
        switch self {
        case .extraSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .standard: .large
        case .large: .extraLarge
        case .extraLarge: .extraExtraLarge
        case .extraExtraLarge: .extraExtraExtraLarge
        case .accessibility: .accessibilityMedium
        }
    }
}

enum AppTypography {
    private struct UIFontCacheKey: Hashable {
        let role: Role
        let contentSizeCategory: UIContentSizeCategory
    }

    private static var uiFontCache: [UIFontCacheKey: UIFont] = [:]

    enum Role: String, Hashable {
        case pageTitle, navigationTitle, sectionTitle, videoDetailTitle, feedVideoTitle, compactVideoTitle
        case homeCardTitle, homeSingleTitle, dynamicBody, author, compactAuthor, homeCardAuthor, homeCardMeta
        case commentAuthor, commentPreviewAuthor, commentBody, commentMeta, videoDetailMetaAuthor, videoDetailBody
        case videoDetailEntryValue, relatedVideoTitle, metadata, tertiaryMetadata, action, badge, liveRoomTitle
        case liveChatName, liveChatBody, messageName, messagePreview, messageBody, settingsRow, settingsSubtitle
        case diagnostic
        var pointSize: CGFloat {
            switch self {
            case .pageTitle: 34
            case .navigationTitle, .sectionTitle, .videoDetailTitle, .dynamicBody, .messageBody: 17
            case .liveRoomTitle, .messageName, .settingsRow, .homeSingleTitle: 16
            case .feedVideoTitle, .author, .commentBody: 15
            case .compactVideoTitle, .homeCardTitle, .commentAuthor, .liveChatBody, .messagePreview, .videoDetailBody,
                .videoDetailEntryValue, .relatedVideoTitle:
                14
            case .liveChatName, .homeCardAuthor, .settingsSubtitle, .commentPreviewAuthor, .videoDetailMetaAuthor: 13
            case .compactAuthor, .metadata, .homeCardMeta, .commentMeta, .action, .diagnostic: 12
            case .tertiaryMetadata, .badge: 11
            }
        }
        var design: Design { self == .diagnostic ? .monospaced : .default }
        var nativeTextStyle: Font.TextStyle {
            switch self {
            case .pageTitle: .largeTitle
            case .videoDetailTitle, .navigationTitle, .sectionTitle, .feedVideoTitle, .homeSingleTitle, .liveRoomTitle,
                .messageName:
                .headline
            case .compactVideoTitle, .homeCardTitle, .commentAuthor, .commentBody, .liveChatBody, .messagePreview,
                .videoDetailBody, .videoDetailEntryValue, .relatedVideoTitle, .author, .action:
                .subheadline
            case .dynamicBody, .messageBody, .settingsRow: .body
            case .compactAuthor, .homeCardAuthor, .liveChatName, .videoDetailMetaAuthor, .metadata,
                .commentPreviewAuthor, .settingsSubtitle:
                .footnote
            case .commentMeta, .homeCardMeta, .tertiaryMetadata, .diagnostic: .caption
            case .badge: .caption2
            }
        }
        var nativeUITextStyle: UIFont.TextStyle {
            switch self {
            case .pageTitle: .largeTitle
            case .videoDetailTitle, .navigationTitle, .sectionTitle, .feedVideoTitle, .homeSingleTitle, .liveRoomTitle,
                .messageName:
                .headline
            case .compactVideoTitle, .homeCardTitle, .commentAuthor, .commentBody, .liveChatBody, .messagePreview,
                .videoDetailBody, .videoDetailEntryValue, .relatedVideoTitle, .author, .action:
                .subheadline
            case .dynamicBody, .messageBody, .settingsRow: .body
            case .compactAuthor, .homeCardAuthor, .liveChatName, .videoDetailMetaAuthor, .metadata,
                .commentPreviewAuthor, .settingsSubtitle:
                .footnote
            case .commentMeta, .homeCardMeta, .tertiaryMetadata, .diagnostic: .caption1
            case .badge: .caption2
            }
        }
        var nativeWeight: Weight? {
            switch self {
            case .pageTitle: .bold
            case .videoDetailTitle, .compactVideoTitle, .homeCardTitle, .homeSingleTitle, .commentAuthor, .badge,
                .videoDetailMetaAuthor:
                .semibold
            case .liveChatName, .homeCardAuthor, .commentPreviewAuthor, .videoDetailEntryValue, .relatedVideoTitle:
                .medium
            default: nil
            }
        }
        var usesScaledCustomBase: Bool {
            switch self {
            case .commentAuthor, .videoDetailBody, .videoDetailEntryValue, .relatedVideoTitle, .homeCardTitle,
                .homeSingleTitle, .homeCardAuthor, .homeCardMeta:
                true
            default: false
            }
        }
        func nativeFont() -> Font {
            if let nativeWeight {
                return .system(nativeTextStyle, design: design.swiftUIDesign, weight: nativeWeight.swiftUIWeight)
            }
            return .system(nativeTextStyle, design: design.swiftUIDesign)
        }
        func uiFont(contentSizeCategory: UIContentSizeCategory) -> UIFont {
            let key = UIFontCacheKey(role: self, contentSizeCategory: contentSizeCategory)
            if let cached = AppTypography.uiFontCache[key] {
                return cached
            }
            let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
            let resolved: UIFont
            if usesScaledCustomBase {
                let baseFont = UIFont.systemFont(ofSize: pointSize, weight: (nativeWeight ?? .regular).uiKitWeight)
                resolved = UIFontMetrics(forTextStyle: nativeUITextStyle).scaledFont(for: baseFont, compatibleWith: traits)
            } else {
                let preferred = UIFont.preferredFont(forTextStyle: nativeUITextStyle, compatibleWith: traits)
                let weighted =
                    nativeWeight.map { UIFont.systemFont(ofSize: preferred.pointSize, weight: $0.uiKitWeight) } ?? preferred
                if let design = design.uiKitDesign, let descriptor = weighted.fontDescriptor.withDesign(design) {
                    resolved = UIFont(descriptor: descriptor, size: preferred.pointSize)
                } else {
                    resolved = weighted
                }
            }
            AppTypography.uiFontCache[key] = resolved
            return resolved
        }
    }
    enum Weight: Equatable {
        case regular, medium, semibold, bold
        var swiftUIWeight: Font.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            }
        }
        var uiKitWeight: UIFont.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            }
        }
    }
    enum Design {
        case `default`, monospaced
        var swiftUIDesign: Font.Design { self == .monospaced ? .monospaced : .default }
        var uiKitDesign: UIFontDescriptor.SystemDesign? { self == .monospaced ? .monospaced : nil }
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
    func appTypography(_ role: AppTypography.Role) -> some View { modifier(AppTypographyModifier(role: role)) }
}

extension DynamicTypeSize {
    var uiContentSizeCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        default: .large
        }
    }
}

enum FeedTypography {
    static let primaryTextSize: CGFloat = 15
    static let bodyLineSpacing: CGFloat = 3
    static let bodyFont: Font = .system(size: primaryTextSize, weight: .regular)
    static let titleFont: Font = .system(size: primaryTextSize, weight: .semibold)
    static let bodyUIFont = UIFont.systemFont(ofSize: primaryTextSize, weight: .regular)
    static let titleUIFont = UIFont.systemFont(ofSize: primaryTextSize, weight: .semibold)
}

private struct StandardPageHorizontalContentMarginsModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @State private var metrics: AdaptiveViewportGeometry?
    let baseInset: CGFloat?
    let maxContentWidth: CGFloat
    func body(content: Content) -> some View {
        let isDuoFullWidthDisplay = isDuoFoldedCoverDisplay || isDuoUnfoldedInnerDisplay
        let leadingMargin = metrics.map {
            AdaptiveLayoutPolicy.standardPageLeadingMargin(
                containerSize: $0.safeSize, horizontalSizeClass: horizontalSizeClass, explicitBaseInset: baseInset,
                maxContentWidth: maxContentWidth, adaptiveEnabled: true)
        } ?? baseInset ?? LibraryStore.standardPageHorizontalInset
        let trailingChromeClearance = metrics?.trailingChromeClearance ?? 0
        let styled = content.onAdaptiveViewportChange(.scrollMargins) { newMetrics in
            if metrics != newMetrics { metrics = newMetrics }
        }.contentMargins(.leading, leadingMargin, for: .scrollContent).contentMargins(
            .trailing, leadingMargin + trailingChromeClearance, for: .scrollContent
        ).background {
            DuoCoverTrailingSafeAreaNeutralizer(isActive: isDuoFullWidthDisplay)
                .frame(width: 0, height: 0).allowsHitTesting(false)
        }
        if isDuoFullWidthDisplay {
            styled.ignoresSafeArea(.container, edges: .trailing)
        } else {
            styled
        }
    }
}

extension View {
    func standardPageHorizontalContentMargins(
        _ inset: CGFloat? = nil, maxContentWidth: CGFloat = AdaptiveLayoutPolicy.formListMaxWidth
    ) -> some View {
        modifier(StandardPageHorizontalContentMarginsModifier(baseInset: inset, maxContentWidth: maxContentWidth))
    }
}

enum CommentTypography { static let bodyLineSpacing: CGFloat = 3 }

enum CommentPalette {
    static let bodyTextUI = dynamicColor(
        light: UIColor(red: 20 / 255, green: 20 / 255, blue: 22 / 255, alpha: 1),
        lightHighContrast: .black,
        dark: UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1),
        darkHighContrast: .white)
    static let authorNameUI = metaColor(lightAlpha: 0.88, lightHighContrastAlpha: 0.96, darkAlpha: 0.86, darkHighContrastAlpha: 0.96)
    static let previewAuthorNameUI = metaColor(lightAlpha: 0.78, lightHighContrastAlpha: 0.88, darkAlpha: 0.74, darkHighContrastAlpha: 0.88)
    static let replyActionUI = metaColor(lightAlpha: 0.82, lightHighContrastAlpha: 0.92, darkAlpha: 0.80, darkHighContrastAlpha: 0.92)
    static let secondaryMetaUI = metaColor(lightAlpha: 0.78, lightHighContrastAlpha: 0.88, darkAlpha: 0.74, darkHighContrastAlpha: 0.86)
    static let tertiaryMetaUI = metaColor(lightAlpha: 0.74, lightHighContrastAlpha: 0.86, darkAlpha: 0.66, darkHighContrastAlpha: 0.82)
    static var bodyText: Color { Color(uiColor: bodyTextUI) }
    static var authorName: Color { Color(uiColor: authorNameUI) }
    static var previewAuthorName: Color { Color(uiColor: previewAuthorNameUI) }
    static var replyAction: Color { Color(uiColor: replyActionUI) }
    static var secondaryMeta: Color { Color(uiColor: secondaryMetaUI) }
    static var tertiaryMeta: Color { Color(uiColor: tertiaryMetaUI) }
    private static func metaColor(
        lightAlpha: CGFloat, lightHighContrastAlpha: CGFloat, darkAlpha: CGFloat, darkHighContrastAlpha: CGFloat
    ) -> UIColor {
        dynamicColor(
            light: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: lightAlpha),
            lightHighContrast: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: lightHighContrastAlpha),
            dark: UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: darkAlpha),
            darkHighContrast: UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: darkHighContrastAlpha))
    }
    private static func dynamicColor(
        light: UIColor, lightHighContrast: UIColor, dark: UIColor, darkHighContrast: UIColor
    ) -> UIColor {
        UIColor { traits in
            let isHigh = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark { return isHigh ? darkHighContrast : dark }
            return isHigh ? lightHighContrast : light
        }
    }
}

struct CommentBodyText: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let content: CommentContent?
    var font: Font = .subheadline
    var textColor: Color = CommentPalette.bodyText
    var emoteSize: CGFloat = 22
    var leadingName: String? = nil
    var leadingNameColor: Color = CommentPalette.previewAuthorName
    var linkColor: Color? = nil
    var showsLeadingUPBadge = false
    var showsLinkButtons = true
    var typographyRole: AppTypography.Role? = .commentBody
    var leadingNameTypographyRole: AppTypography.Role? = nil
    var onNonLinkTap: (() -> Void)? = nil
    var onExpand: (() -> Void)? = nil
    var body: some View {
        BiliEmoteText(
            content: content, font: font, textColor: textColor, emoteSize: emoteSize, leadingName: leadingName,
            leadingNameColor: leadingNameColor, linkColor: linkColor ?? appTintColor,
            showsLeadingUPBadge: showsLeadingUPBadge, lineSpacing: CommentTypography.bodyLineSpacing,
            showsLinkButtons: showsLinkButtons, typographyRole: typographyRole,
            leadingNameTypographyRole: leadingNameTypographyRole, onNonLinkTap: onNonLinkTap, onExpand: onExpand)
    }
}
