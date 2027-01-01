#if canImport(Darwin)
import Darwin
import Dispatch
import Foundation
import Testing

@testable import InventoryCore

/// Not real tests: they print how a disk answers and how fast, to find out what the app can rely on.
@Suite(.serialized) struct SharingExperiments {
    /// Private size, clone identifier, flags, and number of clones.
    private func ask(_ path: String) -> String {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        request.forkattr = 0x8 | 0x100 | 0x200 | 0x1000
        var reply = [UInt8](repeating: 0, count: 128)
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        guard getattrlist(path, &request, &reply, reply.count, options) == 0 else {
            return "error \(errno) \(String(cString: strerror(errno)))"
        }
        return reply.withUnsafeBytes { bytes in
            let returned = bytes.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self).forkattr
            var offset = 4 + MemoryLayout<attribute_set_t>.size
            func next<T: BitwiseCopyable>(_ bit: UInt32, _ type: T.Type) -> String {
                guard returned & bit != 0 else { return "-" }
                defer { offset += MemoryLayout<T>.size }
                return "\(bytes.loadUnaligned(fromByteOffset: offset, as: type))"
            }
            let size = next(0x8, Int64.self)
            let clone = next(0x100, UInt64.self)
            let flags = next(0x200, UInt64.self)
            let count = next(0x1000, UInt32.self)
            return "private \(size), clone id \(clone), flags \(flags), clones \(count), length \(bytes.loadUnaligned(as: UInt32.self))"
        }
    }

    @discardableResult
    private func run(_ arguments: String...) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n"] + arguments
        let pipe = Pipe()
        (process.standardOutput, process.standardError) = (pipe, pipe)
        do { try process.run() } catch { return "\(error)" }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output
    }

    @Test func whatTheDiskSaysAboutCopies() throws {
        let folder = try TemporaryFolder()
        func say(_ title: String, _ names: String...) {
            for name in names { print("COPIES \(title): \(name): \(ask(folder.absolute(name)))") }
        }
        try folder.makeFile("a", bytes: 1_000_000)
        try folder.makeFile("single", bytes: 1_000_000)
        say("before", "a", "single")
        try #require(clonefile(folder.absolute("a"), folder.absolute("b"), 0) == 0)
        say("one clone", "a", "b")
        try #require(clonefile(folder.absolute("b"), folder.absolute("c"), 0) == 0)
        say("two clones", "a", "b", "c")
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: folder.absolute("c")))
        try handle.write(contentsOf: Data(repeating: 7, count: 300_000))
        try handle.synchronize()
        try handle.close()
        say("c was changed", "a", "b", "c")
        try #require(unlink(folder.absolute("b")) == 0)
        say("b is gone", "a", "c")
        try #require(unlink(folder.absolute("c")) == 0)
        say("c is gone", "a")
        try folder.makeLink("a link", to: "a")
        say("hard link", "a", "a link")

        let snapshot = run("/usr/bin/tmutil", "localsnapshot")
        print("COPIES snapshot: \(snapshot)")
        say("in a snapshot", "a", "single")
        try folder.makeFile("newer", bytes: 1_000_000)
        say("newer than the snapshot", "newer")
        try #require(clonefile(folder.absolute("single"), folder.absolute("single clone"), 0) == 0)
        say("clone of something in a snapshot", "single", "single clone")
        for date in snapshot.split(whereSeparator: \.isWhitespace) where date.hasPrefix("20") {
            print("COPIES delete \(date): \(run("/usr/bin/tmutil", "deletelocalsnapshots", String(date)))")
        }
        say("without the snapshot", "single", "single clone")
    }

    @Test func severalThreads() throws {
        let tree = try DiskScanner(path: "/Applications").runBlocking().tree
        var files: [Int] = []
        tree.visitFiles(in: .root, opensPackages: true) { index, node in if node.allocated > 0 { files.append(index) } }
        func path(_ index: Int) -> [CChar] { (tree.pathBytes(of: NodeID(index)) + [0]).map { CChar(bitPattern: $0) } }
        for index in stride(from: 0, to: files.count, by: files.count / 12) {
            let node = tree.nodes[files[index]]
            print("THREADS \(tree.path(of: NodeID(files[index]))): \(node.allocated) on disk, \(ask(tree.path(of: NodeID(files[index]))))")
        }

        // Each set of files is asked about with another number of threads in each round.
        let size = min(files.count / 4, 40_000)
        let sets = (0..<4).map { Array(files[$0 * (files.count / 4)..<$0 * (files.count / 4) + size]) }
        for round in 0..<4 {
            for (number, set) in sets.enumerated() {
                let threads = [1, 2, 4, 8][(number + round) % 4]
                let parts = (set.count + 255) / 256
                let time = ContinuousClock().measure {
                    let queue = OperationQueue()
                    queue.maxConcurrentOperationCount = threads
                    for part in 0..<parts {
                        queue.addOperation {
                            for file in set[part * 256..<min((part + 1) * 256, set.count)] {
                                _ = ReclaimableSpace.privateSize(atPath: path(file), allocated: 0)
                            }
                        }
                    }
                    queue.waitUntilAllOperationsAreFinished()
                }
                print("THREADS round \(round + 1), set \(number + 1): \(set.count) files with \(threads) threads: \(time)")
            }
        }
        print("THREADS \(ProcessInfo.processInfo.activeProcessorCount) processors")
    }
}
#endif
