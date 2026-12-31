// Temporary. Finds out how far file numbers can be trusted, on every kind of disk that a Mac can write to.
import AppKit
import Darwin
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

@discardableResult
func run(_ arguments: String...) -> String {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self)
    if process.terminationStatus != 0 { print("FAILED", arguments, output) }
    return output
}

struct Item { var type: UInt32 = 0, id: UInt64 = 0, device: Int32 = 0, mount: UInt32 = 0, links: UInt32 = 0, size: Int64 = 0 }

/// Reads a folder the way the app does.
func bulk(_ path: String) -> [String: Item] {
    let descriptor = open(path, O_RDONLY | O_DIRECTORY)
    guard descriptor >= 0 else { return [:] }
    defer { close(descriptor) }
    var request = attrlist()
    request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_NAME)
        | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID)
    request.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
    request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_TOTALSIZE)
    let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 128 * 1024, alignment: 16)
    defer { buffer.deallocate() }
    var result: [String: Item] = [:]
    while true {
        let count = getattrlistbulk(descriptor, &request, buffer.baseAddress!, buffer.count, 0)
        if count <= 0 { return result }
        var record = UnsafeRawPointer(buffer.baseAddress!)
        for _ in 0..<count {
            var cursor = record + 4
            func next<T: BitwiseCopyable>(_ type: T.Type) -> T {
                defer { cursor += MemoryLayout<T>.size }
                return cursor.loadUnaligned(as: type)
            }
            let returned = next(attribute_set_t.self)
            let common = returned.commonattr
            var item = Item()
            if common & attrgroup_t(ATTR_CMN_ERROR) != 0 { _ = next(UInt32.self) }
            let nameStart = cursor
            let reference = next(attrreference_t.self)
            let name = String(cString: (nameStart + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
            if common & attrgroup_t(ATTR_CMN_DEVID) != 0 { item.device = next(dev_t.self) }
            if common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 { item.type = next(UInt32.self) }
            if common & attrgroup_t(ATTR_CMN_FILEID) != 0 { item.id = next(UInt64.self) }
            if returned.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 { item.mount = next(UInt32.self) }
            if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 { item.links = next(UInt32.self) }
            if returned.fileattr & attrgroup_t(ATTR_FILE_TOTALSIZE) != 0 { item.size = next(off_t.self) }
            result[name] = item
            record += Int(record.loadUnaligned(as: UInt32.self))
        }
    }
}

func status(_ path: String) -> stat? {
    var info = stat()
    return lstat(path, &info) == 0 ? info : nil
}

func hex(_ number: UInt64) -> String { String(number, radix: 16) }

func privateSize(_ path: String) -> String {
    var request = attrlist()
    request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
    let reply = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 8)
    defer { reply.deallocate() }
    let result = getattrlist(path, &request, reply.baseAddress!, 16, UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED))
    if result != 0 { return "error \(errno) (\(String(cString: strerror(errno))))" }
    let length = reply.loadUnaligned(as: UInt32.self)
    return length >= 12 ? "\(reply.loadUnaligned(fromByteOffset: 4, as: off_t.self))" : "only \(length) bytes"
}

print("=== macOS", ProcessInfo.processInfo.operatingSystemVersionString)

print("\n--- Do both ways of reading agree?")
for folder in ["/", "/usr", "/usr/libexec", "/System/Library", "/System/Volumes", "/Users", "/Applications", "/Library", "/private/var",
    "/private/etc", "/usr/bin", "/opt", NSHomeDirectory(), NSHomeDirectory() + "/Library"]
{
    var different: [String] = []
    let items = bulk(folder)
    let parent = status(folder)!.st_dev
    for (name, item) in items.sorted(by: { $0.key < $1.key }) {
        guard let info = status(folder == "/" ? "/" + name : folder + "/" + name) else { continue }
        if info.st_ino != item.id || info.st_dev != item.device || info.st_dev != parent {
            different.append("\(name): bulk \(hex(item.id)) dev \(item.device), lstat \(hex(info.st_ino)) dev \(info.st_dev), folder dev \(parent), mount \(item.mount)")
        }
    }
    print(folder, items.count, "items,", different.count, "special")
    for line in different.prefix(30) { print("   ", line) }
}

print("\n--- Which numbers do the two volumes of the startup disk use?")
struct Range { var low = UInt64.max, high: UInt64 = 0, files = 0, linked = 0 }
var ranges: [dev_t: Range] = [:]
var linked: [dev_t: Set<UInt64>] = [:]
let start = ContinuousClock.now
let roots = ["/System/Library", "/usr", "/bin", "/sbin", "/private", "/Library", "/Users", "/opt"]
var arguments: [UnsafeMutablePointer<CChar>?] = roots.map { strdup($0) } + [nil]
if let stream = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR, nil) {
    while let entry = fts_read(stream) {
        guard Int32(entry.pointee.fts_info) != FTS_DP, let info = entry.pointee.fts_statp?.pointee else { continue }
        ranges[info.st_dev, default: Range()].files += 1
        ranges[info.st_dev]!.low = min(ranges[info.st_dev]!.low, info.st_ino)
        ranges[info.st_dev]!.high = max(ranges[info.st_dev]!.high, info.st_ino)
        if info.st_nlink > 1, info.st_mode & S_IFMT == S_IFREG {
            ranges[info.st_dev]!.linked += 1
            linked[info.st_dev, default: []].insert(info.st_ino)
        }
        if start.duration(to: .now) > .seconds(100) { print("stopped early"); break }
    }
    fts_close(stream)
}
for (device, range) in ranges.sorted(by: { $0.value.files > $1.value.files }) {
    print("device \(device): \(range.files) items from \(hex(range.low)) to \(hex(range.high)), \(range.linked) names of files with several names (\(linked[device]?.count ?? 0) files)")
}
let sets = Array(linked.values)
for first in sets.indices { for second in sets.indices where second > first { print("in both:", sets[first].intersection(sets[second]).count) } }

func describe(_ names: [String], in folder: String, _ moment: String) {
    let items = bulk(folder)
    var line = moment.padding(toLength: 34, withPad: " ", startingAt: 0)
    for name in names {
        let info = status(folder + "/" + name)
        let (a, b) = (items[name].map { hex($0.id) } ?? "-", info.map { hex($0.st_ino) } ?? "-")
        line += " \(name)=" + (a == b ? a : "\(a)|\(b)")
    }
    print(line, "dev", status(folder)?.st_dev ?? 0)
}

let work = NSTemporaryDirectory() + "numbers-\(getpid())"
try! FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
func write(_ path: String, _ bytes: Int) { FileManager.default.createFile(atPath: path, contents: Data(repeating: 97, count: bytes)) }

for system in ["APFS", "HFS+", "MS-DOS FAT32", "ExFAT"] {
    print("\n--- \(system)")
    let image = work + "/\(system.replacingOccurrences(of: " ", with: "-")).dmg"
    let disk = work + "/disk"
    run("hdiutil", "create", "-quiet", "-size", "300m", "-fs", system, "-volname", "PROBE", image)
    try? FileManager.default.createDirectory(atPath: disk, withIntermediateDirectories: true)
    run("hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", disk, image)
    var info = statfs()
    statfs(disk, &info)
    let type = withUnsafeBytes(of: info.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    let from = withUnsafeBytes(of: info.f_mntfromname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    let values = try? URL(filePath: disk).resourceValues(forKeys: [.volumeSupportsPersistentIDsKey, .volumeSupportsHardLinksKey, .volumeIsLocalKey, .volumeIsReadOnlyKey])
    print("type \(type) from \(from), lasting numbers: \(values?.volumeSupportsPersistentIDs as Any), hard links: \(values?.volumeSupportsHardLinks as Any), local: \(values?.volumeIsLocal as Any), read-only: \(values?.volumeIsReadOnly as Any)")
    write(disk + "/a.txt", 10)
    write(disk + "/empty.txt", 0)
    write(disk + "/big.bin", 3_000_000)
    try! FileManager.default.createDirectory(atPath: disk + "/folder", withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(atPath: disk + "/emptyfolder", withIntermediateDirectories: true)
    write(disk + "/folder/inner.txt", 100)
    let names = ["a.txt", "empty.txt", "big.bin", "folder", "emptyfolder"]
    describe(names, in: disk, "new")
    describe(names, in: disk, "again")
    try! FileManager.default.createDirectory(atPath: disk + "/more", withIntermediateDirectories: true)
    for number in 0..<3000 { write(disk + "/more/\(number).txt", number % 7 == 0 ? 0 : 20) }
    _ = bulk(disk + "/more")
    describe(names, in: disk, "after 3000 other files")
    run("hdiutil", "detach", "-quiet", disk)
    run("hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", disk, image)
    describe(names, in: disk, "after ejecting it")
    let handle = FileHandle(forWritingAtPath: disk + "/a.txt")!
    handle.seekToEndOfFile(); handle.write(Data(repeating: 98, count: 200_000)); try! handle.close()
    write(disk + "/x", 50); rename(disk + "/x", disk + "/x"); unlink(disk + "/x")
    let filler = FileHandle(forWritingAtPath: disk + "/empty.txt")!
    filler.write(Data(repeating: 98, count: 2_000)); try! filler.close()
    describe(names, in: disk, "a.txt and empty.txt got longer")
    write(disk + "/new", 3_000_000)
    print("rename", rename(disk + "/new", disk + "/big.bin"))
    describe(names, in: disk, "big.bin replaced")
    unlink(disk + "/a.txt")
    write(disk + "/a.txt", 10)
    describe(names, in: disk, "a.txt deleted and made again")
    rmdir(disk + "/emptyfolder")
    mkdir(disk + "/emptyfolder", 0o755)
    describe(names, in: disk, "emptyfolder made again")
    print("private size of big.bin:", privateSize(disk + "/big.bin"), "blocks:", status(disk + "/big.bin")!.st_blocks * 512)
    if link(disk + "/big.bin", disk + "/other name.bin") == 0 {
        print("hard link: st_ino \(hex(status(disk + "/big.bin")!.st_ino)) and \(hex(status(disk + "/other name.bin")!.st_ino)), bulk \(hex(bulk(disk)["big.bin"]!.id)) and \(hex(bulk(disk)["other name.bin"]!.id)), links \(status(disk + "/big.bin")!.st_nlink), bulk links \(bulk(disk)["big.bin"]!.links), private size \(privateSize(disk + "/big.bin"))")
    } else {
        print("no hard links: \(String(cString: strerror(errno)))")
    }
    if clonefile(disk + "/big.bin", disk + "/clone.bin", 0) == 0 {
        print("clone: private size \(privateSize(disk + "/clone.bin"))")
        unlink(disk + "/other name.bin")
        print("clone without the hard link: private size \(privateSize(disk + "/clone.bin"))")
    } else {
        print("no clones: \(String(cString: strerror(errno)))")
    }
    do {
        let before = status(disk + "/a.txt")!
        var trashed: NSURL?
        try FileManager.default.trashItem(at: URL(filePath: disk + "/a.txt"), resultingItemURL: &trashed)
        let after = status(trashed!.path!)
        print("in the Trash: \(trashed!.path!.replacingOccurrences(of: work, with: "")), number \(hex(before.st_ino)) -> \(after.map { hex($0.st_ino) } ?? "-")")
        try FileManager.default.moveItem(at: trashed! as URL, to: URL(filePath: disk + "/a.txt"))
        print("put back: number \(hex(status(disk + "/a.txt")!.st_ino))")
    } catch { print("Trash:", error.localizedDescription) }
    run("hdiutil", "detach", "-quiet", disk)
}
try? FileManager.default.removeItem(atPath: work)
print("\nDone in", start.duration(to: .now))
