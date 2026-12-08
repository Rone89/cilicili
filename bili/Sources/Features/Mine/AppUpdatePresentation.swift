import SwiftUI
import UIKit

struct AppUpdateReleaseSheet: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let release: AppUpdateRelease
    let currentVersion: String
    let isIgnored: Bool
    let onIgnore: () -> Void
    let onDismiss: () -> Void
    @State private var didCopyLink = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard
                    actionCard
                    notesCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(Color(.systemGroupedBackground))
            .appNativeSheetRootChrome(
                title: "发现新版本",
                closeAccessibilityIdentifier: "app.update.close",
                onClose: onDismiss
            )
        }
        .appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(appTintColor.opacity(0.14))
                .frame(width: 52, height: 52)
                .overlay {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(appTintColor)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(release.formattedVersionTitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text("v\(currentVersion)")
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("v\(release.version)")
                        .fontWeight(.semibold)
                        .foregroundStyle(appTintColor)
                }
                .font(.footnote.monospacedDigit())
                if let publishedText = formattedPublishedDate {
                    Text("发布于 \(publishedText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var actionCard: some View {
        VStack(spacing: 10) {
            Button {
                openExternalURL(release.releasePageURL)
            } label: {
                Label("前往 GitHub Release", systemImage: "arrow.up.right.square")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(appTintFillColor)
            .accessibilityIdentifier("app.update.openRelease")

            if let ipaDownloadURL = release.ipaDownloadURL {
                Button {
                    openExternalURL(ipaDownloadURL)
                } label: {
                    let sizeSuffix = release.formattedIPAFileSize.map { "（\($0)）" } ?? ""
                    Label("下载 IPA\(sizeSuffix)", systemImage: "arrow.down.circle")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(.primary)
                .accessibilityIdentifier("app.update.downloadIPA")
            }

            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = release.releasePageURL.absoluteString
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    didCopyLink = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        didCopyLink = false
                    }
                } label: {
                    Label(didCopyLink ? "已复制链接" : "复制链接", systemImage: didCopyLink ? "checkmark" : "doc.on.doc")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .tint(.secondary)

                Divider()
                    .frame(height: 16)

                Button {
                    onIgnore()
                } label: {
                    Label(isIgnored ? "已忽略此版本" : "忽略此版本", systemImage: "eye.slash")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .tint(.secondary)
                .disabled(isIgnored)
                .accessibilityIdentifier("app.update.ignore")
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("更新说明")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if release.releaseNotes.isEmpty {
                Text("暂无更新说明，可前往 GitHub Release 页面查看详情。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                AppUpdateReleaseNotesView(markdown: release.releaseNotes)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var formattedPublishedDate: String? {
        guard let publishedAt = release.publishedAt else { return nil }
        return publishedAt.formatted(date: .abbreviated, time: .shortened)
    }

    private func openExternalURL(_ url: URL) {
        UIApplication.shared.open(url)
    }
}

private struct AppUpdateReleaseNotesView: View {
    let markdown: String

    private enum LineKind: Identifiable {
        case heading(id: Int, text: String)
        case bullet(id: Int, text: String)
        case body(id: Int, text: String)

        var id: Int {
            switch self {
            case .heading(let id, _), .bullet(let id, _), .body(let id, _):
                return id
            }
        }
    }

    private var parsedLines: [LineKind] {
        var items: [LineKind] = []
        let rawLines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (index, rawLine) in rawLines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty {
                    items.append(.heading(id: index, text: heading))
                }
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                let bullet = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !bullet.isEmpty {
                    items.append(.bullet(id: index, text: bullet))
                }
            } else {
                items.append(.body(id: index, text: trimmed))
            }
        }
        return items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parsedLines) { line in
                switch line {
                case .heading(_, let text):
                    inlineMarkdownText(text)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                case .bullet(_, let text):
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        inlineMarkdownText(text)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .body(_, let text):
                    inlineMarkdownText(text)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func inlineMarkdownText(_ source: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(source)
    }
}

private struct AppUpdateSheetPresenterModifier: ViewModifier {
    @ObservedObject var updateStore: AppUpdateStore

    func body(content: Content) -> some View {
        content.sheet(item: $updateStore.presentedUpdate) { release in
            AppUpdateReleaseSheet(
                release: release,
                currentVersion: updateStore.currentVersion,
                isIgnored: updateStore.ignoredTag == release.tagName,
                onIgnore: { updateStore.ignoreVersion(release) },
                onDismiss: { updateStore.dismissPresentedUpdate() }
            )
        }
    }
}

extension View {
    func presentsAppUpdateSheet(updateStore: AppUpdateStore) -> some View {
        modifier(AppUpdateSheetPresenterModifier(updateStore: updateStore))
    }
}
