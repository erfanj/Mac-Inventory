// Temporary. What can an app without any special permission do with things in the Trash?
import AppKit

let home = NSHomeDirectory()
var lines = ["macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
func outcome(_ worked: Bool) -> String { let error = errno; return worked ? "works" : "FAILS: \(String(cString: strerror(error)))" }
func look(_ path: String) -> String { var info = stat(); return outcome(lstat(path, &info) == 0) }
func list(_ path: String) -> String {
    guard let folder = opendir(path) else { return outcome(false) }
    defer { closedir(folder) }
    errno = 0
    return outcome(readdir(folder) != nil)
}

// 1. Is macOS's protection in force for this app?
for name in [".Trash", "Library/Safari", "Library/Mail", "Library/Messages", "Library/Application Support/com.apple.TCC", "Library/Cookies"] {
    lines.append("~/\(name): list \(list(home + "/" + name)), look at \(look(home + "/" + name))")
}
lines.append("listed by someone else's file: look at \(look(home + "/.Trash/Someone else's.txt"))")

// 2. To the Trash and back, like the app does it.
@MainActor func roundTrip(_ folder: String) async {
    let file = URL(filePath: folder + "/Probe \(UUID().uuidString.prefix(6)).txt")
    do {
        try Data(repeating: 1, count: 5000).write(to: file)
        var before = stat(), after = stat()
        lstat(file.path, &before)
        let moved = try await NSWorkspace.shared.recycle([file])
        guard let trashed = moved.values.first else { lines.append("no new place"); return }
        let status = lstat(trashed.path, &after)
        lines.append("\(folder) -> \(trashed.deletingLastPathComponent().path): look \(outcome(status == 0)), same number: \(before.st_ino == after.st_ino)")
        do {
            try FileManager.default.moveItem(at: trashed, to: file)
            lines.append("  put back: works, there: \(FileManager.default.fileExists(atPath: file.path))")
            try FileManager.default.removeItem(at: file)
        } catch { lines.append("  put back: FAILS: \(error)") }
    } catch { lines.append("\(folder): FAILS: \(error)") }
}

// 3. The same with a file that another program has put there.
func others() {
    let path = home + "/.Trash/Someone else's.txt"
    lines.append("someone else's file: move out \(outcome(rename(path, home + "/Someone else's.txt") == 0))")
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    await roundTrip(home)
    await roundTrip("/Users/Shared")
    if CommandLine.arguments.count > 1 { await roundTrip(CommandLine.arguments[1]) }
    others()
    try? (lines.joined(separator: "\n") + "\n").write(toFile: "/Users/Shared/probe.txt", atomically: true, encoding: .utf8)
    app.terminate(nil)
}
app.run()
