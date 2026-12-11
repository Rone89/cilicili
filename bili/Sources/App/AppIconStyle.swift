import UIKit

nonisolated enum AppIconStyle: String, CaseIterable, Identifiable, Sendable {
    case playGlass
    case classicRefined
    case kawaii
    case legacy

    static let defaultStyle: AppIconStyle = .playGlass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playGlass:
            "液态播放"
        case .classicRefined:
            "经典精修"
        case .kawaii:
            "灵动萌颜"
        case .legacy:
            "怀旧原版"
        }
    }

    var alternateIconName: String? {
        switch self {
        case .playGlass:
            nil
        case .classicRefined:
            "AppIconClassic"
        case .kawaii:
            "AppIconKawaii"
        case .legacy:
            "AppIconLegacy"
        }
    }

    static var declaredAlternateIconNames: [String] {
        allCases.compactMap(\.alternateIconName)
    }

    func previewAssetName(isDark: Bool) -> String {
        switch (self, isDark) {
        case (.playGlass, false):
            "AppIconPreviewPlayLight"
        case (.playGlass, true):
            "AppIconPreviewPlayDark"
        case (.classicRefined, false):
            "AppIconPreviewClassicLight"
        case (.classicRefined, true):
            "AppIconPreviewClassicDark"
        case (.kawaii, false):
            "AppIconPreviewKawaiiLight"
        case (.kawaii, true):
            "AppIconPreviewKawaiiDark"
        case (.legacy, false):
            "AppIconPreviewLegacyLight"
        case (.legacy, true):
            "AppIconPreviewLegacyDark"
        }
    }

    static func resolved(fromStoredRawValue rawValue: String?) -> AppIconStyle {
        guard let rawValue else { return .defaultStyle }
        if let exact = AppIconStyle(rawValue: rawValue) {
            return exact
        }
        switch rawValue {
        case "kawaiiTV":
            return .kawaii
        case "legacyClassic":
            return .legacy
        default:
            return .defaultStyle
        }
    }
}

@MainActor enum AppIconController {
    static func resolvedTargetIconName(for style: AppIconStyle) -> String? {
        style.alternateIconName
    }

    static func shouldUpdateAlternateIcon(
        currentAlternateIconName: String?,
        targetStyle: AppIconStyle
    ) -> Bool {
        currentAlternateIconName != targetStyle.alternateIconName
    }

    static func apply(_ style: AppIconStyle) {
        let application = UIApplication.shared
        let targetIconName = resolvedTargetIconName(for: style)
        guard application.supportsAlternateIcons,
              shouldUpdateAlternateIcon(
                  currentAlternateIconName: application.alternateIconName,
                  targetStyle: style
              )
        else { return }
        application.setAlternateIconName(targetIconName)
    }
}
