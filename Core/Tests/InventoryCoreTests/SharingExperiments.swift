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

    private func path(_ relative: String, in folder: String) -> String { folder + "/" + relative }

    @Test func compressedFiles() throws {
        let folder = try TemporaryFolder()
        let text = Data((0..<200_000).map { "Line \($0 % 977) of a file that gets smaller\n" }.joined().utf8)
        try text.write(to: URL(fileURLWithPath: folder.absolute("plain.txt")))
        try Data("small".utf8).write(to: URL(fileURLWithPath: folder.absolute("small.txt")))
        for name in ["plain.txt", "small.txt"] {
            print("COMPRESSED ditto: \(run("/usr/bin/ditto", "--hfsCompression", folder.absolute(name), folder.absolute("packed-" + name)))")
        }
        func say(_ title: String, _ names: String...) {
            for name in names {
                var info = stat()
                lstat(folder.absolute(name), &info)
                print("COMPRESSED \(title): \(name): \(info.st_size) bytes, \(info.st_blocks * 512) on disk, st_flags \(info.st_flags), \(ask(folder.absolute(name)))")
            }
        }
        say("single", "plain.txt", "small.txt", "packed-plain.txt", "packed-small.txt")
        try #require(clonefile(folder.absolute("packed-plain.txt"), folder.absolute("clone.txt"), 0) == 0)
        say("cloned", "packed-plain.txt", "clone.txt")
        try #require(unlink(folder.absolute("clone.txt")) == 0)
        say("clone is gone", "packed-plain.txt")
        // A file that only has a resource fork, like old fonts.
        try Data().write(to: URL(fileURLWithPath: folder.absolute("font")))
        try Data(repeating: 1, count: 300_000).write(to: URL(fileURLWithPath: folder.absolute("font") + "/..namedfork/rsrc"))
        say("resource fork", "font")
        for path in ["/System/Library/Fonts/Helvetica.ttc", "/System/Library/Fonts/Menlo.ttc", "/bin/ls", "/usr/bin/swift"] {
            print("COMPRESSED system: \(path): \(ask(path))")
        }
    }

    @Test func snapshots() throws {
        let folder = try TemporaryFolder()
        let image = folder.absolute("disk.dmg")
        let volume = "/Volumes/SnapshotTest"
        print("SNAPSHOT create: \(run("/usr/bin/hdiutil", "create", "-size", "200m", "-fs", "APFS", "-volname", "SnapshotTest", image))")
        print("SNAPSHOT attach: \(run("/usr/bin/hdiutil", "attach", "-owners", "off", image))")
        defer { print("SNAPSHOT detach: \(run("/usr/bin/hdiutil", "detach", "-force", volume))") }
        func write(_ name: String) throws {
            try Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0 &* 7919 >> 3) }).write(to: URL(fileURLWithPath: path(name, in: volume)))
        }
        func say(_ title: String, _ names: String...) {
            for name in names { print("SNAPSHOT \(title): \(name): \(ask(path(name, in: volume)))") }
        }
        for name in ["old", "cloned", "changed"] { try write(name) }
        try #require(clonefile(path("cloned", in: volume), path("its clone", in: volume), 0) == 0)
        sync()
        say("before", "old", "cloned", "its clone", "changed")
        let tool = "/System/Library/Filesystems/apfs.fs/Contents/Resources/apfs_systemsnapshot"
        print("SNAPSHOT take: \(run(tool, "-s", "test", "-v", volume))")
        print("SNAPSHOT tmutil: \(run("/usr/bin/tmutil", "localsnapshot", volume))")
        print("SNAPSHOT list: \(run("/usr/sbin/diskutil", "apfs", "listSnapshots", volume))")
        say("after", "old", "cloned", "its clone", "changed")
        try write("new")
        try #require(clonefile(path("new", in: volume), path("new clone", in: volume), 0) == 0)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path("changed", in: volume)))
        try handle.write(contentsOf: Data(repeating: 7, count: 300_000))
        try handle.synchronize()
        try handle.close()
        say("later", "old", "cloned", "its clone", "changed", "new", "new clone")
        print("SNAPSHOT of the startup disk: \(run("/usr/bin/tmutil", "listlocalsnapshots", "/")) \(run("/usr/sbin/diskutil", "apfs", "listSnapshots", "/"))")
    }
}
#endif
