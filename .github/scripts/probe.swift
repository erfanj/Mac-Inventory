// Temporary. Moves two files to the Trash and back, first directly, and then with Finder's help.
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
let folder = URL(filePath: NSHomeDirectory() + "/Probe things", directoryHint: .isDirectory)
func outcome(_ worked: Bool) -> String { let error = errno; return worked ? "works" : "FAILS: \(error) \(String(cString: strerror(error)))" }

func askFinder(toMove trashed: URL, to original: URL) throws {
    let folder = original.deletingLastPathComponent()
    let event = NSAppleEventDescriptor(
        eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAEMove),
        targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder"),
        returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(NSAppleEventDescriptor(fileURL: trashed), forKeyword: AEKeyword(keyDirectObject))
    event.setParam(NSAppleEventDescriptor(fileURL: folder), forKeyword: AEKeyword(keyAEInsertHere))
    let reply = try event.sendEvent(options: .waitForReply, timeout: 60)
    print("    Finder's answer: \(reply)")
    let error = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0
    guard error == 0 else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(error)) }
    let moved = folder.appending(component: trashed.lastPathComponent)
    if moved.lastPathComponent != original.lastPathComponent { try FileManager.default.moveItem(at: moved, to: original) }
}

@MainActor func trip(_ name: String) async {
    let file = folder.appending(component: name)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? Data(repeating: 1, count: 5000).write(to: file)
    var before = stat(), after = stat()
    lstat(file.path, &before)
    print("  \(name)")
    let trashed: URL
    do {
        guard let url = try await NSWorkspace.shared.recycle([file]).values.first else { return print("    recycle: no new place") }
        trashed = url
        print("    recycle: works, to \(url.path)")
    } catch { return print("    recycle: FAILS: \(error)") }
    var info = stat()
    print("    look: \(outcome(lstat(trashed.path, &info) == 0))")
    do {
        try FileManager.default.moveItem(at: trashed, to: file)
        print("    move directly: works")
        return
    } catch { print("    move directly: FAILS: \((error as NSError).domain) \((error as NSError).code), underneath \(String(describing: (error as NSError).userInfo[NSUnderlyingErrorKey]))") }
    print("    rename: \(outcome(rename(trashed.path, file.path) == 0))")
    let result = await Task.detached { Result { try askFinder(toMove: trashed, to: file) } }.value
    lstat(file.path, &after)
    print("    move with Finder: \(result), there: \(FileManager.default.fileExists(atPath: file.path)), same number: \(before.st_ino == after.st_ino)")
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    print("  list the Trash: \(outcome(opendir(NSHomeDirectory() + "/.Trash") != nil))")
    await trip("Größe 1.txt")
    await trip("Twice.txt")
    app.terminate(nil)
}
app.run()
