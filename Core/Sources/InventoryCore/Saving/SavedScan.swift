import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A scan with everything that it takes to look at it again later, perhaps on another Mac.
///
/// It has the name, size, date and number of every item, and nothing of what's in the files. See "Saved scans" in
/// docs/DESIGN.md for what a file looks like.
public struct SavedScan: Sendable {
    /// What the tree doesn't know about the scan.
    public struct Details: Sendable, Equatable {
        /// What people call the folder or disk.
        public var name: String
        public var date: Date
        /// The folders that couldn't be read.
        public var issues: [ScanIssue]
        /// How much room the disk had. Nil if it's a folder and not a whole disk.
        public var space: Volume.Space?

        public init(name: String, date: Date, issues: [ScanIssue] = [], space: Volume.Space? = nil) {
            self.name = name
            self.date = date
            self.issues = issues
            self.space = space
        }
    }

    public static let fileExtension = "inventory"

    public var tree: FileTree
    public var details: Details

    public init(tree: FileTree, details: Details) {
        self.tree = tree
        self.details = details
    }

    public init(contentsOf url: URL) throws {
        guard try Self.startsLikeSavedScan(url) else { throw SavedScanError.notASavedScan }
        // The file isn't mapped into memory, because then the app would crash if its disk is pulled out meanwhile.
        try self.init(bytes: [UInt8](Data(contentsOf: url)))
    }

    /// Replaces a file that's there already, but only once everything is written.
    public func write(to url: URL) throws {
        let bytes = try bytes()
        try SafeFile.write(to: url) { try $0.write(contentsOf: bytes) }
    }

    /// Whether a file looks like a saved scan. It can still be damaged.
    public static func isSavedScan(_ url: URL) -> Bool { (try? startsLikeSavedScan(url)) ?? false }

    /// Only reads the first few bytes, because people can choose any file, however large it is.
    private static func startsLikeSavedScan(_ url: URL) throws -> Bool {
        var info = stat()
        // Opening something other than a file, such as a pipe, can take forever.
        if stat(url.path, &info) == 0, info.st_mode & S_IFMT != S_IFREG { return false }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return Array(try file.read(upToCount: signature.count) ?? Data()) == signature
    }
}

public enum SavedScanError: LocalizedError, Equatable {
    case notASavedScan
    /// It was saved by a later version of the app, in a way that this one doesn't know.
    case fromNewerVersion
    case damaged

    public var errorDescription: String? {
        switch self {
        case .notASavedScan: "It isn’t a saved scan."
        case .fromNewerVersion: "It was saved by a newer version of Mac Inventory."
        case .damaged: "The file is damaged."
        }
    }
}

// MARK: - The format

extension SavedScan {
    /// Starts every file. The first byte isn't text, so that nobody mistakes the file for that.
    static let signature: [UInt8] = [0x89] + Array("MacInv".utf8)
    private static let version: UInt8 = 1

    /// Comes before the columns, as JSON.
    private struct Header: Codable {
        struct Issue: Codable {
            var path: String
            var error: Int32
        }

        struct StoredColumn: Codable {
            var name: String
            /// How many bytes it has in the file, and how many once it's unpacked.
            var stored: Int
            var length: Int
        }

        var name: String
        var folder: String
        var date: Date
        var disk: Volume.Space?
        var issues: [Issue]
        /// The number of items, including the scanned folder.
        var items: Int
        /// The filename extensions of all kinds that have one. Their numbers start at `BuiltInKind.extensionBase`.
        var extensions: [String]
        var columns: [StoredColumn]
    }

    /// What's known about the items. Everything of one sort is next to each other, because that gets a lot smaller.
    private struct Columns {
        var flags = Column()
        var kinds = Column()
        /// The number of items in each folder.
        var counts = Column()
        var nameLengths = Column()
        var names = Column()
        var allocated = Column()
        var lengths = Column()
        var dates = Column()
        /// What the disk knows the items by.
        var numbers = Column()

        /// By their names in the file, in the order in which they're written.
        static let all: [(name: String, path: WritableKeyPath<Columns, Column> & Sendable)] = [
            ("flags", \.flags), ("kinds", \.kinds), ("counts", \.counts), ("nameLengths", \.nameLengths),
            ("names", \.names), ("allocated", \.allocated), ("lengths", \.lengths), ("dates", \.dates),
            ("numbers", \.numbers),
        ]
    }

    /// Everything that a file may say about an item. Nothing else has a meaning outside of a running app.
    private static let storedFlags: NodeFlags = [
        .directory, .package, .symbolicLink, .unreadable, .cloudOnly, .hardLink, .mountPoint, .systemProtected,
        .severalNames, .leftOut,
    ]
    /// These only make sense for a file, or for a folder.
    private static let fileFlags: NodeFlags = [.symbolicLink, .hardLink, .severalNames]
    private static let folderFlags: NodeFlags = [.package, .mountPoint, .leftOut]

    // MARK: Writing

    /// The contents of a file. They only depend on the scan: what's in the Trash by now is left out, and the order is
    /// always the same.
    func bytes() throws -> [UInt8] {
        var columns = Columns()
        var (number, date, items) = (UInt64(0), Int64(0), 0)

        func add(_ index: Int, children: Int) {
            let node = tree.nodes[index]
            items += 1
            columns.flags.append(UInt64(node.flags.intersection(Self.storedFlags).rawValue))
            // Neighbours often have numbers that are close to each other, and were changed at about the same time.
            columns.numbers.append(difference: Int64(bitPattern: node.fileID &- number))
            number = node.fileID
            if index != 0 {
                let name = tree.nameBytes(of: index)
                columns.nameLengths.append(UInt64(name.count))
                columns.names.bytes.append(contentsOf: name)
                columns.kinds.append(UInt64(node.kind))
            }
            if node.isDirectory {
                // Everything else about a folder follows from what's in it.
                columns.counts.append(UInt64(children))
            } else {
                // Most disks give out space in units of 4096 bytes, and all of them in multiples of 512.
                let isWhole = node.allocated % 512 == 0
                columns.allocated.append(UInt64(isWhole ? node.allocated / 512 : node.allocated) << 1 | (isWhole ? 0 : 1))
                columns.lengths.append(UInt64(node.logical))
                columns.dates.append(difference: Int64(node.modified) - date)
                date = Int64(node.modified)
            }
        }

        // The same order as in a tree: what's in a folder is next to each other, and everything inside one of these
        // folders comes before the next one.
        var stack = [0]
        add(0, children: tree.nodes[0].children.count(where: isStored))
        while let folder = stack.popLast() {
            let children = tree.nodes[folder].children.filter(isStored).sorted(by: comesFirst)
            for child in children { add(child, children: tree.nodes[child].children.count(where: isStored)) }
            stack += children.reversed().filter { tree.nodes[$0].childCount > 0 }
        }

        var body: [UInt8] = []
        var stored: [Header.StoredColumn] = []
        for (name, path) in Columns.all {
            let column = columns[keyPath: path].bytes
            let packed = LZ4.compressed(column)
            stored.append(Header.StoredColumn(name: name, stored: packed.count, length: column.count))
            body += packed
        }
        let header = Header(
            name: details.name, folder: tree.rootPath, date: details.date, disk: details.space,
            issues: details.issues.map { Header.Issue(path: $0.path, error: $0.errorNumber) }, items: items,
            extensions: tree.kinds.dropFirst(Int(BuiltInKind.extensionBase)).map(\.fileExtension), columns: stored)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let text = try encoder.encode(header)

        var result = Self.signature + [Self.version]
        result.append(littleEndian: UInt32(text.count))
        result += text
        result += body
        result.append(littleEndian: CRC32.checksum(of: result[...]))
        return result
    }

    private func isStored(_ index: Int) -> Bool { tree.nodes[index].flags.isDisjoint(with: [.removed, .synthetic]) }

    /// The order that items have after a scan. It can be another one by now, because something was moved to the Trash.
    private func comesFirst(_ first: Int, before second: Int) -> Bool {
        let (a, b) = (tree.nodes[first].allocated, tree.nodes[second].allocated)
        return a != b ? a > b : tree.nameBytes(of: first).lexicographicallyPrecedes(tree.nameBytes(of: second))
    }

    // MARK: Reading

    /// Reads the contents of a file. It can come from anywhere, so nothing in it is taken for granted.
    init(bytes: [UInt8]) throws {
        guard bytes.starts(with: Self.signature) else { throw SavedScanError.notASavedScan }
        var position = Self.signature.count
        guard position < bytes.count else { throw SavedScanError.damaged }
        guard bytes[position] <= Self.version else { throw SavedScanError.fromNewerVersion }
        position += 1
        let end = bytes.count - 4
        guard
            position + 4 <= end, let checksum = bytes[end...].littleEndianUInt32,
            checksum == CRC32.checksum(of: bytes[..<end]),
            let length = bytes[position..<position + 4].littleEndianUInt32, Int(length) <= end - position - 4
        else { throw SavedScanError.damaged }
        position += 4

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let text = Data(bytes[position..<position + Int(length)])
        position += Int(length)
        guard let header = try? decoder.decode(Header.self, from: text), (1...Self.maximumItems).contains(header.items)
        else { throw SavedScanError.damaged }

        var columns = Columns()
        for stored in header.columns {
            guard 0...(end - position) ~= stored.stored else { throw SavedScanError.damaged }
            defer { position += stored.stored }
            // A later version can have added something that isn't essential.
            guard let (_, path) = Columns.all.first(where: { $0.name == stored.name }) else { continue }
            // A number has ten bytes at most. Without a limit, a small file could ask for a lot of memory.
            let limit = path == \.names ? Int(UInt32.max) / 2 : header.items * 10
            guard stored.length <= limit,
                let column = LZ4.decompressed(bytes[position..<position + stored.stored], count: stored.length)
            else { throw SavedScanError.damaged }
            columns[keyPath: path] = Column(bytes: column)
        }
        tree = try Self.tree(from: columns, header)
        details = Details(
            name: header.name, date: header.date,
            issues: header.issues.map { ScanIssue(path: $0.path, errorNumber: $0.error) }, space: header.disk)
        if let space = header.disk {
            guard space == space.plausible else { throw SavedScanError.damaged }
            tree.setSpace(space)
        }
    }

    private static func tree(from columns: Columns, _ header: Header) throws -> FileTree {
        let parts = header.folder.split(separator: "/")
        guard
            header.folder == "/" + parts.joined(separator: "/"), !parts.contains("."), !parts.contains(".."),
            // Every item has at least one byte there.
            !header.folder.utf8.contains(0), columns.flags.bytes.count >= header.items
        else { throw SavedScanError.damaged }
        let kinds = try kinds(withExtensions: header.extensions)
        var columns = columns

        var nodes = ContiguousArray<FileTree.Node>()
        nodes.reserveCapacity(header.items + 4)
        var allNames = ContiguousArray(parts.last.map { Array($0.utf8) } ?? [UInt8(ascii: "/")])
        let rootLength = allNames.count
        allNames.append(contentsOf: columns.names.bytes)
        var (nameOffset, number, date) = (rootLength, UInt64(0), Int64(0))

        func add(parent: Int) throws {
            var node = FileTree.Node()
            node.flags = NodeFlags(rawValue: UInt16(truncatingIfNeeded: try columns.flags.next())).intersection(storedFlags)
            node.flags.subtract(node.isDirectory || nodes.isEmpty ? fileFlags : folderFlags)
            number = number &+ UInt64(bitPattern: try columns.numbers.nextDifference())
            node.fileID = number
            node.parent = UInt32(parent)
            if nodes.isEmpty {
                node.flags.insert(.directory)
                node.nameLength = UInt16(clamping: rootLength)
                node.kind = BuiltInKind.folder.rawValue
            } else {
                let length = Int(clamping: try columns.nameLengths.next())
                guard (1...maximumNameLength).contains(length), length <= allNames.count - nameOffset,
                    isName(allNames[nameOffset..<nameOffset + length]),
                    let kind = UInt16(exactly: try columns.kinds.next()), isKind(kind, in: kinds)
                else { throw SavedScanError.damaged }
                node.nameOffset = UInt32(nameOffset)
                node.nameLength = UInt16(length)
                nameOffset += length
                let isPlainFolder = node.isDirectory && !node.flags.contains(.package)
                node.kind = isPlainFolder ? BuiltInKind.folder.rawValue : kind
            }
            node.tint = node.kind
            if node.isDirectory {
                guard let count = UInt32(exactly: try columns.counts.next()) else { throw SavedScanError.damaged }
                node.childCount = count
            } else {
                let size = try columns.allocated.nextSize()
                let (allocated, isTooMuch) = (size >> 1).multipliedReportingOverflow(by: size & 1 == 1 ? 1 : 512)
                date = date &+ (try columns.dates.nextDifference())
                guard !isTooMuch, let modified = UInt32(exactly: date) else { throw SavedScanError.damaged }
                node.allocated = allocated
                node.logical = try columns.lengths.nextSize()
                node.modified = modified
                node.fileCount = 1
            }
            nodes.append(node)
        }

        try add(parent: 0)
        var stack = [(folder: 0, depth: 1)]
        while let (folder, depth) = stack.popLast() {
            let (first, count) = (nodes.count, Int(nodes[folder].childCount))
            guard count <= header.items - first, depth <= maximumDepth else { throw SavedScanError.damaged }
            nodes[folder].firstChild = UInt32(first)
            for _ in 0..<count { try add(parent: folder) }
            for index in (first..<first + count).reversed() where nodes[index].childCount > 0 {
                stack.append((index, depth + 1))
            }
        }
        columns.names = Column()  // These were used without reading them one by one.
        guard nodes.count == header.items, nameOffset == allNames.count,
            Columns.all.allSatisfy({ columns[keyPath: $0.path].isAtEnd })
        else { throw SavedScanError.damaged }

        // What's in a folder always comes after it, so going backwards, everything is complete before it's added.
        for index in nodes.indices.dropFirst().reversed() {
            let (node, parent) = (nodes[index], Int(nodes[index].parent))
            guard node.allocated <= SizeLimit.total - nodes[parent].allocated,
                node.logical <= SizeLimit.total - nodes[parent].logical
            else { throw SavedScanError.damaged }
            nodes[parent].allocated += node.allocated
            nodes[parent].logical += node.logical
            nodes[parent].fileCount += node.fileCount
            nodes[parent].modified = max(nodes[parent].modified, node.modified)
        }
        TreeBuilder.tintFolders(&nodes)
        var tree = FileTree(nodes: nodes, names: allNames, kinds: kinds, rootPath: header.folder)
        tree.isSaved = true
        return tree
    }

    // MARK: What can be in a file

    /// As many as a scan can find.
    private static let maximumItems = 1 << 26
    /// Much longer than any file system allows.
    private static let maximumNameLength = 4096
    /// Deeper than the longest path that macOS or Linux can open.
    private static let maximumDepth = 4096

    /// Whether these bytes can be the name of something in a folder. Otherwise the item's path would lead somewhere else.
    private static func isName(_ bytes: ContiguousArray<UInt8>.SubSequence) -> Bool {
        let dot = UInt8(ascii: ".")
        if bytes.count <= 2, bytes.allSatisfy({ $0 == dot }) { return false }
        return !bytes.contains { $0 == 0 || $0 == UInt8(ascii: "/") }
    }

    private static func isKind(_ number: UInt16, in kinds: [FileKind]) -> Bool {
        if number >= BuiltInKind.extensionBase { return Int(number) < kinds.count }
        guard let kind = BuiltInKind(rawValue: number) else { return false }
        return kind != .freeSpace && kind != .otherSpace
    }

    /// Names and categories aren't in the file, because every Mac has its own names for the kinds of files it knows.
    private static func kinds(withExtensions extensions: [String]) throws -> [FileKind] {
        guard extensions.count < Int(UInt16.max - BuiltInKind.extensionBase) else { throw SavedScanError.damaged }
        let registry = KindRegistry()
        for (offset, text) in extensions.enumerated() {
            let key = Array("x.\(text)".utf8).withUnsafeBufferPointer(ExtensionKey.init(filename:))
            // None of them can be there twice.
            guard let key, key.string == text,
                Int(registry.number(for: key)) == Int(BuiltInKind.extensionBase) + offset
            else { throw SavedScanError.damaged }
        }
        return registry.makeKinds()
    }
}

// MARK: - Numbers

/// Numbers in as few bytes as possible: seven bits in each, and the eighth says whether there are more.
private struct Column {
    var bytes: [UInt8] = []
    private var position = 0

    init(bytes: [UInt8] = []) { self.bytes = bytes }

    var isAtEnd: Bool { position == bytes.count }

    mutating func append(_ value: UInt64) {
        var rest = value
        while rest >= 0x80 {
            bytes.append(UInt8(truncatingIfNeeded: rest) | 0x80)
            rest >>= 7
        }
        bytes.append(UInt8(rest))
    }

    /// Small negative numbers only take a byte as well.
    mutating func append(difference: Int64) { append(UInt64(bitPattern: difference << 1 ^ difference >> 63)) }

    mutating func next() throws -> UInt64 {
        var (value, shift) = (UInt64(0), UInt64(0))
        while position < bytes.count, shift < 64 {
            let byte = bytes[position]
            position += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 {
                // The tenth byte only has room for one more bit.
                if shift == 63, byte > 1 { break }
                return value
            }
            shift += 7
        }
        throw SavedScanError.damaged
    }

    mutating func nextDifference() throws -> Int64 {
        let value = try next()
        return Int64(bitPattern: value >> 1) ^ -Int64(bitPattern: value & 1)
    }

    mutating func nextSize() throws -> Int64 {
        guard let size = Int64(exactly: try next()) else { throw SavedScanError.damaged }
        return size
    }
}

extension [UInt8] {
    fileprivate mutating func append(littleEndian value: UInt32) {
        for shift in stride(from: UInt32(0), to: 32, by: 8) { append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
}

extension ArraySlice<UInt8> {
    fileprivate var littleEndianUInt32: UInt32? {
        count == 4 ? reversed().reduce(0) { $0 << 8 | UInt32($1) } : nil
    }
}

/// The same checksum as in zip files and PNG images.
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
    }

    static func checksum(of bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.withUnsafeBufferPointer { bytes in
            table.withUnsafeBufferPointer { table in
                ~bytes.reduce(~UInt32(0)) { table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ $0 >> 8 }
            }
        }
    }
}
