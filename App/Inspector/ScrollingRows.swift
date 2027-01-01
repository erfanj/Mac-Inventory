import SwiftUI

/// Rows in the inspector. They scroll if there isn't enough room.
///
/// All of them are laid out at once, so there shouldn't be hundreds. A lazy stack could do with more, but only knows how
/// high it is once it has shown everything. When such a list became longer than the room for it, macOS 27 sometimes laid
/// it out again and again forever, and the app didn't answer any more. That happened with scroll bars that are always
/// visible, while the pointer was over the window.
struct ScrollingRows<Rows: View>: View {
    @ViewBuilder let rows: Rows

    var body: some View {
        ScrollView {
            if Self.isLazy {
                LazyVStack(alignment: .leading, spacing: 2) { rows }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
            } else {
                VStack(alignment: .leading, spacing: 2) { rows }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
            }
        }
    }

    private static var isLazy: Bool { UserDefaults.standard.string(forKey: "variant") == "lazy" }
}
