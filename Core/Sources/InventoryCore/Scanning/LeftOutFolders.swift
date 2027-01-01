/// The folders that a scan doesn't look into, arranged like the folders around them.
///
/// Comparing every path with a list would slow a scan down. This way, a scan only has to look for names on the few paths
/// that lead to one of them.
struct LeftOutFolders: Sendable {
    private struct Folder {
        let name: String
        var isLeftOut = false
        var contents: [Int] = []
    }

    /// Starts with the scanned folder itself.
    private var folders = [Folder(name: "")]

    /// - Parameter paths: Absolute paths. Those outside the scanned folder don't matter. The scanned folder is never left
    ///   out, and neither is anything inside a folder that's left out: someone wants to see it.
    init(_ paths: [String], in root: String) {
        let start = root.split(separator: "/")
        for path in paths {
            let steps = path.split(separator: "/")
            guard steps.count > start.count, zip(steps, start).allSatisfy({ $0 == $1 }) else { continue }
            var current = 0
            for step in steps.dropFirst(start.count) {
                if let next = folders[current].contents.first(where: { folders[$0].name == step }) {
                    current = next
                } else {
                    folders[current].contents.append(folders.count)
                    folders.append(Folder(name: String(step)))
                    current = folders.count - 1
                }
            }
            folders[current].isLeftOut = true
        }
    }

    /// Where to start: the scanned folder. Nil if nothing in it is left out.
    var start: Int? { folders.count > 1 ? 0 : nil }

    /// Finds a folder by its name. Returns nil if it has nothing to do with what's left out.
    func find(_ name: UnsafeBufferPointer<UInt8>, in folder: Int) -> (position: Int, isLeftOut: Bool)? {
        // Two strings are also the same if their accents are stored in different ways, like for the disk.
        let name = String(decoding: name, as: UTF8.self)
        guard let position = folders[folder].contents.first(where: { folders[$0].name == name }) else { return nil }
        return (position, folders[position].isLeftOut)
    }
}
