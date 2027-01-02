// Makes a folder with made-up files of many kinds, for the UI tests and for screenshots.
//
// The files take up real space on disk but are never written, so this only takes a few seconds.
//
//     swift Scripts/make-demo-folder.swift "/Users/Shared/Mac Inventory Demo" [scale]
//
// With a scale of 1, the folder takes up about 21 GB. Next to it, there are three smaller ones: one with files that share
// their data, one with a folder that nobody may read, and one that looks like a home folder with a lot to clean up.
import Foundation

let arguments = CommandLine.arguments
guard arguments.count > 1 else { fatalError("Tell me where to put the folder.") }
let demo = arguments[1]
/// Where `file` puts things.
var root = demo
let scale = arguments.count > 2 ? Double(arguments[2])! : 1

/// Always gives the same numbers, so that every run makes the same folder.
struct FixedGenerator: RandomNumberGenerator {
    var state: UInt64 = 7
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
var random = FixedGenerator()
var randomAge = FixedGenerator(state: 99)

/// - Parameter days: How long ago the file was last changed.
func file(_ path: String, megabytes: Double, days: Double) {
    let path = "\(root)/\(path)"
    let folder = (path as NSString).deletingLastPathComponent
    try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let size = Int64(megabytes * scale * 1_000_000)
    let descriptor = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
    guard descriptor >= 0 else { fatalError("Can't create \(path): \(String(cString: strerror(errno)))") }
    var request = fstore_t(
        fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: size, fst_bytesalloc: 0)
    if size > 0, fcntl(descriptor, F_PREALLOCATE, &request) != 0 {
        fatalError("Not enough space for \(path): \(String(cString: strerror(errno)))")
    }
    ftruncate(descriptor, size)
    close(descriptor)
    try! FileManager.default.setAttributes([.modificationDate: Date.now - days * 24 * 60 * 60], ofItemAtPath: path)
}

/// Makes files with numbers in their names, for example "IMG_0001.heic". Sizes and ages are spread evenly over a range.
func files(_ pattern: String, _ count: Int, megabytes: ClosedRange<Double>, days: ClosedRange<Double>) {
    for number in 1...count {
        let name = pattern.replacingOccurrences(of: "#", with: String(format: "%04d", number))
        file(
            name, megabytes: Double.random(in: megabytes, using: &random),
            days: Double.random(in: days, using: &randomAge))
    }
}

file("Movies/Holiday in Norway.mov", megabytes: 2100, days: 500)
file("Movies/Anna’s Wedding.mp4", megabytes: 1250, days: 1200)
file("Movies/Short Film.fcpbundle/Original Media/Take 1.mov", megabytes: 620, days: 140)
file("Movies/Short Film.fcpbundle/Original Media/Take 2.mov", megabytes: 480, days: 139)
file("Movies/Short Film.fcpbundle/Render Files/Final.mov", megabytes: 350, days: 100)
files("Movies/Screen Recordings/Screen Recording #.mov", 9, megabytes: 30...190, days: 3...320)

files("Pictures/Photos Library.photoslibrary/originals/IMG_#.heic", 420, megabytes: 1...4, days: 4...2500)
files("Pictures/Photos Library.photoslibrary/originals/IMG_#.mov", 14, megabytes: 20...90, days: 10...1500)
files("Pictures/RAW/DSC_#.dng", 44, megabytes: 22...34, days: 900...930)
files("Pictures/Exports/Print #.tiff", 6, megabytes: 60...130, days: 60...90)
files("Pictures/Exports/Web #.jpg", 60, megabytes: 1...6, days: 60...400)

file("Music/Podcast/Episode 12.wav", megabytes: 540, days: 3)
file("Music/Podcast/Episode 12 Session.logicx/Media/Audio Files/Vocals.aif", megabytes: 380, days: 4)
files("Music/Albums/Northern Lights/Track #.flac", 12, megabytes: 24...48, days: 2600...2601)
files("Music/Albums/Late Summer/Track #.m4a", 14, megabytes: 6...14, days: 3100...3101)
files("Music/Audiobooks/Part #.m4b", 5, megabytes: 40...110, days: 800...820)

file("Documents/Scans/House Papers.pdf", megabytes: 410, days: 1500)
files("Documents/Invoices/Invoice #.pdf", 90, megabytes: 0.2...3, days: 5...2400)
files("Documents/Presentations/Quarter #.key", 6, megabytes: 25...120, days: 20...500)
file("Documents/Thesis.pages", megabytes: 85, days: 2400)
file("Documents/Backup 2023.zip", megabytes: 780, days: 1000)
file("Documents/Finances.numbers", megabytes: 12, days: 1)

file("Applications/Studio.app/Contents/MacOS/Studio", megabytes: 310, days: 45)
file("Applications/Studio.app/Contents/Resources/Assets.car", megabytes: 260, days: 45)
files("Applications/Studio.app/Contents/Frameworks/Engine#.dylib", 8, megabytes: 20...80, days: 45...46)
file("Applications/Notebook.app/Contents/MacOS/Notebook", megabytes: 140, days: 410)

file("Developer/Virtual Machines/Linux.utm/Data/disk.qcow2", megabytes: 2300, days: 12)
file("Developer/Models/assistant-7b.gguf", megabytes: 1450, days: 200)
files("Developer/Website/node_modules/package-#/index.js", 1600, megabytes: 0.01...0.25, days: 450...460)
files("Developer/Website/public/hero-#.webp", 24, megabytes: 1...5, days: 440...470)
files("Developer/Weather/Sources/File#.swift", 60, megabytes: 0.005...0.06, days: 1...90)
files("Developer/Weather/.build/debug/Module#.o", 90, megabytes: 1...9, days: 1...6)
file("Developer/Weather/.build/index.db", megabytes: 240, days: 1)

file("Downloads/Installer.dmg", megabytes: 860, days: 640)
file("Downloads/Dataset.csv", megabytes: 330, days: 250)
file("Downloads/Old Phone Backup.tar", megabytes: 690, days: 2000)
files("Downloads/Receipt #.pdf", 20, megabytes: 0.1...1, days: 10...700)
file("Downloads/Notes without extension", megabytes: 95, days: 1300)

// A copy that Finder makes shares its data with the original until one of them changes.
let copies = URL(fileURLWithPath: demo + " Copies", isDirectory: true)
try? FileManager.default.removeItem(at: copies)
for folder in ["Films", "Backup"] {
    try! FileManager.default.createDirectory(at: copies.appending(path: folder), withIntermediateDirectories: true)
}
for (name, megabytes) in [("Premiere.mov", 60), ("Trailer.mov", 20)] {
    try! Data(repeating: 1, count: megabytes * 1_000_000).write(to: copies.appending(path: "Films/\(name)"))
}
try! FileManager.default.copyItem(
    at: copies.appending(path: "Films/Premiere.mov"), to: copies.appending(path: "Backup/Premiere.mov"))
// This starts like a saved scan, but there's nothing more.
try! Data([0x89] + "MacInv".utf8 + [1, 200, 0, 0, 0]).write(to: copies.appending(path: "Damaged.inventory"))

root = demo + " Locked"
let locked = root + "/Letters"
try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
try? FileManager.default.removeItem(atPath: root)
files("Letters/Letter #.pdf", 5, megabytes: 1...4, days: 10...900)
files("Photos/IMG_#.heic", 20, megabytes: 2...5, days: 10...900)
try! FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)

// A home folder with things in well-known places that someone can do without, and some that look similar.
root = demo + " Home"
try? FileManager.default.removeItem(atPath: root)

func text(_ path: String, _ text: String, days: Double) {
    file(path, megabytes: 0, days: days)
    let path = "\(root)/\(path)"
    try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
    try! FileManager.default.setAttributes([.modificationDate: Date.now - days * 24 * 60 * 60], ofItemAtPath: path)
}

func propertyList(_ path: String, _ contents: [String: String], days: Double) {
    let data = try! PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0)
    text(path, String(decoding: data, as: UTF8.self), days: days)
}

let builds = "Library/Developer/Xcode/DerivedData"
files("\(builds)/Weather-abcdefghijklmnopqrstuvwxyzab/Build/Module#.o", 40, megabytes: 2...20, days: 2...9)
files("\(builds)/Chess-bcdefghijklmnopqrstuvwxyzabc/Build/Module#.o", 20, megabytes: 2...9, days: 150...160)
files("Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 26.1 (23B85)/Symbols/Part #", 8, megabytes: 40...90, days: 60...61)
let simulator = "Library/Developer/CoreSimulator/Devices/0A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9"
propertyList(
    "\(simulator)/device.plist",
    ["name": "iPhone 17 Pro", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-26-1"], days: 200)
files("\(simulator)/data/Library/Part #", 6, megabytes: 30...60, days: 200...210)

files("Library/Caches/Homebrew/downloads/Package #.tar.gz", 9, megabytes: 5...20, days: 20...300)
files("Library/Caches/com.apple.Maps/Tiles/#", 30, megabytes: 1...4, days: 1...40)
files("Library/Caches/Player/Covers/#.jpg", 50, megabytes: 0.2...1, days: 1...90)
files("Library/Caches/JetBrains/IDE/LocalHistory/#", 3, megabytes: 10...20, days: 5...9)
files(".npm/_cacache/content-v2/#", 60, megabytes: 0.5...2, days: 30...500)

files("Code/Website/node_modules/package-#/index.js", 200, megabytes: 0.05...0.9, days: 300...310)
text("Code/Website/package.json", "{}", days: 250)
files("Code/Weather/node_modules/package-#/index.js", 90, megabytes: 0.05...0.9, days: 300...310)
text("Code/Weather/package.json", "{}", days: 2)

let backup = "Library/Application Support/MobileSync/Backup/00008140-001C2D3E4F5A6B7C"
propertyList("\(backup)/Info.plist", ["Device Name": "Anna’s iPhone", "Product Name": "iPhone 14"], days: 400)
files("\(backup)/0#/part", 20, megabytes: 10...30, days: 400...401)
file("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", megabytes: 350, days: 1)
file(".Trash/Old Film.mov", megabytes: 120, days: 30)
files("Movies/Clip #.mov", 8, megabytes: 30...90, days: 10...900)
files("Documents/Letter #.pdf", 30, megabytes: 0.5...4, days: 10...900)
