import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Writes what's in a scan as text that other programs can read.
public enum ScanExport {
    public enum Format: String, Sendable, CaseIterable {
        /// A table with a row for every item, for spreadsheets.
        case csv
        /// Folders inside folders, for scripts.
        case json
    }

    /// Writes a file. If there's one already, it's only replaced once everything is written. Stops if the task is
    /// cancelled, and leaves nothing behind.
    ///
    /// - Parameter marksEncoding: Whether a table says at its start that it's Unicode text. Without that, Excel takes it
    ///   for something else, and letters such as "é" turn into nonsense. Scripts get on better without.
    public static func write(
        _ scan: SavedScan, as format: Format, to url: URL, marksEncoding: Bool = false
    ) throws {
        try SafeFile.write(to: url) { file in
            var text = TextFile(file)
            switch format {
            case .csv: try writeTable(of: scan.tree, to: &text, marksEncoding: marksEncoding)
            case .json: try writeObjects(of: scan, to: &text)
            }
            try text.flush()
        }
    }

    // MARK: Tables

    private static func writeTable(of tree: FileTree, to text: inout TextFile, marksEncoding: Bool) throws {
        if marksEncoding { text.write("\u{FEFF}") }
        text.write("Path,Type,Kind,Size on disk (bytes),Size of contents (bytes),Files,Modified,Note\n")
        let kinds = tree.kinds.map { field($0.name) }
        var stack: [(id: NodeID, folder: String)] = [(.root, "")]
        while let (id, folder) = stack.popLast() {
            let node = tree[id]
            let path = id == .root ? tree.rootPath : folder + tree.name(of: id)
            text.write(field(path))
            text.write(",\(type(of: node).title),\(kinds[Int(node.kind)]),\(node.allocated),\(node.logical)")
            text.write(",\(node.fileCount),")
            text.write(node.modified > 0 ? localTime(node.modified) : "")
            let notes = notes(about: node).map { $0.title(isFolder: node.isDirectory) }
            text.write(",\(field(notes.joined(separator: " ")))\n")
            try text.flushIfNeeded()
            let inside = path.hasSuffix("/") ? path : path + "/"
            stack += contents(of: id, in: tree).reversed().map { ($0, inside) }
        }
    }

    /// Quotes a value if it has something in it that would end it too early.
    private static func field(_ value: String) -> String {
        let needsQuotes = value.utf8.contains {
            [UInt8(ascii: ","), UInt8(ascii: "\""), UInt8(ascii: "\n"), UInt8(ascii: "\r")].contains($0)
        }
        return needsQuotes ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" : value
    }

    /// In the time zone of this computer, and in a form that spreadsheets take for a date.
    private static func localTime(_ seconds: UInt32) -> String {
        var (time, parts) = (time_t(seconds), tm())
        localtime_r(&time, &parts)
        return "\(date(parts)) \(clock(parts))"
    }

    // MARK: Objects

    private static func writeObjects(of scan: SavedScan, to text: inout TextFile) throws {
        let tree = scan.tree
        let date = scan.details.date.timeIntervalSince1970
        text.write("{\"scannedFolder\":\(quoted(tree.rootPath)),\"date\":\"\(time(UInt32(clamping: Int64(date))))\",")
        text.write("\"contents\":")

        func open(_ id: NodeID) -> [NodeID] {
            let node = tree[id]
            let children = contents(of: id, in: tree)
            text.write("{\"name\":\(quoted(tree.name(of: id))),\"type\":\"\(type(of: node).rawValue)\"")
            let kind = tree.kind(of: id)
            if !kind.fileExtension.isEmpty { text.write(",\"extension\":\"\(kind.fileExtension)\"") }
            text.write(",\"sizeOnDisk\":\(node.allocated),\"sizeOfContents\":\(node.logical)")
            if node.isDirectory { text.write(",\"files\":\(node.fileCount)") }
            if node.modified > 0 { text.write(",\"modified\":\"\(time(node.modified))\"") }
            let notes = notes(about: node)
            if !notes.isEmpty {
                text.write(",\"notes\":[\(notes.map { "\"\($0.rawValue)\"" }.joined(separator: ","))]")
            }
            text.write(children.isEmpty ? "}" : ",\"contents\":[")
            return children
        }

        // What's left to write in each of the open folders, in reverse.
        var stack: [[NodeID]] = []
        let first = open(.root)
        if !first.isEmpty { stack.append(first.reversed()) }
        while let id = stack.last?.last {
            stack[stack.count - 1].removeLast()
            let children = open(id)
            if !children.isEmpty {
                stack.append(children.reversed())
            } else {
                while let folder = stack.last, folder.isEmpty {
                    text.write("]}")
                    stack.removeLast()
                }
                if !stack.isEmpty { text.write(",\n") }
            }
            try text.flushIfNeeded()
        }
        text.write("}\n")
    }

    private static func quoted(_ value: String) -> String {
        var result = "\""
        for character in value.unicodeScalars {
            switch character {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            case "\r": result += "\\r"
            case "\0"..."\u{1F}":
                let digits = String(character.value, radix: 16)
                result += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
            default: result.unicodeScalars.append(character)
            }
        }
        return result + "\""
    }

    private static func time(_ seconds: UInt32) -> String {
        var (time, parts) = (time_t(seconds), tm())
        gmtime_r(&time, &parts)
        return "\(date(parts))T\(clock(parts))Z"
    }

    // MARK: Both

    /// Free space and the like isn't an item.
    private static func contents(of id: NodeID, in tree: FileTree) -> [NodeID] {
        tree.children(of: id).filter { !tree[$0].flags.contains(.synthetic) }
    }

    private enum ItemType: String {
        case file, folder, package, alias

        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    private static func type(of node: FileTree.Node) -> ItemType {
        if node.flags.contains(.package) { return .package }
        return node.isDirectory ? .folder : node.flags.contains(.symbolicLink) ? .alias : .file
    }

    /// What someone has to know to make sense of the size.
    private enum Note: String {
        case countedElsewhere, severalNames, unreadable, leftOut, inTheCloud, anotherDisk

        func title(isFolder: Bool) -> String {
            switch self {
            case .countedElsewhere: "Another name of a \(isFolder ? "folder" : "file") that’s counted elsewhere."
            case .severalNames: "Has more than one name."
            case .unreadable: "Couldn’t be read."
            case .leftOut: "Left out of the scan."
            case .inTheCloud: "In the cloud."
            case .anotherDisk: "Another disk."
            }
        }
    }

    private static func notes(about node: FileTree.Node) -> [Note] {
        let notes: [(NodeFlags, Note)] = [
            (.hardLink, .countedElsewhere), (.severalNames, .severalNames), (.unreadable, .unreadable),
            (.leftOut, .leftOut), (.cloudOnly, .inTheCloud), (.mountPoint, .anotherDisk),
        ]
        let all = notes.filter { node.flags.contains($0.0) }.map(\.1)
        return all.contains(.countedElsewhere) ? all.filter { $0 != .severalNames } : all
    }

    private static func date(_ parts: tm) -> String {
        "\(parts.tm_year + 1900)-\(twoDigits(parts.tm_mon + 1))-\(twoDigits(parts.tm_mday))"
    }

    private static func clock(_ parts: tm) -> String {
        "\(twoDigits(parts.tm_hour)):\(twoDigits(parts.tm_min)):\(twoDigits(parts.tm_sec))"
    }

    private static func twoDigits(_ number: Int32) -> String { number < 10 ? "0\(number)" : "\(number)" }
}

/// Collects text and writes it in larger pieces.
private struct TextFile {
    private let file: FileHandle
    private var bytes: [UInt8] = []
    private static let limit = 1 << 18

    init(_ file: FileHandle) {
        self.file = file
        bytes.reserveCapacity(Self.limit + 4096)
    }

    mutating func write(_ text: String) { bytes.append(contentsOf: text.utf8) }

    mutating func flushIfNeeded() throws {
        if bytes.count >= Self.limit { try flush() }
    }

    mutating func flush() throws {
        try Task.checkCancellation()
        try file.write(contentsOf: bytes)
        bytes.removeAll(keepingCapacity: true)
    }
}
