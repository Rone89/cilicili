import SwiftUI

struct DynamicKeywordFilterSettingsView: View {
    @ObservedObject var libraryStore: LibraryStore

    var body: some View {
        KeywordFilterSettingsView(
            tintColor: libraryStore.appTintColor,
            placeholder: "输入关键词",
            footer: "命中任意关键词的动态会自动隐藏。关键词会匹配正文、标题、视频标题和转发内容。",
            emptyText: "还没有添加关键词",
            keywords: libraryStore.blockedDynamicKeywords,
            onAdd: { libraryStore.addBlockedDynamicKeyword($0) },
            onRemove: { libraryStore.removeBlockedDynamicKeyword($0) },
            onClear: { libraryStore.clearBlockedDynamicKeywords() }
        )
    }
}

struct CommentKeywordFilterSettingsView: View {
    @ObservedObject var libraryStore: LibraryStore

    var body: some View {
        KeywordFilterSettingsView(
            tintColor: libraryStore.appTintColor,
            placeholder: "输入关键词或 /正则表达式/",
            footer: "命中任意规则的评论和子回复会自动隐藏；支持普通关键词与 /正则/ 格式。",
            emptyText: "还没有添加评论屏蔽规则",
            keywords: libraryStore.blockedCommentKeywords,
            onAdd: { libraryStore.addBlockedCommentKeyword($0) },
            onRemove: { libraryStore.removeBlockedCommentKeyword($0) },
            onClear: { libraryStore.clearBlockedCommentKeywords() }
        )
    }
}

private struct KeywordFilterSettingsView: View {
    let tintColor: Color
    let placeholder: String
    let footer: String
    let emptyText: String
    let keywords: [String]
    let onAdd: (String) -> Void
    let onRemove: (String) -> Void
    let onClear: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draftKeyword = ""
    @FocusState private var isDraftFocused: Bool

    var body: some View {
        List {
            Section {
                TextField(placeholder, text: $draftKeyword)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isDraftFocused)
                    .submitLabel(.done)
                    .onSubmit(addKeyword)

                Button {
                    addKeyword()
                } label: {
                    MineSettingsLabel("添加关键词", systemImage: "plus.circle")
                }
                .disabled(normalizedDraftKeyword == nil)
            } header: {
                MineSettingsSectionHeader("添加关键词", info: footer)
            }

            Section {
                if keywords.isEmpty {
                    Text(emptyText)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(keywords.enumerated()), id: \.offset) { _, keyword in
                        HStack(spacing: 10) {
                            Text(keyword)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            Button(role: .destructive) {
                                onRemove(keyword)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除 \(keyword)")
                        }
                    }

                    Button(role: .destructive) {
                        onClear()
                    } label: {
                        MineSettingsLabel("清空全部", systemImage: "trash")
                    }
                }
            } header: {
                Text("已屏蔽关键词")
            }
        }
        .tint(tintColor)
        .listStyle(.insetGrouped)
        .nativeTopScrollEdgeEffect()
        .hiddenInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") {
                    dismiss()
                }
            }
        }
    }

    private var normalizedDraftKeyword: String? {
        let keyword = draftKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return keyword.isEmpty ? nil : keyword
    }

    private func addKeyword() {
        guard let keyword = normalizedDraftKeyword else { return }
        onAdd(keyword)
        draftKeyword = ""
        isDraftFocused = true
    }
}
