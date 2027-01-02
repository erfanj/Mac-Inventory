import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Writes a file that is either complete or not there.
enum SafeFile {
    /// Creates a file, or replaces the one that's there once everything is written. If something goes wrong, nothing has
    /// changed.
    static func write(to url: URL, _ body: (FileHandle) throws -> Void) throws {
        var info = stat()
        if stat(url.path, &info) == 0, info.st_mode & S_IFMT != S_IFREG {
            // Something like /dev/stdout can't be replaced. For a folder, this says what's wrong.
            let file = try FileHandle(forWritingTo: url)
            try body(file)
            return try file.close()
        }

        let (unfinished, temporaryFolder) = try create(for: url)
        defer {
            // Nothing is left there if all went well.
            try? FileManager.default.removeItem(at: temporaryFolder ?? unfinished)
        }
        let file = try FileHandle(forWritingTo: unfinished)
        do {
            try body(file)
            // Some servers only tell now that there wasn't enough room.
            try file.close()
            // Until now, someone can still change their mind.
            try Task.checkCancellation()
        } catch {
            try? file.close()
            throw error
        }
        // A file that a link leads to is replaced, and not the link.
        let target = url.resolvingSymlinksInPath()
        guard rename(unfinished.path, target.path) == 0 else {
            throw CocoaError.error(.fileWriteUnknown, userInfo: [
                NSFilePathErrorKey: url.path, NSUnderlyingErrorKey: POSIXError(.init(rawValue: errno) ?? .EIO),
            ])
        }
    }

    /// Makes an empty file that can be moved to a place later.
    private static func create(for url: URL) throws -> (file: URL, folder: URL?) {
        #if canImport(Darwin)
        // macOS has a folder for this on each disk. If someone chose a place in Documents, the app is allowed to write this
        // one file there, but not another one next to it.
        if let folder = try? FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        {
            let file = folder.appending(path: "unfinished")
            var (place, target) = (stat(), stat())
            if stat(folder.path, &place) == 0, stat(url.deletingLastPathComponent().path, &target) == 0,
                place.st_dev == target.st_dev, FileManager.default.createFile(atPath: file.path, contents: nil)
            {
                return (file, folder)
            }
            try? FileManager.default.removeItem(at: folder)
        }
        #endif
        let file = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).unfinished")
        try Data().write(to: file, options: .withoutOverwriting)
        return (file, nil)
    }
}
