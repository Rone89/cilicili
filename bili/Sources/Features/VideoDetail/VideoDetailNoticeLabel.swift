import SwiftUI

struct VideoDetailNoticeLabel: View {
    let message, systemImage: String
    var body: some View {
        Label(message, systemImage: systemImage).font(.caption).foregroundStyle(.secondary).frame(
            maxWidth: .infinity, alignment: .leading)
    }
}
