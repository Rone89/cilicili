import Foundation

struct VideoDetailInfoPresentation {
    let titleText: String
    let descriptionText: String
    let hasDescriptionContent: Bool
    let ownerName: String?
    let detailMetadataText: String
    let metadataText: String

    init(store: VideoDetailDescriptionRenderStore, isExpanded: Bool) {
        titleText = Self.titleText(from: store)
        descriptionText = store.descriptionText
        hasDescriptionContent = Self.hasMeaningfulDescription(descriptionText)
        ownerName = Self.trimmedOwnerName(from: store)
        detailMetadataText = Self.detailMetadataText(store: store)
        let components = [ownerName, detailMetadataText]
            .compactMap { value -> String? in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
        metadataText = components.isEmpty ? "视频详情" : components.joined(separator: " · ")
    }

    private static func titleText(from store: VideoDetailDescriptionRenderStore) -> String {
        if !store.titleText.isEmpty {
            return store.titleText
        }
        return "视频详情"
    }

    private static func trimmedOwnerName(from store: VideoDetailDescriptionRenderStore) -> String? {
        let name = store.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    private static func detailMetadataText(store: VideoDetailDescriptionRenderStore) -> String {
        var parts = [String]()
        if store.viewCountText != "-" {
            parts.append("\(store.viewCountText)观看")
        }

        if store.publishDateText != "-" {
            parts.append(store.publishDateText)
        }

        return parts.joined(separator: " · ")
    }

    private static func hasMeaningfulDescription(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "这个视频暂时没有简介。" else {
            return false
        }
        let placeholderCharacters = CharacterSet(charactersIn: "-—–")
        return !trimmed.unicodeScalars.allSatisfy { placeholderCharacters.contains($0) }
    }
}
