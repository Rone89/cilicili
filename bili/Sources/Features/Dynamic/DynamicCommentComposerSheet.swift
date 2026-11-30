import SwiftUI

struct DynamicCommentComposerTarget: Identifiable, Equatable, Sendable {
    let rootID: Int?
    let parentID: Int?
    let authorName: String?
    let authorMID: Int?

    init(
        rootID: Int?,
        parentID: Int?,
        authorName: String?,
        authorMID: Int? = nil
    ) {
        self.rootID = rootID
        self.parentID = parentID
        self.authorName = authorName
        self.authorMID = authorMID
    }

    static let dynamic = DynamicCommentComposerTarget(
        rootID: nil,
        parentID: nil,
        authorName: nil,
        authorMID: nil
    )

    static func reply(root: Comment, parent: Comment) -> DynamicCommentComposerTarget {
        DynamicCommentComposerTarget(
            rootID: root.rpid,
            parentID: parent.rpid,
            authorName: parent.member?.uname,
            authorMID: parent.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty.flatMap(Int.init)
        )
    }

    var id: String {
        guard let rootID, let parentID else { return "dynamic" }
        return "reply:\(rootID):\(parentID)"
    }

    var title: String {
        authorName == nil ? "发表评论" : "回复评论"
    }

    var prompt: String {
        guard let authorName, !authorName.isEmpty else { return "友善发言，理性讨论" }
        return "回复 @\(authorName)"
    }
}

struct DynamicInlineCommentEmotePicker: View {
    @Environment(\.appThemeTintColor) private var appTintColor

    let packages: [CommentEmotePackageModel]
    let selectedPackageID: Int?
    let onSelectPackage: ((Int) -> Void)?
    var bottomSafeAreaInset: CGFloat = 0
    var deleteButtonTrailingInset: CGFloat = 34
    let onSelectEmote: (BiliInlineEmote, Bool) -> Void
    var onDelete: (() -> Void)? = nil

    @State private var localSelectedPackageID: Int?

    init(
        emotes: [BiliInlineEmote],
        bottomSafeAreaInset: CGFloat = 0,
        deleteButtonTrailingInset: CGFloat = 34,
        onSelect: @escaping (String) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.packages = emotes.isEmpty ? [] : [
            CommentEmotePackageModel(
                id: 0,
                title: "默认",
                iconURL: emotes.first?.displayURL,
                type: 1,
                emoteSizeTier: 1,
                emotes: emotes
            )
        ]
        self.selectedPackageID = 0
        self.onSelectPackage = nil
        self.bottomSafeAreaInset = bottomSafeAreaInset
        self.deleteButtonTrailingInset = deleteButtonTrailingInset
        self.onSelectEmote = { emote, _ in onSelect(emote.token) }
        self.onDelete = onDelete
    }

    init(
        packages: [CommentEmotePackageModel],
        selectedPackageID: Int?,
        onSelectPackage: @escaping (Int) -> Void,
        bottomSafeAreaInset: CGFloat = 0,
        deleteButtonTrailingInset: CGFloat = 34,
        onSelectEmote: @escaping (BiliInlineEmote, Bool) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.packages = packages
        self.selectedPackageID = selectedPackageID
        self.onSelectPackage = onSelectPackage
        self.bottomSafeAreaInset = bottomSafeAreaInset
        self.deleteButtonTrailingInset = deleteButtonTrailingInset
        self.onSelectEmote = onSelectEmote
        self.onDelete = onDelete
    }

    private var activePackage: CommentEmotePackageModel? {
        let preferredID = selectedPackageID ?? localSelectedPackageID
        if let preferredID,
           let matched = packages.first(where: { $0.id == preferredID }) {
            return matched
        }
        return packages.first
    }

    private func columns(for package: CommentEmotePackageModel) -> [GridItem] {
        if package.isTextEmotePackage {
            return Array(repeating: GridItem(.flexible(minimum: 64), spacing: 6), count: 4)
        }
        if package.isLargeEmotePackage {
            return Array(repeating: GridItem(.flexible(minimum: 52), spacing: 6), count: 5)
        }
        return Array(repeating: GridItem(.flexible(minimum: 40), spacing: 4), count: 7)
    }

    private var panelShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 24,
            bottomLeadingRadius: bottomSafeAreaInset > 0 ? 0 : 24,
            bottomTrailingRadius: bottomSafeAreaInset > 0 ? 0 : 24,
            topTrailingRadius: 24,
            style: .continuous
        )
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                if let activePackage {
                    ScrollView {
                        LazyVGrid(columns: columns(for: activePackage), spacing: 6) {
                            ForEach(activePackage.emotes, id: \.token) { emote in
                                Button {
                                    onSelectEmote(emote, activePackage.isTextEmotePackage)
                                } label: {
                                    emoteCell(emote, in: activePackage)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(emote.token)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, onDelete == nil ? 8 : 56)
                        .padding(.bottom, packages.count > 1 ? 8 : (8 + bottomSafeAreaInset))
                    }
                    .id(activePackage.id)

                    if packages.count > 1 {
                        Divider()
                            .opacity(0.45)
                        packageTabBar(activePackageID: activePackage.id)
                    }
                } else {
                    ContentUnavailableView("暂无可用表情", systemImage: "face.smiling")
                }
            }

            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "delete.left")
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .padding(.top, 12)
                .padding(.trailing, deleteButtonTrailingInset)
                .accessibilityLabel("删除")
                .accessibilityHint("删除光标前的文字或表情")
                .accessibilityIdentifier("dynamic.comment.emotePicker.delete")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(panelShape)
        .background {
            Color.clear
                .biliGlassEffect(
                    interactive: true,
                    in: panelShape
                )
        }
        .accessibilityIdentifier("dynamic.comment.emotePicker")
    }

    @ViewBuilder
    private func emoteCell(
        _ emote: BiliInlineEmote,
        in package: CommentEmotePackageModel
    ) -> some View {
        if package.isTextEmotePackage {
            Text(emote.token)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    Color(uiColor: .secondarySystemFill).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
        } else {
            let iconDimension: CGFloat = package.isLargeEmotePackage ? 48 : 36
            let minRowHeight: CGFloat = package.isLargeEmotePackage ? 56 : 48
            CachedRemoteImage(
                url: emote.displayURL.flatMap(URL.init(string:)),
                targetPixelSize: package.isLargeEmotePackage ? 144 : 96
            ) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "face.smiling")
                    .foregroundStyle(.secondary)
            }
            .frame(width: iconDimension, height: iconDimension)
            .frame(maxWidth: .infinity, minHeight: minRowHeight)
        }
    }

    private func packageTabBar(activePackageID: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(packages) { package in
                    let isSelected = package.id == activePackageID
                    Button {
                        localSelectedPackageID = package.id
                        onSelectPackage?(package.id)
                    } label: {
                        Group {
                            if let iconURL = package.iconURL.flatMap(URL.init(string:)) {
                                CachedRemoteImage(url: iconURL, targetPixelSize: 72) { image in
                                    image.resizable().scaledToFit()
                                } placeholder: {
                                    Text(String(package.title.prefix(2)))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(width: 24, height: 24)
                            } else {
                                Text(String(package.title.prefix(3)))
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                    .foregroundStyle(isSelected ? appTintColor : .secondary)
                            }
                        }
                        .frame(minWidth: 38, minHeight: 32)
                        .padding(.horizontal, 6)
                        .background(
                            isSelected ? appTintColor.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(package.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("dynamic.comment.emotePicker.package.\(package.id)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, max(6, bottomSafeAreaInset))
        }
        .accessibilityIdentifier("dynamic.comment.emotePicker.packages")
    }
}
