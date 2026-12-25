import Foundation
import InventoryCore

// A small command line front end for the engine: summaries, scan timings and treemap images.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func formatted(_ bytes: Int64) -> String {
    let units = ["bytes", "KB", "MB", "GB", "TB"]
    var value = Double(bytes)
    var unit = 0
    while abs(value) >= 1000, unit < units.count - 1 {
        value /= 1000
        unit += 1
    }
    return unit == 0 ? "\(bytes) bytes" : String(format: "%.1f %@", value, units[unit])
}

func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

func measure<T>(_ work: () throws -> T) rethrows -> (T, Double) {
    let clock = ContinuousClock()
    let start = clock.now
    let result = try work()
    return (result, milliseconds(clock.now - start))
}

let usage = """
    usage: inventory <folder> [--threads n] [--runs n]
                     [--image file.ppm] [--size WIDTHxHEIGHT] [--dark] [--zoom path] [--logical]

    Scans a folder and prints where its space goes. With --runs, repeats the scan and prints timings.
    With --image, also draws the treemap.
    """

var path: String?
var threads: Int?
var runs = 1
var image: String?
var imageSize = (width: 1600, height: 1000)
var isDark = false
var zoom: String?
var options = TreemapLayout.Options()

var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    func value() -> String { arguments.next() ?? { fail("\(argument) needs a value\n\n\(usage)") }() }
    switch argument {
    case "--threads": threads = Int(value())
    case "--runs": runs = max(1, Int(value()) ?? 1)
    case "--image": image = value()
    case "--size":
        let parts = value().split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, parts.allSatisfy({ (1...16_384).contains($0) }) else { fail(usage) }
        imageSize = (parts[0], parts[1])
    case "--dark": isDark = true
    case "--temp": break
    case "--zoom": zoom = value()
    case "--logical": options.metric = .logical
    case "--help", "-h":
        print(usage)
        exit(0)
    default:
        guard !argument.hasPrefix("-"), path == nil else { fail(usage) }
        path = argument
    }
}
guard let path else { fail(usage) }

var last: ScanResult?
var times: [Double] = []
for _ in 0..<runs {
    let scanner = DiskScanner(path: path, threadCount: threads)
    do {
        let result = try scanner.runBlocking()
        times.append(milliseconds(result.duration))
        last = result
    } catch {
        fail("Couldn't scan \(path): \(error)")
    }
}
guard let result = last else { exit(1) }
let tree = result.tree
let root = tree[.root]

print("\(tree.rootPath)")
print("  \(formatted(root.allocated)) on disk, \(formatted(root.logical)) of content")
print("  \(root.fileCount) files in \(result.folderCount) folders, \(result.issues.count) folders unreadable")
let sorted = times.sorted()
print(String(format: "  scanned in %.0f ms (fastest of %d: %.0f ms)", sorted[sorted.count / 2], runs, sorted[0]))

for category in tree.usage(in: .root, metric: options.metric, opensPackages: true) where category.bytes > 0 {
    let kinds = category.kinds.prefix(3).map(\.kind.name).joined(separator: ", ")
    print("  \(formatted(category.bytes))\t\(category.category.title) (\(category.files) files: \(kinds))")
}

if let image {
    var shown = NodeID.root
    if let zoom {
        guard let node = tree.node(atPath: zoom) else { fail("\(zoom) isn't inside \(tree.rootPath)") }
        shown = node
    }
    let (layout, layoutTime) = measure {
        TreemapLayout(tree: tree, root: shown, width: imageSize.width, height: imageSize.height, options: options)
    }
    let (picture, drawTime) = measure { TreemapImage(layout: layout, tree: tree, dark: isDark) }
    print(String(format: "  %d cells laid out in %.1f ms, drawn in %.1f ms", layout.cells.count, layoutTime, drawTime))
    var file = Data("P6\n\(picture.width) \(picture.height)\n255\n".utf8)
    file.reserveCapacity(picture.width * picture.height * 3 + 32)
    for offset in stride(from: 0, to: picture.pixels.count, by: 4) {
        file.append(contentsOf: picture.pixels[offset..<offset + 3])
    }
    do { try file.write(to: URL(fileURLWithPath: image)) } catch { fail("Couldn't write \(image): \(error)") }
}
