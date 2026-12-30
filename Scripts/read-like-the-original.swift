// How long a folder takes the way Disk Inventory X reads it: with one FileManager enumerator on one thread, asking for
// the same properties. The app isn't included in this, only the reading.
import Foundation

let keys: [URLResourceKey] = [
    .nameKey, .isVolumeKey, .isPackageKey, .isDirectoryKey, .typeIdentifierKey, .fileSizeKey, .totalFileAllocatedSizeKey,
]
let folder = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
var files = 0
var bytes = 0
let time = ContinuousClock().measure {
    let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)!
    while true {
        let isDone = autoreleasepool {
            guard let url = enumerator.nextObject() as? URL else { return true }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory != true { files += 1 }
            bytes += values?.totalFileAllocatedSize ?? 0
            return false
        }
        if isDone { break }
    }
}
print("\(files) files, \(bytes.formatted(.byteCount(style: .file))), \(time)")
