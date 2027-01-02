import Foundation
import Synchronization
import Testing

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A folder that is deleted again when the test is over.
final class TemporaryFolder {
    let path: String

    init(in place: URL = FileManager.default.temporaryDirectory) throws {
        let base = place.appendingPathComponent("inventory-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // The scanner reports real paths, and the temporary folder on macOS is behind a symbolic link.
        let resolved = realpath(base.path, nil)!
        path = String(cString: resolved)
        free(resolved)
    }

    deinit {
        chmodRecursively()
        try? FileManager.default.removeItem(atPath: path)
    }

    func absolute(_ relative: String) -> String { relative.isEmpty ? path : path + "/" + relative }

    func makeFolder(_ relative: String) throws {
        try FileManager.default.createDirectory(atPath: absolute(relative), withIntermediateDirectories: true)
    }

    func makeFile(_ relative: String, bytes: Int = 0) throws {
        let folder = (absolute(relative) as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: bytes).write(to: URL(fileURLWithPath: absolute(relative)))
    }

    /// Gives a file another name.
    func makeLink(_ relative: String, to existing: String) throws {
        try #require(link(absolute(existing), absolute(relative)) == 0)
    }

    /// Fills the folder with a few thousand items, including links and unusual names.
    func makeRandomContents(seed: UInt64) throws {
        var generator = SeededGenerator(seed: seed)
        let names = ["plain", ".hidden", "with space", "ünïcödé", "emoji 🗂️", "line\nbreak", "日本語", "UPPER.JPG", "archive.tar.gz"]
        var folders = [""]
        for number in 0..<150 {
            let parent = folders.randomElement(using: &generator)!
            let name = "\(names.randomElement(using: &generator)!) \(number)"
            folders.append(parent.isEmpty ? name : parent + "/" + name)
            try makeFolder(folders.last!)
        }
        var files: [String] = []
        for number in 0..<2_500 {
            let parent = folders.randomElement(using: &generator)!
            let path = (parent.isEmpty ? "" : parent + "/") + "\(number) \(names.randomElement(using: &generator)!)"
            let roll = Int.random(in: 0..<20, using: &generator)
            if roll == 0, let target = files.randomElement(using: &generator) {
                try makeLink(path, to: target)
            } else if roll == 1 {
                try #require(symlink("/", absolute(path)) == 0)
            } else {
                try makeFile(path, bytes: Int.random(in: 0..<30_000, using: &generator))
                files.append(path)
            }
        }
    }

    /// Makes sure that folders made unreadable by a test can be deleted.
    private func chmodRecursively() {
        chmod(path, 0o700)
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        for item in items where (try? FileManager.default.contentsOfDirectory(atPath: absolute(item))) == nil {
            chmod(absolute(item), 0o700)
        }
    }
}

/// The same tree every time for the same seed.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// What a plain one-item-at-a-time walk finds. The scanner's results are checked against this.
struct ReferenceWalk {
    var files: [String: (allocated: Int64, logical: Int64)] = [:]
    var folders: Set<String> = []
    /// Totals that count files with several names once.
    var allocated: Int64 = 0
    var logical: Int64 = 0
    private var seen: Set<UInt64> = []

    init(_ root: String) { walk(root) }

    private mutating func walk(_ folder: String) {
        folders.insert(folder)
        guard let stream = opendir(folder) else { return }
        var names: [String] = []
        while let item = readdir(stream) {
            names.append(withUnsafePointer(to: &item.pointee.d_name) {
                String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
            })
        }
        closedir(stream)
        for name in names where name != "." && name != ".." {
            let path = folder + "/" + name
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFDIR {
                walk(path)
                continue
            }
            let size = (allocated: Int64(info.st_blocks) * 512, logical: Int64(info.st_size))
            files[path] = size
            if info.st_nlink > 1, !seen.insert(UInt64(info.st_ino)).inserted { continue }
            allocated += size.allocated
            logical += size.logical
        }
    }
}

#if canImport(Darwin)
/// Runs a program and waits for it. Returns what it said, and how it ended.
@discardableResult
func run(_ program: String, _ arguments: [String]) throws -> (output: String, status: Int32) {
    let (process, output) = (Process(), Pipe())
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    // What looks for mistakes in these tests would also get into other programs.
    process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("DYLD_") }
    (process.standardOutput, process.standardError) = (output, output)
    try process.run()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (text, process.terminationStatus)
}
#endif

/// Runs something in a thread that only has so many bytes for calls inside calls. Without optimising, calls need a lot more
/// than in the app, so then there's enough for everything.
func withStack<Result: Sendable>(of size: Int, _ work: @escaping @Sendable () throws -> Result) throws -> Result {
    let result = Mutex<Swift.Result<Result, any Error>?>(nil)
    let isDone = DispatchSemaphore(value: 0)
    let thread = Thread {
        let outcome = Swift.Result(catching: work)
        result.withLock { $0 = outcome }
        isDone.signal()
    }
    thread.stackSize = _isDebugAssertConfiguration() ? 8 << 20 : size
    thread.start()
    isDone.wait()
    return try result.withLock { $0! }.get()
}
