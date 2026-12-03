import SwiftUI

struct LibraryEmptyRow: View {
    let title, systemImage: String
    var body: some View {
        Label(title, systemImage: systemImage).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
    }
}
