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

func number(_ text: String, for argument: String) -> Int {
    guard let number = Int(text), (1...1000).contains(number) else { fail("\(argument) needs a number from 1 to 1000") }
    return number
}

let usage = """
    usage: inventory <folder or saved scan> [--output file] [--threads n] [--runs n]
                     [--image file.ppm] [--size WIDTHxHEIGHT] [--dark] [--zoom path] [--logical]

    Scans a folder and prints where its space goes. With --runs, repeats the scan and prints timings.
    With --output, also saves the scan, so that this tool and the app can open it later. If the file's name ends in .csv
    or .json, it's made for other programs instead.
    With --image, also draws the treemap.
    """

var path: String?
var threads: Int?
var runs = 1
var output: String?
var image: String?
var imageSize = (width: 1600, height: 1000)
var isDark = false
var zoom: String?
var options = TreemapLayout.Options()

var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    func value() -> String { arguments.next() ?? { fail("\(argument) needs a value\n\n\(usage)") }() }
    switch argument {
    case "--threads": threads = number(value(), for: argument)
    case "--runs": runs = number(value(), for: argument)
    case "--output", "-o": output = value()
    case "--image": image = value()
    case "--size":
        let parts = value().split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, parts.allSatisfy({ (1...16_384).contains($0) }) else {
            fail("--size needs a width and a height, such as 1600x1000")
        }
        imageSize = (parts[0], parts[1])
    case "--dark": isDark = true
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

/// What to show, and how it was obtained.
func load(_ path: String, threads: Int?) -> (scan: SavedScan, verb: String) {
    let url = URL(fileURLWithPath: path)
    if SavedScan.isSavedScan(url) {
        do { return (try SavedScan(contentsOf: url), "opened") } catch {
            fail("Couldn't open \(path): \(error.localizedDescription)")
        }
    }
    do {
        let result = try DiskScanner(path: path, threadCount: threads).runBlocking()
        let volume = Volume(url: URL(fileURLWithPath: result.tree.rootPath, isDirectory: true))
        let details = SavedScan.Details(
            name: volume?.name ?? result.tree.name(of: .root), date: Date(), issues: result.issues, space: volume?.space)
        return (SavedScan(tree: result.tree, details: details), "scanned")
    } catch ScanError.cannotOpen(_, let number) {
        fail("Couldn't scan \(path): \(String(cString: strerror(number)))")
    } catch {
        fail("Couldn't scan \(path): \(error)")
    }
}

var (loaded, time) = measure { load(path, threads: threads) }
var times = [time]
for _ in 1..<runs {
    (loaded, time) = measure { load(path, threads: threads) }
    times.append(time)
}
let (scan, verb) = loaded
let tree = scan.tree
let root = tree[.root]

print("\(tree.rootPath)")
if verb == "opened" { print("  scanned on \(scan.details.date.formatted(date: .abbreviated, time: .shortened))") }
print("  \(formatted(root.allocated)) on disk, \(formatted(root.logical)) of content")
print("  \(root.fileCount) files in \(tree.folderCount) folders, \(scan.details.issues.count) folders unreadable")
let sorted = times.sorted()
print(String(format: "  \(verb) in %.0f ms (fastest of %d: %.0f ms)", sorted[sorted.count / 2], runs, sorted[0]))

for category in tree.usage(in: .root, metric: options.metric, opensPackages: true) where category.bytes > 0 {
    let kinds = category.kinds.prefix(3).map(\.kind.name).joined(separator: ", ")
    print("  \(formatted(category.bytes))\t\(category.category.title) (\(category.files) files: \(kinds))")
}

if let output {
    let url = URL(fileURLWithPath: output)
    do {
        let (_, time) = try measure {
            if let format = ScanExport.Format(rawValue: url.pathExtension.lowercased()) {
                try ScanExport.write(scan, as: format, to: url)
            } else {
                try scan.write(to: url)
            }
        }
        print(String(format: "  saved in %.0f ms", time))
    } catch {
        fail("Couldn't write \(output): \(error.localizedDescription)")
    }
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
