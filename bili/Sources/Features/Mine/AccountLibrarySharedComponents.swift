import SwiftUI
import UIKit

struct AccountLibraryButtonRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title: String
    let systemImage: String
    let badgeText: String?
    var iconBackgroundColor: Color? = nil
    init(title: String, systemImage: String, badgeText: String? = nil, iconBackgroundColor: Color? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.badgeText = badgeText
        self.iconBackgroundColor = iconBackgroundColor
    }
    var body: some View {
        HStack(spacing: SettingsRowIconBadge.titleSpacing) {
            if let iconBackgroundColor {
                SettingsRowIconBadge(systemImage: systemImage, color: iconBackgroundColor)
            } else {
                Image(systemName: systemImage).font(.system(size: 16, weight: .semibold)).foregroundStyle(appTintColor)
                    .frame(width: SettingsRowIconBadge.sideLength, height: SettingsRowIconBadge.sideLength)
                    .accessibilityHidden(true)
            }
            Text(title).appTypography(.settingsRow, fallback: .subheadline).foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let badgeText {
                Text(badgeText).appTypography(.badge, fallback: .caption2.weight(.bold)).foregroundStyle(.white)
                    .monospacedDigit().padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20).background(
                        Color(uiColor: AccountLibraryPresentationPolicy.unreadBadgeBackgroundUIColor()), in: Capsule()
                    ).accessibilityLabel("\(badgeText) 条未读")
            }
        }
    }
}

struct LibraryEmptyRow: View {
    let title, systemImage: String
    var body: some View {
        Label(title, systemImage: systemImage).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
    }
}

struct LibraryLoadingRow: View {
    let title: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(title).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide, alignment: .leading)
    }
}

struct LibraryLoadMoreTriggerRow: View {
    let title: String
    let loadMore: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle")
            Text(title)
        }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8).onAppear(
            perform: loadMore)
    }
}

struct LibraryErrorRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title, message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "exclamationmark.circle.fill").font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Button {
                Haptics.light()
                retry()
            } label: {
                Label("重试", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(appTintColor)
        }.padding(.vertical, 6)
    }
}

struct AccountLibraryRefreshToolbarButton: View {
    let isLoggedIn: Bool
    let isLoading: Bool
    let action: () async -> Void

    var body: some View {
        Button {
            Haptics.light()
            Task { await action() }
        } label: {
            if isLoading {
                ProgressView().controlSize(.small)
            } else {
                Label("刷新", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }
        }
        .tint(.primary)
        .foregroundStyle(.primary)
        .accessibilityLabel("刷新")
        .disabled(AccountLibraryToolbarPolicy.isRefreshDisabled(isLoggedIn: isLoggedIn, isLoading: isLoading))
    }
}

struct AccountLibraryToastOverlayModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var notice: SearchActionFeedbackNotice?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let notice {
                AccountLibraryToastBanner(message: notice.message, isSuccess: notice.isSuccess) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { self.notice = nil }
                }
            }
        }
    }
}

struct LibraryVideoSortMenu: View {
    @Binding var order: LibraryVideoOrder
    let identifier: String
    var body: some View {
        Menu {
            Picker(
                "排序",
                selection: Binding(
                    get: { order },
                    set: { next in
                        Haptics.light()
                        order = next
                    })
            ) {
                ForEach(LibraryVideoOrder.allCases) { option in Text(option.title).tag(option) }
            }
        } label: {
            Label("排序", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                .foregroundStyle(.primary)
                .frame(
                    minWidth: AccountLibraryPresentationPolicy.minimumControlSide,
                    minHeight: AccountLibraryPresentationPolicy.minimumControlSide
                )
                .contentShape(Rectangle())
        }.buttonStyle(.borderless).tint(.primary).foregroundStyle(.primary).accessibilityIdentifier(identifier).accessibilityValue(order.title)
    }
}

struct LibrarySearchField: View {
    @Binding var text: String
    let prompt: String
    let identifier: String
    @FocusState private var isFocused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text).focused($isFocused).submitLabel(.search).onSubmit { isFocused = false }
                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button {
                    Haptics.light()
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(
                            minWidth: AccountLibraryPresentationPolicy.minimumControlSide,
                            minHeight: AccountLibraryPresentationPolicy.minimumControlSide
                        )
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }
    }
}

enum LibraryVideoDateFormatter {
    @MainActor private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
    @MainActor private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    @MainActor static func string(from date: Date) -> String { formatter.string(from: date) }
    @MainActor static func timeString(from date: Date) -> String { timeFormatter.string(from: date) }
}

struct LibraryVideoRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    let item: AccountVideoEntry
    let timestampTitle: String
    var badgeText: String? = nil
    var formattedTimestampOverride: String? = nil
    var body: some View {
        let urlString = item.pic?.normalizedBiliURL()
        let totalDuration = item.duration ?? item.playbackDuration.map(Int.init)
        let coverDurationText = (totalDuration ?? 0) > 0 ? BiliFormatters.duration(totalDuration) : ""
        let coverSize = videoCoverAspectRatio.libraryRowCoverSize
        let thumbnailHeight = Int(videoCoverAspectRatio.height(forWidth: 288))
        let displayTimestamp =
            formattedTimestampOverride ?? "\(timestampTitle) \(LibraryVideoDateFormatter.string(from: item.savedAt))"
        let displayBadge = badgeText?.trimmedNil
        HStack(spacing: 10) {
            CachedRemoteImage(
                url: urlString.flatMap { URL(string: $0.biliCoverThumbnailURL(width: 288, height: thumbnailHeight)) },
                fallbackURL: urlString.flatMap(URL.init(string:)), targetPixelSize: 288
            ) { image in
                image.resizable().scaledToFill().frame(width: coverSize.width, height: coverSize.height).clipped()
            } placeholder: {
                BiliMediaPlaceholder(style: .video, phase: .loading, iconSize: 16)
            }.frame(width: coverSize.width, height: coverSize.height).overlay(alignment: .bottomTrailing) {
                if AccountLibraryPresentationPolicy.showsCoverDurationMicroCapsule, !coverDurationText.isEmpty {
                    VideoCoverDurationBadge(coverDurationText, maxWidth: 74, style: .lightweight)
                        .padding(4)
                }
            }.videoCoverSurface(cornerRadius: 8, shadowLevel: .subtle)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                if let displayBadge {
                    HStack(spacing: 6) {
                        Text(displayBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(softBadgeTextColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(appTintColor.opacity(0.12), in: Capsule())
                        if let ownerName = item.owner?.name, !ownerName.isEmpty {
                            Text(ownerName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                } else if let ownerName = item.owner?.name, !ownerName.isEmpty {
                    Text(ownerName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(BiliFormatters.compactCount(item.stat?.view), systemImage: "play.rectangle")
                            .monospacedDigit()
                        Text(displayTimestamp)
                            .monospacedDigit()
                    }.font(.caption2).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        Label(BiliFormatters.compactCount(item.stat?.view), systemImage: "play.rectangle")
                            .monospacedDigit()
                        Text(displayTimestamp)
                            .monospacedDigit()
                    }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if let resumeTime = item.resumeTime {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            AccountLibraryPresentationPolicy.resumeProgressLabel(
                                resumeTime: resumeTime, totalDuration: totalDuration)
                        ).font(.caption2.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(appTintColor)
                        if let progress = item.playbackProgress { ProgressView(value: progress).tint(appTintColor) }
                    }
                }
            }
        }.padding(.vertical, 3)
    }
}

struct FavoriteFolderRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let folder: FavoriteFolder
    var showsStatus = false
    var showsDisclosureIndicator = true
    var body: some View {
        HStack(spacing: 10) {
            folderCover
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                if showsStatus {
                    Text(
                        FavoriteFolderRowPolicy.statusSummary(
                            isDefault: folder.isDefaultFolder, hasAttr: folder.attr != nil,
                            isPrivate: folder.isPrivateFolder)
                    ).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Label("\(folder.mediaCount ?? 0) 个内容", systemImage: "play.rectangle.stack").monospacedDigit()
                    if folder.isFavorited {
                        Label("已收藏当前视频", systemImage: "star.fill").foregroundStyle(appTintColor)
                    }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let intro = folder.intro?.trimmingCharacters(in: .whitespacesAndNewlines), !intro.isEmpty {
                    Text(intro).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if showsDisclosureIndicator {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }.padding(.vertical, 3)
    }
    @ViewBuilder private var folderCover: some View {
        if let cover = folder.cover?.normalizedBiliURL(),
            let url = URL(string: cover.biliCoverThumbnailURL(width: 240, height: 240))
        {
            CachedRemoteImage(url: url, fallbackURL: URL(string: cover), targetPixelSize: 240) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                folderPlaceholder
            }.frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .mediaShadow(.subtle)
        } else {
            folderPlaceholder
        }
    }
    private var folderPlaceholder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appTintColor.opacity(0.12)).frame(
            width: 54, height: 54
        ).overlay { Image(systemName: "folder.fill").font(.title3.weight(.semibold)).foregroundStyle(appTintColor) }
    }
}

struct AccountLibraryToastBanner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let message: String
    var isSuccess: Bool = true
    let onDismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isSuccess ? Color.green : Color.orange)
                .accessibilityHidden(true)
            Text(message).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("关闭提示")
        }.padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
            .biliGlassEffect(in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("library.manage.toast")
            .task(id: message) {
                AccessibilityNotification.Announcement(message).post()
                guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
                try? await Task.sleep(for: .seconds(isSuccess ? 2.6 : 4.2))
                guard !Task.isCancelled else { return }
                onDismiss()
            }
    }
}

struct ConditionalSearchableModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var text: String
    let prompt: String
    func body(content: Content) -> some View {
        if isEnabled {
            content.searchable(text: $text, prompt: prompt)
        } else {
            content
        }
    }
}
