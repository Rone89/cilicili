import SwiftUI
import UIKit

nonisolated enum VideoDetailCoAuthorStripPolicy {
    static let compactAvatarSide: CGFloat = 38
    static let wideAvatarSide: CGFloat = 40
    static let portraitAvatarSide: CGFloat = 40
    static let followBadgeSide: CGFloat = 16
    static let avatarToTextSpacing: CGFloat = 8
    static let nameToRoleSpacing: CGFloat = 2
    static let itemSpacing: CGFloat = 14
    static let maxNameTextWidth: CGFloat = 112
    static let rowHeight: CGFloat = 44
    static let fadeMaskEdgeWidth: CGFloat = 22

    static func resolvedMembers(staff: [VideoStaffMember], primaryOwner: VideoOwner?) -> [VideoStaffMember] {
        guard staff.count >= 2 else { return [] }
        var seen = Set<Int>()
        let unique = staff.filter { $0.mid > 0 && seen.insert($0.mid).inserted }
        guard unique.count >= 2 else { return [] }
        if let primaryMID = primaryOwner?.mid, primaryMID > 0,
            let index = unique.firstIndex(where: { $0.mid == primaryMID }),
            index > 0
        {
            var reordered = unique
            let primary = reordered.remove(at: index)
            reordered.insert(primary, at: 0)
            return reordered
        }
        return unique
    }

    static func roleText(for member: VideoStaffMember, at index: Int, primaryOwnerMID: Int?) -> String {
        let isPrimary = index == 0 || (primaryOwnerMID != nil && member.mid == primaryOwnerMID)
        return member.displayRole(isPrimary: isPrimary)
    }

    static func showsFollowControls(for memberMID: Int, currentUserMID: Int?) -> Bool {
        memberMID > 0 && currentUserMID != memberMID
    }

    static func followMenuTitle(isFollowing: Bool) -> String {
        isFollowing ? "取消关注" : "关注"
    }

    static func followMenuSymbol(isFollowing: Bool) -> String {
        isFollowing ? "checkmark" : "person.badge.plus"
    }
}

// MARK: - SwiftUI Co-Author Strip (Used by Portrait Feed & SwiftUI Detail Fallback)

enum VideoDetailCoAuthorStripStyle {
    case detail
    case portrait

    var avatarSide: CGFloat {
        switch self {
        case .detail: VideoDetailCoAuthorStripPolicy.compactAvatarSide
        case .portrait: VideoDetailCoAuthorStripPolicy.portraitAvatarSide
        }
    }
}

struct VideoDetailCoAuthorStripView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let members: [VideoStaffMember]
    let primaryOwnerMID: Int?
    let currentUserMID: Int?
    let style: VideoDetailCoAuthorStripStyle
    let isFollowing: (Int) -> Bool
    let isMutatingFollow: (Int) -> Bool
    let onFollowMID: (Int) -> Void
    let onOpenSpace: (VideoOwner) -> Void

    @State private var fadeState = ScrollFadeState()

    private struct ScrollFadeState: Equatable {
        var fadesLeading = false
        var fadesTrailing = false
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: VideoDetailCoAuthorStripPolicy.itemSpacing) {
                ForEach(Array(members.enumerated()), id: \.element.mid) { index, member in
                    coAuthorItem(member: member, index: index)
                }
            }
            .padding(.trailing, fadeState.fadesTrailing ? 8 : 0)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onScrollGeometryChange(for: ScrollFadeState.self) { geometry in
            let maxOffset = geometry.contentSize.width - geometry.containerSize.width
            guard maxOffset > 2 else { return ScrollFadeState() }
            let offsetX = geometry.contentOffset.x + geometry.contentInsets.leading
            return ScrollFadeState(
                fadesLeading: offsetX > 3,
                fadesTrailing: offsetX < maxOffset - 3)
        } action: { _, next in
            if fadeState != next { fadeState = next }
        }
        .mask {
            edgeFadeMask
        }
        .frame(minHeight: VideoDetailCoAuthorStripPolicy.rowHeight, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(
            style == .portrait ? "ui.player.portraitFeed.coAuthorStrip" : "video.detail.coAuthorStrip")
    }

    @ViewBuilder private var edgeFadeMask: some View {
        if !fadeState.fadesLeading && !fadeState.fadesTrailing {
            Rectangle().fill(Color.black)
        } else {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let edgeFraction = min(VideoDetailCoAuthorStripPolicy.fadeMaskEdgeWidth / width, 0.20)
                let stops: [Gradient.Stop] = [
                    .init(color: fadeState.fadesLeading ? .clear : .black, location: 0),
                    .init(color: .black, location: fadeState.fadesLeading ? edgeFraction : 0),
                    .init(color: .black, location: fadeState.fadesTrailing ? (1 - edgeFraction) : 1),
                    .init(color: fadeState.fadesTrailing ? .clear : .black, location: 1),
                ]
                LinearGradient(gradient: Gradient(stops: stops), startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    private func coAuthorItem(member: VideoStaffMember, index: Int) -> some View {
        let following = isFollowing(member.mid)
        let mutating = isMutatingFollow(member.mid)
        let showsFollow = VideoDetailCoAuthorStripPolicy.showsFollowControls(
            for: member.mid, currentUserMID: currentUserMID)
        let roleText = VideoDetailCoAuthorStripPolicy.roleText(
            for: member, at: index, primaryOwnerMID: primaryOwnerMID)
        let avatarSide = style.avatarSide
        let avatarTopInset = max((VideoDetailCoAuthorStripPolicy.rowHeight - avatarSide) * 0.5, 0)

        return HStack(alignment: .top, spacing: VideoDetailCoAuthorStripPolicy.avatarToTextSpacing) {
            avatarMenu(
                member: member,
                roleText: roleText,
                isFollowing: following,
                isMutating: mutating,
                showsFollow: showsFollow,
                avatarSide: avatarSide)

            Button {
                Haptics.light()
                onOpenSpace(member.owner)
            } label: {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: VideoDetailCoAuthorStripPolicy.nameToRoleSpacing) {
                            nameText(member.name)
                            roleLabelText(roleText)
                        }
                        .padding(.vertical, avatarTopInset)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            nameText(member.name)
                            Spacer(minLength: VideoDetailCoAuthorStripPolicy.nameToRoleSpacing)
                            roleLabelText(roleText)
                        }
                        .frame(height: avatarSide, alignment: .leading)
                        .padding(.vertical, avatarTopInset)
                    }
                }
                .frame(maxWidth: VideoDetailCoAuthorStripPolicy.maxNameTextWidth, minHeight: VideoDetailCoAuthorStripPolicy.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(member.name)，\(roleText)")
            .accessibilityHint("打开个人空间")
            .accessibilityIdentifier(
                style == .portrait
                    ? "ui.player.portraitFeed.coAuthor.space.\(member.mid)"
                    : "video.detail.coAuthor.space.\(member.mid)")
        }
    }

    private func nameText(_ name: String) -> some View {
        Text(name)
            .font(
                style == .portrait
                    ? .system(size: 14.5, weight: .semibold)
                    : .subheadline.weight(.semibold)
            )
            .foregroundStyle(style == .portrait ? Color.white : Color.primary)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private func roleLabelText(_ roleText: String) -> some View {
        Text(roleText)
            .font(.caption)
            .foregroundStyle(
                style == .portrait ? Color.white.opacity(0.72) : Color.secondary
            )
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private func avatarMenu(
        member: VideoStaffMember,
        roleText: String,
        isFollowing: Bool,
        isMutating: Bool,
        showsFollow: Bool,
        avatarSide: CGFloat
    ) -> some View {
        Menu {
            Button {
                Haptics.light()
                onOpenSpace(member.owner)
            } label: {
                Label("进入个人空间", systemImage: "person.crop.rectangle")
            }
            .accessibilityIdentifier(
                style == .portrait
                    ? "ui.player.portraitFeed.coAuthor.menu.space.\(member.mid)"
                    : "video.detail.coAuthor.menu.space.\(member.mid)")

            if showsFollow {
                Button {
                    onFollowMID(member.mid)
                } label: {
                    Label(
                        VideoDetailCoAuthorStripPolicy.followMenuTitle(isFollowing: isFollowing),
                        systemImage: VideoDetailCoAuthorStripPolicy.followMenuSymbol(isFollowing: isFollowing))
                }
                .disabled(isMutating)
                .accessibilityIdentifier(
                    style == .portrait
                        ? "ui.player.portraitFeed.coAuthor.menu.follow.\(member.mid)"
                        : "video.detail.coAuthor.menu.follow.\(member.mid)")
            }
        } label: {
            PlaybackDetailOwnerAvatarImage(
                urlString: member.face,
                side: avatarSide,
                pixelSize: 120,
                showsShadow: style == .portrait,
                showsBorder: style == .detail
            )
            .overlay(alignment: .bottomTrailing) {
                if showsFollow {
                    followCornerBadge(isFollowing: isFollowing, isMutating: isMutating)
                }
            }
            .frame(
                minWidth: VideoDetailCoAuthorStripPolicy.rowHeight,
                minHeight: VideoDetailCoAuthorStripPolicy.rowHeight
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .tint(.primary)
        .modifier(PortraitDarkMenuModifier(appliesDarkScheme: style == .portrait))
        .accessibilityLabel("\(member.name)，\(roleText)，UP 主菜单")
        .accessibilityValue(showsFollow ? (isFollowing ? "已关注" : "未关注") : "")
        .accessibilityHint("查看个人空间或更改关注状态")
        .accessibilityIdentifier(
            style == .portrait
                ? "ui.player.portraitFeed.coAuthor.menu.\(member.mid)"
                : "video.detail.coAuthor.menu.\(member.mid)")
    }

    private func followCornerBadge(isFollowing: Bool, isMutating: Bool) -> some View {
        let ringColor: Color = style == .portrait ? Color.black.opacity(0.85) : VideoDetailTheme.background
        let fillColor: Color = {
            if isFollowing {
                return style == .portrait ? Color.white.opacity(0.24) : Color(uiColor: .label).opacity(0.16)
            }
            return appTintColor
        }()
        let iconColor: Color = {
            if isFollowing {
                return style == .portrait ? Color.white.opacity(0.92) : Color(uiColor: .label).opacity(0.82)
            }
            return .white
        }()
        return ZStack {
            Circle().fill(style == .portrait ? Color.black : VideoDetailTheme.background)
            Circle().fill(fillColor)
            if isMutating {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.6)
                    .tint(iconColor)
            } else {
                Image(systemName: isFollowing ? "checkmark" : "plus")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(iconColor)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
        }
        .frame(
            width: VideoDetailCoAuthorStripPolicy.followBadgeSide,
            height: VideoDetailCoAuthorStripPolicy.followBadgeSide
        )
        .overlay { Circle().stroke(ringColor, lineWidth: 2) }
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isFollowing)
        .accessibilityHidden(true)
        .offset(x: 2, y: 2)
    }
}

private struct PortraitDarkMenuModifier: ViewModifier {
    let appliesDarkScheme: Bool
    func body(content: Content) -> some View {
        if appliesDarkScheme {
            content.environment(\.colorScheme, .dark)
        } else {
            content
        }
    }
}

// MARK: - UIKit Native Co-Author Strip (Used by VideoDetailActionsNativeCollectionViewCell)

@MainActor final class VideoDetailNativeCoAuthorStripView: UIView, UIScrollViewDelegate {
    private let scrollView = UIScrollView()
    private let fadeMaskLayer = CAGradientLayer()
    private var itemViews: [CoAuthorItemView] = []
    private var displayedMIDs: [Int] = []
    private var avatarSide: CGFloat = VideoDetailCoAuthorStripPolicy.compactAvatarSide
    private var nameFont: UIFont = .systemFont(ofSize: 15, weight: .semibold)
    private var roleFont: UIFont = .preferredFont(forTextStyle: .caption1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        accessibilityIdentifier = "video.detail.coAuthorStrip"

        scrollView.backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.delaysContentTouches = false
        scrollView.clipsToBounds = true
        scrollView.delegate = self
        addSubview(scrollView)

        fadeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        members: [VideoStaffMember],
        primaryOwnerMID: Int?,
        currentUserMID: Int?,
        isFollowing: (Int) -> Bool,
        isMutatingFollow: (Int) -> Bool,
        avatarSide: CGFloat,
        nameFont: UIFont,
        roleFont: UIFont,
        appTintColor: UIColor,
        displayScale: CGFloat,
        animated: Bool,
        onFollowMID: @escaping (Int) -> Void,
        onOpenSpace: @escaping (VideoOwner) -> Void
    ) {
        self.avatarSide = avatarSide
        self.nameFont = nameFont
        self.roleFont = roleFont

        let nextMIDs = members.map(\.mid)
        let membersChanged = nextMIDs != displayedMIDs
        displayedMIDs = nextMIDs

        while itemViews.count < members.count {
            let view = CoAuthorItemView()
            scrollView.addSubview(view)
            itemViews.append(view)
        }
        while itemViews.count > members.count {
            itemViews.removeLast().removeFromSuperview()
        }

        for (index, member) in members.enumerated() {
            let roleText = VideoDetailCoAuthorStripPolicy.roleText(
                for: member, at: index, primaryOwnerMID: primaryOwnerMID)
            let showsFollow = VideoDetailCoAuthorStripPolicy.showsFollowControls(
                for: member.mid, currentUserMID: currentUserMID)
            itemViews[index].configure(
                member: member,
                roleText: roleText,
                isFollowing: isFollowing(member.mid),
                isMutating: isMutatingFollow(member.mid),
                showsFollow: showsFollow,
                avatarSide: avatarSide,
                nameFont: nameFont,
                roleFont: roleFont,
                appTintColor: appTintColor,
                displayScale: displayScale,
                animated: animated,
                onFollow: { onFollowMID(member.mid) },
                onOpenSpace: { onOpenSpace(member.owner) })
        }

        if membersChanged {
            scrollView.setContentOffset(.zero, animated: false)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        let rowHeight = max(bounds.height, VideoDetailCoAuthorStripPolicy.rowHeight)
        var cursorX: CGFloat = 0
        for (index, itemView) in itemViews.enumerated() {
            if index > 0 { cursorX += VideoDetailCoAuthorStripPolicy.itemSpacing }
            let width = itemView.measuredWidth(
                avatarSide: avatarSide, nameFont: nameFont, roleFont: roleFont)
            itemView.frame = CGRect(x: cursorX, y: 0, width: width, height: rowHeight)
            itemView.setNeedsLayout()
            cursorX += width
        }
        let trailingBreath: CGFloat = cursorX > bounds.width + 1 ? 8 : 0
        scrollView.contentSize = CGSize(width: cursorX + trailingBreath, height: rowHeight)
        scrollView.isScrollEnabled = scrollView.contentSize.width > bounds.width + 1
        updateFadeMask()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateFadeMask()
    }

    private func updateFadeMask() {
        let maxOffset = scrollView.contentSize.width - scrollView.bounds.width
        guard maxOffset > 1, bounds.width > 1 else {
            layer.mask = nil
            return
        }
        let offsetX = scrollView.contentOffset.x
        let fadesLeading = offsetX > 3
        let fadesTrailing = offsetX < maxOffset - 3
        guard fadesLeading || fadesTrailing else {
            layer.mask = nil
            return
        }
        let edgeFraction = Double(min(VideoDetailCoAuthorStripPolicy.fadeMaskEdgeWidth / bounds.width, 0.20))
        let opaque = UIColor.black.cgColor
        let clear = UIColor.clear.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMaskLayer.frame = bounds
        fadeMaskLayer.colors = [
            fadesLeading ? clear : opaque,
            opaque,
            opaque,
            fadesTrailing ? clear : opaque,
        ]
        fadeMaskLayer.locations = [
            0,
            NSNumber(value: fadesLeading ? edgeFraction : 0),
            NSNumber(value: fadesTrailing ? (1 - edgeFraction) : 1),
            1,
        ]
        if layer.mask !== fadeMaskLayer {
            layer.mask = fadeMaskLayer
        }
        CATransaction.commit()
    }

    var scrollViewForTesting: UIScrollView { scrollView }
    var itemCountForTesting: Int { itemViews.count }
    func itemFrameForTesting(at index: Int) -> CGRect { itemViews[index].frame }
    func avatarAndNameTopDeltaForTesting(at index: Int) -> CGFloat { itemViews[index].avatarAndNameTopDelta }
    func avatarAndRoleBottomDeltaForTesting(at index: Int) -> CGFloat { itemViews[index].avatarAndRoleBottomDelta }
    func avatarMenuForTesting(at index: Int) -> UIMenu? { itemViews[index].avatarButton.menu }
    func triggerNameTapForTesting(at index: Int) { itemViews[index].triggerNameTap() }

    private final class CoAuthorItemView: UIView {
        let avatarButton = UIButton(type: .custom)
        private let avatarView = VideoDetailNativeOwnerAvatarView()
        private let followBadgeView = VideoDetailNativeFollowCornerBadgeView()
        private let textControl = UIControl()
        private let nameLabel = UILabel()
        private let roleLabel = UILabel()

        private var avatarSide: CGFloat = VideoDetailCoAuthorStripPolicy.compactAvatarSide
        private var onOpenSpace: (() -> Void)?

        var avatarAndNameTopDelta: CGFloat {
            abs(avatarView.convert(avatarView.bounds, to: self).minY - nameLabel.convert(nameLabel.bounds, to: self).minY)
        }

        var avatarAndRoleBottomDelta: CGFloat {
            abs(avatarView.convert(avatarView.bounds, to: self).maxY - roleLabel.convert(roleLabel.bounds, to: self).maxY)
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            clipsToBounds = false

            avatarButton.backgroundColor = .clear
            avatarButton.clipsToBounds = false
            avatarButton.showsMenuAsPrimaryAction = true
            avatarButton.addSubview(avatarView)
            avatarButton.addSubview(followBadgeView)
            addSubview(avatarButton)

            textControl.backgroundColor = .clear
            textControl.addTarget(self, action: #selector(handleTextTap), for: .touchUpInside)
            textControl.addTarget(self, action: #selector(handleTextTouchDown), for: [.touchDown, .touchDragEnter])
            textControl.addTarget(
                self, action: #selector(handleTextTouchUp),
                for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
            addSubview(textControl)

            nameLabel.textColor = .label
            nameLabel.numberOfLines = 1
            nameLabel.lineBreakMode = .byTruncatingTail
            nameLabel.isUserInteractionEnabled = false
            textControl.addSubview(nameLabel)

            roleLabel.textColor = .secondaryLabel
            roleLabel.numberOfLines = 1
            roleLabel.lineBreakMode = .byTruncatingTail
            roleLabel.isUserInteractionEnabled = false
            textControl.addSubview(roleLabel)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func configure(
            member: VideoStaffMember,
            roleText: String,
            isFollowing: Bool,
            isMutating: Bool,
            showsFollow: Bool,
            avatarSide: CGFloat,
            nameFont: UIFont,
            roleFont: UIFont,
            appTintColor: UIColor,
            displayScale: CGFloat,
            animated: Bool,
            onFollow: @escaping () -> Void,
            onOpenSpace: @escaping () -> Void
        ) {
            self.avatarSide = avatarSide
            self.onOpenSpace = onOpenSpace

            avatarView.configure(urlString: member.face, showsSubtleBorder: true, displayScale: displayScale)
            followBadgeView.isHidden = !showsFollow
            if showsFollow {
                followBadgeView.configure(isFollowing: isFollowing, appTintColor: appTintColor, animated: animated)
                followBadgeView.alpha = isMutating ? 0.55 : 1
            }

            let spaceAction = UIAction(
                title: "进入个人空间",
                image: UIImage(systemName: "person.crop.rectangle")
            ) { _ in
                Haptics.light()
                onOpenSpace()
            }
            spaceAction.accessibilityIdentifier = "video.detail.coAuthor.menu.space.\(member.mid)"

            var menuChildren: [UIAction] = [spaceAction]
            if showsFollow {
                let followAction = UIAction(
                    title: VideoDetailCoAuthorStripPolicy.followMenuTitle(isFollowing: isFollowing),
                    image: UIImage(systemName: VideoDetailCoAuthorStripPolicy.followMenuSymbol(isFollowing: isFollowing)),
                    attributes: isMutating ? .disabled : []
                ) { _ in
                    onFollow()
                }
                followAction.accessibilityIdentifier = "video.detail.coAuthor.menu.follow.\(member.mid)"
                menuChildren.append(followAction)
            }
            avatarButton.menu = UIMenu(title: "", children: menuChildren)
            avatarButton.accessibilityLabel = "\(member.name)，\(roleText)，UP 主菜单"
            avatarButton.accessibilityValue = showsFollow ? (isFollowing ? "已关注" : "未关注") : ""
            avatarButton.accessibilityHint = "查看个人空间或更改关注状态"
            avatarButton.accessibilityIdentifier = "video.detail.coAuthor.menu.\(member.mid)"

            if nameLabel.font != nameFont { nameLabel.font = nameFont }
            if nameLabel.text != member.name { nameLabel.text = member.name }
            if roleLabel.font != roleFont { roleLabel.font = roleFont }
            if roleLabel.text != roleText { roleLabel.text = roleText }

            textControl.isAccessibilityElement = true
            textControl.accessibilityTraits = .button
            textControl.accessibilityLabel = "\(member.name)，\(roleText)"
            textControl.accessibilityHint = "打开个人空间"
            textControl.accessibilityIdentifier = "video.detail.coAuthor.space.\(member.mid)"

            setNeedsLayout()
        }

        func measuredWidth(avatarSide: CGFloat, nameFont: UIFont, roleFont: UIFont) -> CGFloat {
            let nameW = ceil(((nameLabel.text ?? "") as NSString).size(withAttributes: [.font: nameFont]).width)
            let roleW = ceil(((roleLabel.text ?? "") as NSString).size(withAttributes: [.font: roleFont]).width)
            let textW = min(max(nameW, roleW), VideoDetailCoAuthorStripPolicy.maxNameTextWidth)
            return ceil(avatarSide + VideoDetailCoAuthorStripPolicy.avatarToTextSpacing + textW)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let rowH = bounds.height
            let avatarHitWidth = max(avatarSide, VideoDetailCoAuthorStripPolicy.rowHeight)
            avatarButton.frame = CGRect(x: 0, y: 0, width: avatarHitWidth, height: rowH)

            let avatarOriginX: CGFloat = 0
            let avatarOriginY = max((rowH - avatarSide) * 0.5, 0)
            avatarView.frame = CGRect(x: avatarOriginX, y: avatarOriginY, width: avatarSide, height: avatarSide)

            let badgeSide = VideoDetailCoAuthorStripPolicy.followBadgeSide
            followBadgeView.frame = CGRect(
                x: avatarView.frame.maxX - badgeSide + 2,
                y: avatarView.frame.maxY - badgeSide + 2,
                width: badgeSide,
                height: badgeSide)

            let textX = avatarView.frame.maxX + VideoDetailCoAuthorStripPolicy.avatarToTextSpacing
            let textWidth = max(bounds.width - textX, 0)
            textControl.frame = CGRect(x: textX, y: 0, width: textWidth, height: rowH)

            let nameH = ceil(nameLabel.font.lineHeight)
            let roleH = ceil(roleLabel.font.lineHeight)
            // Name top aligns strictly with avatar top; role bottom aligns strictly with avatar bottom.
            nameLabel.frame = CGRect(x: 0, y: avatarOriginY, width: textWidth, height: nameH)
            let roleMinY = max(
                avatarView.frame.maxY - roleH,
                nameLabel.frame.maxY + VideoDetailCoAuthorStripPolicy.nameToRoleSpacing)
            roleLabel.frame = CGRect(x: 0, y: roleMinY, width: textWidth, height: roleH)
        }

        func triggerNameTap() { handleTextTap() }
        @objc private func handleTextTap() {
            Haptics.light()
            onOpenSpace?()
        }
        @objc private func handleTextTouchDown() { textControl.alpha = 0.70 }
        @objc private func handleTextTouchUp() { textControl.alpha = 1 }
    }
}
