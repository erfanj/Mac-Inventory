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

    /// The names of the snapshots of a volume, asked for by someone who isn't an administrator.
    private func snapshotNames(of volume: String) -> String {
        let folder = open(volume, O_RDONLY)
        guard folder >= 0 else { return "can't open: \(String(cString: strerror(errno)))" }
        defer { close(folder) }
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
        var buffer = [UInt8](repeating: 0, count: 65536)
        var names: [String] = []
        while true {
            let count = fs_snapshot_list(folder, &request, &buffer, buffer.count, 0)
            guard count > 0 else {
                return "\(names), then \(count)" + (count < 0 ? " \(String(cString: strerror(errno)))" : "")
            }
            buffer.withUnsafeBytes { bytes in
                var start = 0
                for _ in 0..<count {
                    let length = Int(bytes.loadUnaligned(fromByteOffset: start, as: UInt32.self))
                    let field = start + 4 + MemoryLayout<attribute_set_t>.size
                    let offset = Int(bytes.loadUnaligned(fromByteOffset: field, as: Int32.self))
                    names.append(String(cString: bytes.baseAddress!.advanced(by: field + offset).assumingMemoryBound(to: CChar.self)))
                    start += length
                }
            }
        }
    }

    @Test func compressedFiles() throws {
        let folder = try TemporaryFolder()
        let text = Data((0..<200_000).map { "Line \($0 % 977) of a file that gets smaller\n" }.joined().utf8)
        try text.write(to: URL(fileURLWithPath: folder.absolute("plain.txt")))
        let (source, archive) = (folder.absolute("plain.txt"), folder.absolute("archive.zip"))
        let packed = folder.absolute("packed")
        print("COMPRESSED zip: \(shell("ditto -c -k '\(source)' '\(archive)' && ditto -x -k --hfsCompression '\(archive)' '\(packed)'; ls -lO '\(packed)'"))")
        print("COMPRESSED single: \(ask(packed + "/plain.txt"))")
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
        func free() -> Int64 {
            var info = statfs()
            statfs(volume, &info)
            return Int64(info.f_bfree) * Int64(info.f_bsize)
        }
        for name in ["old", "cloned", "changed"] { try write(name) }
        try #require(clonefile(path("cloned", in: volume), path("its clone", in: volume), 0) == 0)
        sync()
        say("before", "old", "cloned", "its clone", "changed")
        for place in ["/", "/System/Volumes/Data", volume] { print("SNAPSHOT names of \(place): \(snapshotNames(of: place))") }
        let script = """
            echo '--- about Time Machine'
            sudo -n tmutil version; sudo -n tmutil destinationinfo
            defaults read /Library/Preferences/com.apple.TimeMachine
            sudo -n launchctl print system/com.apple.backupd 2>&1 | head -12
            sudo -n launchctl print-disabled system | grep -i 'backup\\|apfs\\|snapshot'
            echo '--- enable'
            sudo -n tmutil enable
            sudo -n tmutil localsnapshot /
            sudo -n tmutil localsnapshot \(volume)
            sudo -n log show --last 1m --style compact --predicate 'process == "backupd" OR process == "tmutil"' | tail -25 | cut -c1-260
            echo '--- bless'
            sudo -n bless --mount \(volume) --create-snapshot --verbose 2>&1 | tail -15
            mkdir -p \(volume)/System/Library/CoreServices
            sudo -n bless --folder \(volume)/System/Library/CoreServices --create-snapshot --verbose 2>&1 | tail -15
            echo '--- asr'
            asr help 2>&1 | grep -i snapshot
            echo '--- result'
            diskutil apfs listSnapshots \(volume); diskutil apfs listSnapshots /System/Volumes/Data
            """
        print(shell(script).split(separator: "\n").map { "SNAPSHOT script: \($0)" }.joined(separator: "\n"))
        say("after", "old", "cloned", "its clone", "changed")
        for place in ["/", "/System/Volumes/Data", volume] { print("SNAPSHOT names of \(place): \(snapshotNames(of: place))") }
        try write("new")
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path("changed", in: volume)))
        try handle.write(contentsOf: Data(repeating: 7, count: 300_000))
        try handle.synchronize()
        try handle.close()
        say("later", "old", "cloned", "its clone", "changed", "new")
        sync()
        let before = free()
        unlink(path("old", in: volume))
        sync()
        print("SNAPSHOT deleting frees \(free() - before)")
        // Parts of macOS that aren't compressed, which a snapshot holds on to.
        print(shell("find /System/Library -type f ! -flags +compressed -size +1M 2>/dev/null | head -4").split(separator: "\n")
            .map { "SNAPSHOT of macOS: \($0): \(ask(String($0)))" }.joined(separator: "\n"))
    }
}

@_silgen_name("fs_snapshot_list")
private func fs_snapshot_list(
    _ folder: Int32, _ attributes: UnsafeMutablePointer<attrlist>, _ buffer: UnsafeMutableRawPointer, _ size: Int,
    _ flags: UInt32
) -> Int32
#endif
