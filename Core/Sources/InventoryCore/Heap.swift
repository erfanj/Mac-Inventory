/// A priority queue that returns the largest priority first.
struct Heap<Element> {
    private var items: [(priority: Int64, element: Element)] = []

    var count: Int { items.count }
    var topPriority: Int64? { items.first?.priority }

    mutating func insert(_ element: Element, priority: Int64) {
        items.append((priority, element))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child].priority > items[parent].priority else { return }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func popLargest() -> Element? {
        guard let first = items.first else { return nil }
        let last = items.removeLast()
        guard !items.isEmpty else { return first.element }
        items[0] = last
        var parent = 0
        while true {
            var largest = parent
            for child in [2 * parent + 1, 2 * parent + 2] where child < items.count {
                if items[child].priority > items[largest].priority { largest = child }
            }
            if largest == parent { return first.element }
            items.swapAt(parent, largest)
            parent = largest
        }
    }
}
