import SwiftUI
import UIKit

enum CommentTypography {
    static let bodyLineSpacing: CGFloat = 3
}

enum CommentPalette {
    static let bodyTextUI = dynamicColor(
        light: UIColor(red: 20 / 255, green: 20 / 255, blue: 22 / 255, alpha: 1),
        dark: UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
    )

    static let authorNameUI = dynamicColor(
        light: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.80),
        dark: UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.78)
    )

    static let previewAuthorNameUI = dynamicColor(
        light: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.60),
        dark: UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.60)
    )

    static let replyActionUI = dynamicColor(
        light: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.70),
        dark: UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.70)
    )

    static let secondaryMetaUI = dynamicColor(
        light: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.52),
        dark: UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.52)
    )

    static let tertiaryMetaUI = dynamicColor(
        light: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.34),
        dark: UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.34)
    )

    static var bodyText: Color { Color(uiColor: bodyTextUI) }
    static var authorName: Color { Color(uiColor: authorNameUI) }
    static var previewAuthorName: Color { Color(uiColor: previewAuthorNameUI) }
    static var replyAction: Color { Color(uiColor: replyActionUI) }
    static var secondaryMeta: Color { Color(uiColor: secondaryMetaUI) }
    static var tertiaryMeta: Color { Color(uiColor: tertiaryMetaUI) }

    private static func dynamicColor(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }
}

/// Comment-only entry point. Other uses of BiliEmoteText retain their own typography.
struct CommentBodyText: View {
    @Environment(\.appThemeTintColor) private var appTintColor

    let content: CommentContent?
    var font: Font = .subheadline
    var textColor: Color = CommentPalette.bodyText
    var emoteSize: CGFloat = 22
    var leadingName: String? = nil
    var leadingNameColor: Color = CommentPalette.previewAuthorName
    var linkColor: Color? = nil
    var showsLeadingUPBadge: Bool = false
    var showsLinkButtons: Bool = true
    var typographyRole: AppTypography.Role? = .commentBody
    var leadingNameTypographyRole: AppTypography.Role? = nil
    var onNonLinkTap: (() -> Void)? = nil
    var onExpand: (() -> Void)? = nil

    var body: some View {
        BiliEmoteText(
            content: content, font: font, textColor: textColor, emoteSize: emoteSize,
            leadingName: leadingName, leadingNameColor: leadingNameColor,
            linkColor: linkColor ?? appTintColor,
            showsLeadingUPBadge: showsLeadingUPBadge,
            lineSpacing: CommentTypography.bodyLineSpacing,
            showsLinkButtons: showsLinkButtons, typographyRole: typographyRole,
            leadingNameTypographyRole: leadingNameTypographyRole,
            onNonLinkTap: onNonLinkTap, onExpand: onExpand
        )
    }
}
