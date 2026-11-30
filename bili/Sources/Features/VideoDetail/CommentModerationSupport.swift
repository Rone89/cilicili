import Combine
import SwiftUI
import UIKit

struct CommentReportReason: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let requiresDetail: Bool
}

struct CommentReportCategory: Identifiable, Hashable, Sendable {
    let title: String
    let reasons: [CommentReportReason]

    var id: String { title }

    static let allCategories: [CommentReportCategory] = [
        CommentReportCategory(
            title: "违反法律法规",
            reasons: [
                CommentReportReason(id: 9, title: "违法违规", requiresDetail: false),
                CommentReportReason(id: 2, title: "色情", requiresDetail: false),
                CommentReportReason(id: 10, title: "低俗", requiresDetail: false),
                CommentReportReason(id: 12, title: "赌博诈骗", requiresDetail: false),
                CommentReportReason(id: 23, title: "违法信息外链", requiresDetail: false),
            ]
        ),
        CommentReportCategory(
            title: "谣言类不实信息",
            reasons: [
                CommentReportReason(id: 19, title: "涉政谣言", requiresDetail: false),
                CommentReportReason(id: 22, title: "虚假不实信息", requiresDetail: true),
                CommentReportReason(id: 20, title: "涉社会事件谣言", requiresDetail: false),
            ]
        ),
        CommentReportCategory(
            title: "侵犯个人权益",
            reasons: [
                CommentReportReason(id: 7, title: "人身攻击", requiresDetail: false),
                CommentReportReason(id: 15, title: "侵犯隐私", requiresDetail: false),
            ]
        ),
        CommentReportCategory(
            title: "有害社区环境",
            reasons: [
                CommentReportReason(id: 1, title: "垃圾广告", requiresDetail: false),
                CommentReportReason(id: 4, title: "引战", requiresDetail: false),
                CommentReportReason(id: 5, title: "剧透", requiresDetail: false),
                CommentReportReason(id: 3, title: "刷屏", requiresDetail: false),
                CommentReportReason(id: 8, title: "视频不相关", requiresDetail: false),
                CommentReportReason(id: 18, title: "违规抽奖", requiresDetail: false),
                CommentReportReason(id: 17, title: "青少年不良信息", requiresDetail: false),
            ]
        ),
        CommentReportCategory(
            title: "其他",
            reasons: [
                CommentReportReason(id: 0, title: "其他问题", requiresDetail: true),
            ]
        ),
    ]
}

@MainActor
final class CommentModerationContext {
    let target: CommentLikeTarget
    let api: BiliAPIClient
    let contentOwnerMID: Int?
    let onDeleteLocal: @MainActor (Comment) -> Void
    let onPinLocal: @MainActor (Comment, Bool) -> Void
    let onBlockAuthorLocal: @MainActor (Int64) -> Void
    let onToast: @MainActor (String) -> Void

    init(
        target: CommentLikeTarget,
        api: BiliAPIClient,
        contentOwnerMID: Int?,
        onDeleteLocal: @escaping @MainActor (Comment) -> Void,
        onPinLocal: @escaping @MainActor (Comment, Bool) -> Void,
        onBlockAuthorLocal: @escaping @MainActor (Int64) -> Void,
        onToast: @escaping @MainActor (String) -> Void
    ) {
        self.target = target
        self.api = api
        self.contentOwnerMID = contentOwnerMID
        self.onDeleteLocal = onDeleteLocal
        self.onPinLocal = onPinLocal
        self.onBlockAuthorLocal = onBlockAuthorLocal
        self.onToast = onToast
    }

    var currentAccountMID: Int? {
        api.sessionStore.credentialSnapshot(
            for: .interaction,
            multiAccountEnabled: api.libraryStore.multiAccountEnabled
        ).accountMID
    }

    var isLoggedIn: Bool {
        api.sessionStore.credentialSnapshot(
            for: .interaction,
            multiAccountEnabled: api.libraryStore.multiAccountEnabled
        ).isLoggedIn
    }

    func authorMID(for comment: Comment) -> Int? {
        guard let raw = comment.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines),
              let mid = Int(raw),
              mid > 0
        else { return nil }
        return mid
    }

    func canDelete(_ comment: Comment) -> Bool {
        guard comment.rpid > 0, let currentAccountMID else { return false }
        return authorMID(for: comment) == currentAccountMID || contentOwnerMID == currentAccountMID
    }

    func canPin(_ comment: Comment) -> Bool {
        guard comment.rpid > 0,
              (comment.rootID == nil || comment.rootID == 0),
              let currentAccountMID,
              let contentOwnerMID,
              contentOwnerMID > 0
        else { return false }
        return currentAccountMID == contentOwnerMID
    }

    func canBlockAuthor(_ comment: Comment) -> Bool {
        guard let authorMID = authorMID(for: comment) else { return false }
        return currentAccountMID != authorMID
    }

    func likeEntryKey(for comment: Comment) -> CommentLikeEntryKey? {
        guard comment.rpid > 0 else { return nil }
        return CommentLikeEntryKey(
            accountScope: currentAccountMID.map(String.init) ?? "guest",
            oid: target.oid,
            type: target.type,
            rpid: comment.rpid
        )
    }

    func isDisliked(_ comment: Comment) -> Bool {
        CommentLikeStateStore.shared.isDisliked(for: likeEntryKey(for: comment))
    }

    func toggleDislike(_ comment: Comment) async {
        guard let key = likeEntryKey(for: comment) else { return }
        guard isLoggedIn else {
            onToast("请先登录互动账号")
            return
        }
        let targetDisliked = !CommentLikeStateStore.shared.isDisliked(for: key)
        CommentLikeStateStore.shared.setDisliked(targetDisliked, for: key, comment: comment)
        do {
            try await api.setCommentDislike(
                oid: target.oid,
                type: target.type,
                rpid: comment.rpid,
                disliked: targetDisliked,
                referer: target.referer
            )
            Haptics.light()
            onToast(targetDisliked ? "已点踩" : "已取消点踩")
        } catch {
            CommentLikeStateStore.shared.setDisliked(!targetDisliked, for: key, comment: nil)
            onToast(error.localizedDescription)
        }
    }

    func togglePin(_ comment: Comment) async {
        guard canPin(comment) else { return }
        let targetPinned = !comment.isPinned
        do {
            try await api.setCommentPinned(
                oid: target.oid,
                type: target.type,
                rpid: comment.rpid,
                pinned: targetPinned,
                referer: target.referer
            )
            onPinLocal(comment, targetPinned)
            Haptics.success()
            onToast(targetPinned ? "已设为置顶评论" : "已取消置顶")
        } catch {
            onToast(error.localizedDescription)
        }
    }

    func deleteComment(_ comment: Comment) async {
        guard canDelete(comment) else { return }
        do {
            try await api.deleteComment(
                oid: target.oid,
                type: target.type,
                rpid: comment.rpid,
                referer: target.referer
            )
            onDeleteLocal(comment)
            Haptics.success()
            onToast("已删除评论")
        } catch {
            onToast(error.localizedDescription)
        }
    }

    func blockAuthor(of comment: Comment) async {
        guard let mid = authorMID(for: comment) else { return }
        let mid64 = Int64(mid)
        do {
            if api.sessionStore.isLoggedIn {
                try await api.blockUploader(mid: mid)
            }
            api.libraryStore.addBlockedCommentAuthorMID(mid64)
            onBlockAuthorLocal(mid64)
            Haptics.success()
            onToast("已屏蔽该用户的评论")
        } catch {
            onToast(error.localizedDescription)
        }
    }

    func reportComment(
        _ comment: Comment,
        reasonType: Int,
        reasonDesc: String?,
        addToBlacklist: Bool
    ) async throws {
        guard isLoggedIn else {
            throw BiliAPIError.missingSESSDATA
        }
        try await api.reportComment(
            oid: target.oid,
            type: target.type,
            rpid: comment.rpid,
            reasonType: reasonType,
            reasonDesc: reasonDesc,
            addToBlacklist: addToBlacklist,
            referer: target.referer
        )
        if addToBlacklist, let mid = authorMID(for: comment) {
            let mid64 = Int64(mid)
            api.libraryStore.addBlockedCommentAuthorMID(mid64)
            onBlockAuthorLocal(mid64)
        }
        onDeleteLocal(comment)
        Haptics.success()
        onToast("举报已提交")
    }
}

struct CommentFreeCopyPayload: Identifiable {
    let id = UUID()
    let text: String
}

struct CommentModerationTargetPayload: Identifiable {
    let id = UUID()
    let comment: Comment
    let context: CommentModerationContext
}

@MainActor
final class CommentActionCoordinator: ObservableObject {
    @Published var freeCopyPayload: CommentFreeCopyPayload?
    @Published var deleteTarget: CommentModerationTargetPayload?
    @Published var blockTarget: CommentModerationTargetPayload?
    @Published var reportTarget: CommentModerationTargetPayload?
    @Published var emotePreviewItem: BiliEmotePreviewItem?
    @Published var shareCardPayload: CommentShareCardPayload?
    @Published var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    func presentFreeCopy(text: String) {
        freeCopyPayload = CommentFreeCopyPayload(text: text)
    }

    func presentEmotePreview(_ item: BiliEmotePreviewItem) {
        emotePreviewItem = item
    }

    func presentShareCard(_ payload: CommentShareCardPayload) {
        shareCardPayload = payload
    }

    func requestDelete(_ comment: Comment, context: CommentModerationContext) {
        deleteTarget = CommentModerationTargetPayload(comment: comment, context: context)
    }

    func requestBlock(_ comment: Comment, context: CommentModerationContext) {
        blockTarget = CommentModerationTargetPayload(comment: comment, context: context)
    }

    func requestReport(_ comment: Comment, context: CommentModerationContext) {
        reportTarget = CommentModerationTargetPayload(comment: comment, context: context)
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2_200))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
            self?.toastTask = nil
        }
    }
}

private struct CommentModerationContextKey: EnvironmentKey {
    static let defaultValue: CommentModerationContext? = nil
}

private struct CommentActionCoordinatorKey: EnvironmentKey {
    static let defaultValue: CommentActionCoordinator? = nil
}

private struct CommentReplyChainProviderKey: EnvironmentKey {
    static let defaultValue: (@MainActor (Comment) -> [Comment])? = nil
}

extension EnvironmentValues {
    var commentModerationContext: CommentModerationContext? {
        get { self[CommentModerationContextKey.self] }
        set { self[CommentModerationContextKey.self] = newValue }
    }

    var commentActionCoordinator: CommentActionCoordinator? {
        get { self[CommentActionCoordinatorKey.self] }
        set { self[CommentActionCoordinatorKey.self] = newValue }
    }

    var commentReplyChainProvider: (@MainActor (Comment) -> [Comment])? {
        get { self[CommentReplyChainProviderKey.self] }
        set { self[CommentReplyChainProviderKey.self] = newValue }
    }
}

extension View {
    func commentActionModals(
        coordinator: CommentActionCoordinator,
        libraryStore: LibraryStore,
        onToast: ((String) -> Void)? = nil
    ) -> some View {
        modifier(
            CommentActionModalsModifier(
                coordinator: coordinator,
                libraryStore: libraryStore,
                onToast: onToast
            )
        )
    }
}

private struct CommentActionModalsModifier: ViewModifier {
    @ObservedObject var coordinator: CommentActionCoordinator
    let libraryStore: LibraryStore
    let onToast: ((String) -> Void)?

    func body(content: Content) -> some View {
        content
            .environment(\.commentActionCoordinator, coordinator)
            .environment(\.commentEmoteTapHandler) { item in
                coordinator.presentEmotePreview(item)
            }
            .sheet(item: $coordinator.freeCopyPayload) { payload in
                CommentFreeCopySheet(
                    text: payload.text,
                    libraryStore: libraryStore,
                    onToast: notifyToast
                )
            }
            .sheet(item: $coordinator.emotePreviewItem) { item in
                CommentEmotePreviewSheet(
                    item: item,
                    onToast: notifyToast
                )
            }
            .sheet(item: $coordinator.shareCardPayload) { payload in
                CommentShareCardSheet(
                    payload: payload,
                    onToast: notifyToast
                )
            }
            .sheet(item: $coordinator.reportTarget) { target in
                CommentReportSheet(
                    comment: target.comment,
                    context: target.context
                )
            }
            .confirmationDialog(
                "确认删除这条评论？",
                isPresented: Binding(
                    get: { coordinator.deleteTarget != nil },
                    set: { if !$0 { coordinator.deleteTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = coordinator.deleteTarget {
                    Button("删除评论", role: .destructive) {
                        coordinator.deleteTarget = nil
                        Task { await target.context.deleteComment(target.comment) }
                    }
                }
                Button("取消", role: .cancel) {
                    coordinator.deleteTarget = nil
                }
            } message: {
                if let message = coordinator.deleteTarget?.comment.content?.message {
                    Text(message)
                }
            }
            .confirmationDialog(
                "屏蔽「\(coordinator.blockTarget?.comment.member?.uname ?? "该用户")」？",
                isPresented: Binding(
                    get: { coordinator.blockTarget != nil },
                    set: { if !$0 { coordinator.blockTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = coordinator.blockTarget {
                    Button("屏蔽该用户", role: .destructive) {
                        coordinator.blockTarget = nil
                        Task { await target.context.blockAuthor(of: target.comment) }
                    }
                }
                Button("取消", role: .cancel) {
                    coordinator.blockTarget = nil
                }
            } message: {
                Text("屏蔽后将隐藏该用户发布的评论（已登录时同步加入 Bilibili 账号黑名单）。")
            }
            .overlay(alignment: .top) {
                if let toastMessage = coordinator.toastMessage {
                    Text(toastMessage)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .biliGlassEffect(interactive: false, in: Capsule())
                        .padding(.top, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .animation(.snappy(duration: 0.22), value: coordinator.toastMessage)
    }

    private func notifyToast(_ message: String) {
        if let onToast {
            onToast(message)
        } else {
            coordinator.showToast(message)
        }
    }
}

private struct CommentFreeCopySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    let text: String
    let libraryStore: LibraryStore
    let onToast: (String) -> Void

    @State private var selectedText = ""
    @State private var keywordDraft = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("可长按拖动选区精准复制片段，或直接添加到评论过滤词。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                SelectableCommentTextView(
                    text: text,
                    selectedText: $selectedText
                )
                .frame(minHeight: 140, maxHeight: 260)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text("加入评论屏蔽词")
                        .font(.subheadline.weight(.semibold))

                    HStack(spacing: 8) {
                        TextField("输入关键词或 /正则表达式/", text: $keywordDraft)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button("加入屏蔽") {
                            let candidate = resolvedKeywordCandidate
                            guard !candidate.isEmpty else { return }
                            libraryStore.addBlockedCommentKeyword(candidate)
                            Haptics.success()
                            onToast("已加入评论屏蔽词：\(candidate)")
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appTintColor)
                        .disabled(resolvedKeywordCandidate.isEmpty)
                    }

                    if !trimmedSelectedText.isEmpty {
                        Button {
                            keywordDraft = trimmedSelectedText
                        } label: {
                            Label("填入当前选中文字：「\(trimmedSelectedText)」", systemImage: "text.cursor")
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .buttonStyle(.borderless)
                        .tint(appTintColor)
                    }
                }

                HStack(spacing: 12) {
                    if !trimmedSelectedText.isEmpty {
                        Button {
                            CommentCopyAction.copy(trimmedSelectedText)
                            Haptics.success()
                            onToast("已复制选中内容")
                            dismiss()
                        } label: {
                            Label("复制选中", systemImage: "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        CommentCopyAction.copy(text)
                        Haptics.success()
                        onToast("已复制全文")
                        dismiss()
                    } label: {
                        Label("复制全文", systemImage: "doc.on.doc.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("自由选择与过滤")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var trimmedSelectedText: String {
        selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolvedKeywordCandidate: String {
        let draft = keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return draft.isEmpty ? trimmedSelectedText : draft
    }
}

private struct SelectableCommentTextView: UIViewRepresentable {
    let text: String
    @Binding var selectedText: String

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedText: $selectedText)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = .label
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.text = text
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var selectedText: String

        init(selectedText: Binding<String>) {
            _selectedText = selectedText
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            guard range.location != NSNotFound,
                  range.length > 0,
                  let nsText = textView.text as NSString?,
                  NSMaxRange(range) <= nsText.length
            else {
                if !selectedText.isEmpty {
                    selectedText = ""
                }
                return
            }
            let substring = nsText.substring(with: range)
            if selectedText != substring {
                selectedText = substring
            }
        }
    }
}

private struct CommentReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    let comment: Comment
    let context: CommentModerationContext

    @State private var selectedReason: CommentReportReason?
    @State private var detailText = ""
    @State private var addToBlacklist = true
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                ForEach(CommentReportCategory.allCategories) { category in
                    Section(category.title) {
                        ForEach(category.reasons) { reason in
                            Button {
                                selectedReason = reason
                                errorMessage = nil
                            } label: {
                                HStack {
                                    Text(reason.requiresDetail ? "\(reason.title)（需填写说明）" : reason.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if selectedReason?.id == reason.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(appTintColor)
                                            .fontWeight(.semibold)
                                    }
                                }
                            }
                        }
                    }
                }

                if let selectedReason {
                    Section(selectedReason.requiresDetail ? "补充说明（必填）" : "补充说明（可选）") {
                        TextField("补充举报详情", text: $detailText, axis: .vertical)
                            .lineLimit(2...4)
                    }
                }

                Section {
                    Toggle("举报后同时拉黑该用户", isOn: $addToBlacklist)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("举报评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSubmitting ? "提交中..." : "提交") {
                        submit()
                    }
                    .disabled(!canSubmit || isSubmitting)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var canSubmit: Bool {
        guard let selectedReason else { return false }
        if selectedReason.requiresDetail {
            return !detailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    private func submit() {
        guard let selectedReason, canSubmit, !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        let trimmedDetail = detailText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await context.reportComment(
                    comment,
                    reasonType: selectedReason.id,
                    reasonDesc: trimmedDetail.isEmpty ? nil : trimmedDetail,
                    addToBlacklist: addToBlacklist
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSubmitting = false
            }
        }
    }
}
