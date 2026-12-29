import SwiftUI

/// `ForEach` with its views made right away rather than when they are needed.
///
/// During an animation SwiftUI lays out on a thread of its own. Containers that
/// only then ask for their views, as `ViewThatFits` does when it tries the next
/// candidate, call the closure of a plain `ForEach` there. That closure belongs
/// to the main actor, and the app stops.
struct Each<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
    private struct Item: Identifiable {
        let id: ID
        let content: Content

        /// A function of its own is tied to no thread, unlike a closure in `body`.
        static func content(of item: Item) -> Content { item.content }
    }

    private let items: [Item]

    init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: (Data.Element) -> Content) {
        items = data.map { Item(id: $0[keyPath: id], content: content($0)) }
    }

    var body: some View {
        ForEach(items, content: Item.content(of:))
    }
}
