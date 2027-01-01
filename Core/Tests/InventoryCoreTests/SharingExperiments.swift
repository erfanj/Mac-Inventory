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

    @discardableResult
    private func shell(_ script: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script]
        let pipe = Pipe()
        (process.standardOutput, process.standardError) = (pipe, pipe)
        do { try process.run() } catch { return "\(error)" }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output
    }

    /// What local snapshots of Time Machine do to the files that they have.
    @Test func snapshots() throws {
        let folder = try TemporaryFolder()
        func write(_ name: String) throws {
            try Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0 &* 7919 >> 3) })
                .write(to: URL(fileURLWithPath: folder.absolute(name)))
        }
        func say(_ title: String, _ names: String...) {
            for name in names { print("SNAPSHOT \(title): \(name): \(ask(folder.absolute(name)))") }
        }
        func free() -> Int64 {
            var info = statfs()
            statfs(folder.path, &info)
            return Int64(info.f_bfree) * Int64(info.f_bsize)
        }
        for name in ["old", "grows", "cloned", "changed", "was cloned"] { try write(name) }
        for (source, target) in [("cloned", "its clone"), ("was cloned", "gone")] {
            try #require(clonefile(folder.absolute(source), folder.absolute(target), 0) == 0)
        }
        unlink(folder.absolute("gone"))
        run("/usr/bin/ditto", "/System/Library/Fonts/Menlo.ttc", folder.absolute("compressed"))
        try Data(repeating: 1, count: 300_000).write(to: URL(fileURLWithPath: folder.absolute("old") + "/..namedfork/rsrc"))
        sync()
        let all = ["old", "grows", "cloned", "its clone", "changed", "was cloned", "compressed"]
        for name in all { say("before", name) }
        let script = """
            sdk="$(xcrun --show-sdk-path)"
            grep -rn 'snapshot' "$sdk"/usr/include/*.modulemap | head -5
            grep -n 'LIST_SNAPSHOT\\|CLONE_REFCNT\\|EF_SHARES' "$sdk"/usr/include/sys/*.h
            sudo -n launchctl enable system/com.apple.backupd
            ls /System/Library/LaunchDaemons | grep -i backupd
            for name in com.apple.backupd com.apple.backupd-helper; do
              sudo -n launchctl bootstrap system /System/Library/LaunchDaemons/$name.plist
            done
            sleep 2
            sudo -n launchctl print system/com.apple.backupd 2>&1 | head -8
            tmutil localsnapshot; tmutil listlocalsnapshots /
            """
        print(shell(script).split(separator: "\n").map { "SNAPSHOT script: \($0)" }.joined(separator: "\n"))
        print("SNAPSHOT names: \(Snapshot.all(onDiskOf: folder.path)?.map(\.name) ?? ["?"])")
        for name in all { say("after", name) }
        try write("new")
        for (name, isAppending) in [("changed", false), ("grows", true)] {
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: folder.absolute(name)))
            if isAppending { try handle.seekToEnd() }
            try handle.write(contentsOf: Data(repeating: 7, count: 300_000))
            try handle.synchronize()
            try handle.close()
        }
        for name in all + ["new"] { say("later", name) }
        let tree = try DiskScanner(path: folder.path).runBlocking().tree
        for id in tree.children(of: .root) {
            print("SNAPSHOT freed: \(tree.name(of: id)): \(tree[id].allocated), \(ReclaimableSpace().measure([id], in: tree) as Any)")
        }
        for name in ["old", "new"] {
            sync()
            let before = free()
            unlink(folder.absolute(name))
            sync()
            print("SNAPSHOT deleting \(name) frees \(free() - before)")
        }
        print("SNAPSHOT end: \(shell("tmutil deletelocalsnapshots /; tmutil listlocalsnapshots /"))")
        sync()
        for name in all where name != "old" { say("without it", name) }
    }
}
#endif
