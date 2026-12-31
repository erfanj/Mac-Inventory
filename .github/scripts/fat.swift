// Temporary. Shows what macOS says about a disk each time it's connected.
import Darwin
import Foundation

func run(_ tool: String, _ arguments: String...) -> String {
    let (process, pipe) = (Process(), Pipe())
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

func identifier(_ path: String) -> String {
    var request = attrlist()
    request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    request.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_UUID)
    var reply = [UInt8](repeating: 0, count: 64)
    guard getattrlist(path, &request, &reply, reply.count, 0) == 0 else { return "error \(errno)" }
    return reply[4..<20].map { String(format: "%02x", $0) }.joined()
}

func describe(_ mount: String, _ title: String) {
    var info = statfs()
    statfs(mount, &info)
    let type = withUnsafeBytes(of: info.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    let device = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    var item = stat()
    lstat(mount + "/Things/a.txt", &item)
    var folder = stat()
    lstat(mount + "/Things", &folder)
    let url = URL(filePath: mount)
    let foundation = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString ?? "none"
    let disk = run("/usr/sbin/diskutil", "info", device).split(separator: "\n").filter { $0.contains("UUID") }
        .map { $0.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " = ") }.joined(separator: ", ")
    print("  \(title): \(type) flags \(String(info.f_flags, radix: 16)) | identifier \(identifier(mount)), again \(identifier(mount)) | Foundation \(foundation) | diskutil: \(disk)")
    print("    file \(item.st_ino) \(item.st_size) bytes, modified \(item.st_mtimespec.tv_sec).\(item.st_mtimespec.tv_nsec), born \(item.st_birthtimespec.tv_sec) | folder \(folder.st_ino), modified \(folder.st_mtimespec.tv_sec).\(folder.st_mtimespec.tv_nsec), born \(folder.st_birthtimespec.tv_sec)")
}

setvbuf(stdout, nil, _IOLBF, 0)
print(ProcessInfo.processInfo.operatingSystemVersionString)
let base = NSTemporaryDirectory() + "fat-\(getpid())"
let mount = realpath(NSTemporaryDirectory(), nil).map { String(cString: $0) }! + "/fat-\(getpid())/disk"
try FileManager.default.createDirectory(atPath: mount, withIntermediateDirectories: true)
for format in ["MS-DOS FAT32", "ExFAT"] {
    print(format)
    for name in ["one", "other"] {
        let image = "\(base)/\(name) \(format).dmg"
        let created = run("/usr/bin/hdiutil", "create", "-size", "100m", "-fs", format, "-volname", "UNTITLED", image)
        if !FileManager.default.fileExists(atPath: image) { print(created) }
        for time in 1...3 {
            var arguments = ["attach", "-nobrowse", "-mountpoint", mount, image]
            if time == 3 { arguments.insert("-readonly", at: 1) }
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/hdiutil")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            if time == 1 {
                try FileManager.default.createDirectory(atPath: mount + "/Things", withIntermediateDirectories: true)
                try Data(repeating: 1, count: 10_000).write(to: URL(filePath: mount + "/Things/a.txt"))
                sync()
            }
            describe(mount, "\(name), \(["first", "second", "third, read-only"][time - 1]) time")
            for _ in 1...20 {
                if run("/sbin/mount").contains(mount) == false { break }
                _ = run("/usr/bin/hdiutil", "detach", mount)
            }
        }
    }
}
