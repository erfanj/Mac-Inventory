#if canImport(Darwin)
import Darwin
import Foundation
import Testing

@testable import InventoryCore

/// Tries out disks with the formats that Macs use, and the disk that macOS runs from.
@Suite(.serialized) final class DiskTests {
    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
        try folder.makeFolder("disk")
    }

    // If a test has failed, its disk can still be there.
    deinit { _ = try? run(["detach", "-force", folder.absolute("disk")], attempts: 1) }

    // MARK: Disk images

    private func makeImage(_ name: String, format: String) throws {
        try hdiutil("create", "-size", "100m", "-fs", format, "-volname", "UNTITLED", folder.absolute("\(name).dmg"))
    }

    /// Makes the contents of an image appear in the folder "disk".
    private func attach(_ name: String, _ options: String...) throws {
        try hdiutil(["attach", "-nobrowse", "-mountpoint", folder.absolute("disk")] + options + [folder.absolute("\(name).dmg")])
    }

    private func eject() throws { try hdiutil(["detach", folder.absolute("disk")]) }

    private func hdiutil(_ arguments: String...) throws { try hdiutil(arguments) }

    private func hdiutil(_ arguments: [String]) throws {
        // Disks are sometimes still busy right after something was written to them.
        try #require(try run(arguments, attempts: 20) == 0, "hdiutil \(arguments.joined(separator: " "))")
    }

    private func run(_ arguments: [String], attempts: Int) throws -> Int32 {
        var status: Int32 = -1
        let start = ContinuousClock.now
        for attempt in 0..<attempts where status != 0 {
            if attempt > 0 { usleep(250_000) }
            let (code, output) = try start_(["/usr/bin/hdiutil"] + arguments)
            status = code
            guard status != 0 else { continue }
            print("BUSY \(ProcessInfo.processInfo.processIdentifier) attempt \(attempt) after \(ContinuousClock.now - start): \(arguments.joined(separator: " ")): \(status) \(output)")
            if arguments.first == "detach" {
                print("WHO", try start_(["/usr/bin/sudo", "-n", "/usr/sbin/lsof", "-w", "-n", "-P", arguments.last!]).1)
            }
        }
        return status
    }

    private func start_(_ command: [String]) throws -> (Int32, String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: command[0])
        process.arguments = Array(command.dropFirst())
        (process.standardOutput, process.standardError) = (pipe, pipe)
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: Tests

    @Test(arguments: ["APFS", "HFS+", "MS-DOS FAT32", "ExFAT"])
    func itemsOnOtherDisks(format: String) throws {
        // Like the memory cards of two cameras of the same model: same name, same folders, and files that look the same.
        let names = ["Things/plain.txt", "Things/Größe.txt", "Things/folder/日本語.txt", "Things/folder/empty"]
        for image in ["one", "other"] {
            try makeImage(image, format: format)
            try attach(image)
            for name in names {
                try folder.makeFile("disk/" + name, bytes: name.hasSuffix(".txt") ? 10_000 : 0)
                let date = [FileAttributeKey.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)]
                try FileManager.default.setAttributes(date, ofItemAtPath: folder.absolute("disk/" + name))
            }
            try eject()
        }

        try attach("one")
        let first = try scanThings()
        let volume = first.tree.volume
        #expect(volume.isLocal && !volume.isReadOnly && !volume.isStartupVolume)
        #expect(volume.hasLastingNumbers == !format.contains("FAT"))
        #expect(volume.identifier != nil)
        for id in first.ids { #expect(first.tree.canMoveToTrash(id)) }
        expect(first, .same, "after the scan")
        let things = try first.tree.id("Things")
        #expect(first.tree[things].allocated >= 30_000)
        #expect(ReclaimableSpace.measure(things, in: first.tree) == first.tree[things].allocated)

        try eject()
        expect(first, .missing, "without the disk")
        try attach("other")
        expect(first, .replaced, "with another disk")
        try eject()
        // macOS 15 gives a FAT32 disk another identifier each time it's connected. Better to ask for a new scan than to
        // take another disk for this one.
        let isMacOS15 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 15
        let recognized: ScannedItem.Status = isMacOS15 && format == "MS-DOS FAT32" ? .replaced : .same
        try attach("one", "-readonly")
        expect(first, recognized, "on the disk that can only be read")
        let readOnly = try scanThings()
        for id in readOnly.ids { #expect(!readOnly.tree.canMoveToTrash(id)) }
        try eject()
        try attach("one")
        expect(first, recognized, "with the first disk again")

        let second = try scanThings()
        // Disks can store the letters with dots as two characters each. For Swift, it's still the same name.
        let id = try #require(second.ids.first { second.tree.name(of: $0) == "Größe.txt" })
        let item = second.tree.scannedItem(id)
        var trashed: NSURL?
        try FileManager.default.trashItem(at: item.url, resultingItemURL: &trashed)
        let trashedURL = try #require(trashed as URL?)
        #expect(item.status() == .missing)
        #expect(item.status(at: trashedURL) == .same)
        try FileManager.default.moveItem(at: trashedURL, to: item.url)
        expect(second, .same, "after it was put back")

        try folder.makeFile("disk/new.txt", bytes: 20_000)
        try #require(rename(folder.absolute("disk/new.txt"), folder.absolute("disk/Things/Größe.txt")) == 0)
        #expect(item.status() == .replaced)
    }

    private typealias Things = (tree: FileTree, ids: [NodeID])

    /// Scans the disk that's there now.
    private func scanThings() throws -> Things {
        let tree = try DiskScanner(path: folder.absolute("disk")).runBlocking().tree
        let things = try tree.id("Things")
        let ids = tree.allIDs.filter { tree.isInside($0, things) }
        #expect(ids.count == 6)
        return (tree, ids)
    }

    private func expect(_ things: Things, _ status: ScannedItem.Status, _ moment: String) {
        for id in things.ids {
            #expect(things.tree.scannedItem(id).status() == status, "\(things.tree.path(of: id)) \(moment)")
        }
    }

    /// The startup disk has two volumes that look like one. Only one of them can be changed.
    @Test func startupDisk() throws {
        #expect(ScannedVolume(containing: "/").isStartupVolume)
        #expect(ScannedVolume(containing: "/").hasTrash)
        #expect(ScannedVolume(containing: "/").hasLastingNumbers)
        #expect(!ScannedVolume(containing: "/Users").isStartupVolume)
        #expect(ScannedVolume(containing: "/Users").hasTrash)

        // The places where one volume leads to the other.
        let list = try String(contentsOfFile: "/usr/share/firmlinks", encoding: .utf8)
        let firmlinks = Set(list.split(separator: "\n").map { $0.prefix { $0 != "\t" } })
        #expect(firmlinks.contains("/usr/local"))

        let tree = try DiskScanner(path: "/usr").runBlocking().tree
        let ids = tree.allIDs.dropFirst().filter { !tree[$0].flags.contains(.symbolicLink) }
        var checked = (sealed: 0, other: 0)
        for id in ids {
            let path = tree.path(of: id)
            var info = statfs()
            guard statfs(path, &info) == 0 else { continue }
            let mountPoint = withUnsafeBytes(of: info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let isSealed = mountPoint == "/" || firmlinks.contains(Substring(path))
            #expect(tree.volume.isSealed(tree[id].fileID) == isSealed, "\(path)")
            if isSealed { checked.sealed += 1 } else { checked.other += 1 }
            if isSealed { #expect(!tree.canMoveToTrash(id), "\(path)") }
            if (checked.sealed + checked.other) % 50 == 0 { #expect(tree.scannedItem(id).status() == .same, "\(path)") }
        }
        #expect(checked.sealed > 1_000)
        #expect(tree.scannedItem(try tree.id("local")).status() == .same)
        print("Items of macOS: \(checked.sealed), others: \(checked.other)")
    }
}
#endif
