// Moves each argument to the Trash like the app does, and prints what macOS says.
import AppKit
let urls = CommandLine.arguments.dropFirst().map { URL(filePath: $0) }
for url in urls {
    var isDone = false
    let start = Date.now
    NSWorkspace.shared.recycle([url]) { places, error in
        let code = (error as NSError?).map { "\($0.domain) \($0.code): \($0.localizedDescription)" } ?? "no error"
        print("\(url.path): \(places.values.map(\.path)), \(code)")
        isDone = true
    }
    while !isDone, Date.now.timeIntervalSince(start) < 20 { RunLoop.main.run(until: .now + 0.05) }
    if !isDone { print("\(url.path): no answer after 20 seconds") }
}
