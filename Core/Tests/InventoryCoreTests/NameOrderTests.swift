import Foundation
import Testing

@testable import InventoryCore

@Suite struct NameOrderTests {
    private func inOrder(_ names: [String]) -> [String] {
        names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func names(_ ids: [NodeID], in tree: FileTree) -> [String] { ids.map(tree.name(of:)) }

    @Test func numbersCountAsNumbers() {
        let tree = FileTree(["file 10", "B", "File 9", "a", "file 2", "Ä"].map { .file($0, 1) })
        var order = NameOrder()
        let sorted = order.sorted(Array(tree.children(of: .root)), in: .root, of: tree)
        #expect(names(sorted, in: tree) == ["a", "Ä", "B", "file 2", "File 9", "file 10"])
    }

    /// The remembered order has to fit what's there now, whatever has gone and come back since.
    @Test func itemsCanGoAndComeBack() throws {
        var random = SeededGenerator(seed: 7)
        let all = (0..<3000).map { "Picture \(Int.random(in: 0..<100_000, using: &random)) \($0).jpg" }
        var tree = FileTree([.folder("many", all.map { .file($0, 1) }), .file("one", 1)])
        let many = try tree.id("many")
        var order = NameOrder()
        var removed: [NodeID] = []
        for _ in 0..<40 {
            let shown = tree.children(of: many).filter { _ in Int.random(in: 0..<50, using: &random) > 0 }
            let sorted = order.sorted(shown, in: many, of: tree)
            #expect(names(sorted, in: tree) == inOrder(names(shown, in: tree)))
            if Bool.random(using: &random) || removed.isEmpty {
                let some = tree.children(of: many).shuffled(using: &random).prefix(100)
                removed += tree.remove(Array(some))
            } else {
                tree.restore(removed)
                removed = []
            }
        }
        // Each folder has an order of its own.
        let outermost = order.sorted(Array(tree.children(of: .root)), in: .root, of: tree)
        #expect(names(outermost, in: tree) == ["many", "one"])
    }

    /// Another scan of a folder can find more in it.
    @Test func newItemsAreSortedIn() throws {
        var tree = FileTree([.folder("many", ["c", "a"].map { .file($0, 1) })])
        let many = try tree.id("many")
        var order = NameOrder()
        #expect(names(order.sorted(Array(tree.children(of: many)), in: many, of: tree), in: tree) == ["a", "c"])
        tree.replaceContents(of: many, with: FileTree(root: "/scan/many", ["d", "b", "a"].map { .file($0, 1) }))
        #expect(names(order.sorted(Array(tree.children(of: many)), in: many, of: tree), in: tree) == ["a", "b", "d"])
    }

    @Test(arguments: [0, 1, 999, 1000, 1001, 1999, 20_011]) func sortingInParallel(count: Int) {
        var random = SeededGenerator(seed: UInt64(count))
        // A lot of them are equal, and those have to stay in order.
        let numbers = (0..<count).map { (number: Int.random(in: 0..<300, using: &random), place: $0) }
        let sorted = numbers.sortedInParallel { $0.number < $1.number }
        let expected = numbers.sorted { ($0.number, $0.place) < ($1.number, $1.place) }
        #expect(sorted.map(\.place) == expected.map(\.place))
    }
}
