#if canImport(Darwin)
import Darwin
import Foundation
import Synchronization
import Testing

@testable import InventoryCore

/// Tries out disks with the formats that Macs use, and the disk that macOS runs from.
@Suite(.serialized) final class DiskTests {
    let folder: TemporaryFolder
    /// The disk in the folder "disk", such as "/dev/disk4".
    private var device: String?

    init() throws {
        folder = try TemporaryFolder()
        try folder.makeFolder("disk")
    }

    deinit { if let device { _ = try? hdiutil("detach", "-force", device) } }

    // MARK: Disk images

    func makeImage(_ name: String, format: String, size: String = "100m") throws {
        try hdiutil("create", "-size", size, "-fs", format, "-volname", "UNTITLED", folder.absolute("\(name).dmg"))
    }

    /// Makes the contents of an image appear in the folder "disk".
    func attach(_ name: String, _ options: String..., isHidden: Bool = true) throws {
        let output = try hdiutil(
            ["attach"] + (isHidden ? ["-nobrowse"] : []) + ["-mountpoint", folder.absolute("disk")] + options
                + [folder.absolute("\(name).dmg")])
        device = output.split(whereSeparator: \.isWhitespace).first { $0.hasPrefix("/dev/disk") }.map(String.init)
    }

    /// If the disk is busy, it can disappear from the folder without being ejected. Trying again only works with its
    /// device.
    private func eject() throws {
        try hdiutil("detach", try #require(device))
        device = nil
    }

    @discardableResult private func hdiutil(_ arguments: String...) throws -> String { try hdiutil(arguments) }

    /// Returns what the tool prints. macOS sometimes keeps a disk busy after something was written to it. That can take a
    /// while, because all the other tests are running at the same time.
    private func hdiutil(_ arguments: [String]) throws -> String {
        let start = ContinuousClock.now
        while true {
            let (output, status) = try run("/usr/bin/hdiutil", arguments)
            if status == 0 { return output }
            guard start.duration(to: .now) < .seconds(120) else {
                throw DiskError(description: "hdiutil \(arguments.joined(separator: " ")): \(output)")
            }
            usleep(500_000)
        }
    }

    private struct DiskError: Error, CustomStringConvertible { let description: String }

    // MARK: Tests

    /// People look for what takes up space when their disk is full.
    @Test(arguments: ["APFS", "HFS+", "ExFAT"])
    func savingOnAFullDisk(format: String) throws {
        try makeImage("small", format: format, size: "20m")
        try attach("small")
        let path = folder.absolute("disk")
        for name in ["old.inventory", "old.csv", "filler"] { try folder.makeFile("disk/" + name, bytes: 3) }
        let scan = SavedScan(tree: .random(seed: 3, items: 60_000), details: .init(name: "Full", date: .now))

        let filler = try FileHandle(forWritingTo: URL(fileURLWithPath: folder.absolute("disk/filler")))
        defer { try? filler.close() }
        for room in [200_000, 0] {
            var info = statfs()
            while statfs(path, &info) == 0, UInt64(info.f_bavail) * UInt64(info.f_bsize) > room {
                let hasWritten: Void? = try? filler.write(contentsOf: Data(count: 50_000))
                if hasWritten == nil || fsync(filler.fileDescriptor) != 0 { break }
            }
            for name in ["old.inventory", "new.inventory", "old.csv", "new.csv"] {
                let url = URL(fileURLWithPath: folder.absolute("disk/" + name))
                let isTable = name.hasSuffix(".csv")
                let error = #expect(throws: (any Error).self, "\(name), \(room)") {
                    if isTable { try ScanExport.write(scan, as: .csv, to: url) } else { try scan.write(to: url) }
                }
                print("On a full disk with \(format), \(room) bytes left, \(name): \(error?.localizedDescription ?? "")")
            }
            // Nothing is left of the new ones, and the old ones haven't changed.
            let files = try FileManager.default.subpathsOfDirectory(atPath: path)
            #expect(!files.contains { $0.contains("new.") || $0.contains("unfinished") }, "\(files)")
            for name in ["old.inventory", "old.csv"] {
                #expect(try Data(contentsOf: URL(fileURLWithPath: folder.absolute("disk/" + name))).count == 3)
            }
        }
    }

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
        #expect(!first.tree.isOnServer && !first.tree.isOnReadOnlyDisk)
        for id in first.ids { #expect(first.tree.canMoveToTrash(id)) }
        expect(first, .same, "after the scan")
        let things = try first.tree.id("Things")
        #expect(first.tree[things].allocated >= 30_000)
        #expect(ReclaimableSpace().measure([things], in: first.tree)?.bytes == first.tree[things].allocated)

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
        #expect(readOnly.tree.isOnReadOnlyDisk)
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

    @Test func visibleDisks() throws {
        func isListed() -> Bool { Volume.visibleMountPoints().contains { $0.path == folder.absolute("disk") } }
        /// Waits for disks if it has to.
        func finderShows() -> Set<String> {
            let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes)
            return Set((urls ?? []).map(\.path))
        }
        #expect(Volume.visibleMountPoints().first?.path == "/")
        #expect(Set(Volume.visibleMountPoints().map(\.path)) == finderShows())
        try makeImage("one", format: "APFS")
        try attach("one")
        #expect(!isListed())
        try eject()
        try attach("one", isHidden: false)
        #expect(isListed())
        #expect(Set(Volume.visibleMountPoints().map(\.path)) == finderShows())
        #expect(Volume(url: URL(filePath: folder.absolute("disk")))?.name == "UNTITLED")
        try eject()
        #expect(!isListed())
    }

    /// Some people pull the cable in the middle of a scan.
    @Test func disksThatVanish() throws {
        try makeImage("one", format: "APFS")
        try attach("one")
        for number in 0..<1000 { try folder.makeFile("disk/\(number % 10)/\(number)/file", bytes: 1) }
        // The disk itself, and everything on it. macOS can add a few files of its own.
        let (path, complete) = (folder.absolute("disk"), 1 + 10 + 1000 + 1000)
        #expect(try DiskScanner(path: path).runBlocking().tree.nodes.count >= complete)
        for round in 1...5 {
            if device == nil { try attach("one") }
            // One scan after another, so that the disk certainly vanishes during one of them.
            let isDone = DispatchSemaphore(value: 0)
            let last = Mutex<Result<ScanResult, any Error>?>(nil)
            Thread.detachNewThread {
                var result: Result<ScanResult, any Error>
                repeat {
                    result = Result { try DiskScanner(path: path).runBlocking() }
                } while (try? result.get().tree.nodes.count) ?? 0 >= complete
                last.withLock { $0 = result }
                isDone.signal()
            }
            usleep(50_000)
            try hdiutil("detach", "-force", try #require(device))
            device = nil
            try #require(isDone.wait(timeout: .now() + 60) == .success, "The scan never ends, in round \(round)")
            // It ends with an error, or with what it has found and why that isn't everything. If the last scan started after
            // that, it has only found the empty folder that the disk was in.
            guard case .success(let scan)? = last.withLock({ $0 }) else { continue }
            #expect(scan.tree.nodes.count < complete)
            #expect(!scan.issues.isEmpty || scan.tree.nodes.count == 1)
        }
    }

    /// Whoever throws away a folder doesn't mean the disk that has been mounted in it since.
    @Test func foldersWithDisksInside() throws {
        try folder.makeFile("disk/before.txt", bytes: 10)
        let before = try DiskScanner(path: folder.path).runBlocking().tree
        try makeImage("one", format: "APFS")
        try attach("one")
        #expect(before.scannedItem(.root).status() == .holdsDisk)
        #expect(before.scannedItem(try before.id("disk")).status() == .replaced)
        #expect(before.unchangedFolder(around: [try before.id("disk/before.txt")]) == .root)

        let tree = try DiskScanner(path: folder.path).runBlocking().tree
        let disk = try tree.id("disk")
        #expect(tree[disk].flags.contains(.mountPoint) && !tree.canMoveToTrash(disk))
        #expect(!tree.isComplete([.root]))
        #expect(tree.scannedItem(.root).status() == .holdsDisk)
        try folder.makeFolder("disk/folder")
        let inside = try DiskScanner(path: folder.absolute("disk")).runBlocking().tree
        #expect(inside.scannedItem(.root).status() == .same)
        #expect(inside.scannedItem(try inside.id("folder")).status() == .same)
        try eject()
        #expect(before.scannedItem(.root).status() == .same)
        #expect(before.scannedItem(try before.id("disk/before.txt")).status() == .same)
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
