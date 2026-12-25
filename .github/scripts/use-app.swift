// Starts the app the way people do and takes a picture of the screen after each step.
import AppKit

let app = URL(filePath: CommandLine.arguments[1])
let folder = URL(filePath: CommandLine.arguments[2], directoryHint: .isDirectory)
let output = CommandLine.arguments[3]

func picture(_ name: String, after seconds: Double = 3) {
    RunLoop.current.run(until: .now + seconds)
    let capture = Process()
    capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "\(output)/\(name).png"]
    try? capture.run()
    capture.waitUntilExit()
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    let windows = (all as? [[String: Any]] ?? []).filter { $0[kCGWindowLayer as String] as? Int == 0 }
    let names = windows.map { "\($0[kCGWindowOwnerName as String] ?? "?"): \($0[kCGWindowName as String] ?? "?")" }
    print("\(name) → \(names)")
}

func open(_ folders: URL...) {
    let configuration = NSWorkspace.OpenConfiguration()
    if folders.isEmpty {
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    } else {
        NSWorkspace.shared.open(folders, withApplicationAt: app, configuration: configuration)
    }
}

var running: NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.erfanj.MacInventory").first
}

open()
picture("1 started", after: 5)
running?.terminate()
picture("2 quit", after: 2)
open()
picture("3 started again")
running?.forceTerminate()
RunLoop.current.run(until: .now + 1)
open()
picture("4 started after a crash")
open(folder)
picture("5 folder opened")
open(folder.appending(path: "Movies", directoryHint: .isDirectory))
picture("6 another folder opened")
NSUpdateDynamicServices()
RunLoop.current.run(until: .now + 3)
let pasteboard = NSPasteboard.withUniqueName()
pasteboard.writeObjects([folder.appending(path: "Pictures", directoryHint: .isDirectory) as NSURL])
print("service", NSPerformService("Scan with Mac Inventory", pasteboard))
picture("7 command from Finder used")
running?.terminate()
RunLoop.current.run(until: .now + 1)
