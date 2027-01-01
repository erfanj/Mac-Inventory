#if DEBUG
import AppKit
import InventoryCore
import Synchronization

/// Uses the app by itself, and makes sure that it always answers and shows what's really there. Only debug versions have
/// this. It needs neither Xcode nor any permission, so it runs on every version of macOS:
///
///     "Mac Inventory.app/Contents/MacOS/Mac Inventory" --self-test monkey --seconds 60
///
/// The tests are `lists`, `monkey` and `disk`.
@MainActor
struct SelfTest {
    let browser: Browser

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static var isWanted: Bool { value(of: "--self-test") != nil }

    private static func value(of argument: String) -> String? {
        let arguments = CommandLine.arguments
        guard let position = arguments.firstIndex(of: argument), position + 1 < arguments.count else { return nil }
        return arguments[position + 1]
    }

    /// Where the tests put their files.
    private let folder = URL.temporaryDirectory.appending(
        path: "Mac Inventory Self-Test \(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)

    func run() async {
        Watchdog.start()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            switch Self.value(of: "--self-test") {
            case "lists": try await testLists()
            case "monkey": try await testEverything()
            case "disk": try await testWholeDisk()
            case let name: throw Failure("There’s no test called “\(name ?? "")”.")
            }
            try? FileManager.default.removeItem(at: folder)
            Self.end(0, "passed")
        } catch {
            Self.end(1, "failed: \(error)")
        }
    }

    nonisolated private static func end(_ status: Int32, _ message: String) -> Never {
        for (activity, seconds) in Watchdog.longestPauses.prefix(12) {
            print(String(format: "  %5.0f ms  %@", seconds * 1000, activity))
        }
        print(message)
        fflush(stdout)
        exit(status)
    }

    private var window: NSWindow {
        get throws {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else {
                throw Failure("There’s no window.")
            }
            return window
        }
    }

    static func wait(_ what: String, for limit: Duration = .seconds(30), until isDone: () -> Bool) async throws {
        let end = ContinuousClock.now + limit
        while !isDone() {
            guard ContinuousClock.now < end else { throw Failure("Waited in vain for \(what).") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Lists

    /// The app once froze when a list in the inspector was almost exactly as high as the part that can be seen.
    private func testLists() async throws {
        let scanned = folder.appending(path: "Scanned", directoryHint: .isDirectory)
        let names = [
            "Film.mov", "Things.zip", "Picture.jpg", "Song.mp3", "Table.sqlite", "Library.dylib", "Letter.pdf", "Code.swift",
            "Something else",
        ]
        for (index, name) in names.enumerated() {
            try makeFile(scanned.appending(path: "Things/\(name)"), megabytes: 2 + index, age: Double(index * 200))
        }
        browser.open(scanned)
        try await Self.wait("the scan") { browser.canSave && !browser.isScanning && browser.legend != nil }
        let file = folder.appending(path: "Earlier.inventory")
        try SavedScan(tree: browser.tree!, details: .init(name: "Scanned", date: .now - 3600)).write(to: file)
        for number in 1...6 { try makeFile(scanned.appending(path: "New/\(number).mov"), megabytes: 1, age: 0) }
        browser.rescan()
        try await Self.wait("another scan") { !browser.isScanning && browser.legend != nil }

        let window = try window
        NSApp.activate()
        let environment = ProcessInfo.processInfo.environment
        let (from, to) = (Int(environment["FROM"] ?? "") ?? 660, Int(environment["TO"] ?? "") ?? 680)
        for (place, x, top) in [("note", 690.0, 65.0), ("map", 500, 300), ("list", 890, 200), ("list end", 890, 600)] {
            for height in from...to {
                window.setContentSize(NSSize(width: 1024, height: height))
                let activity = "at height \(height), with the pointer over the \(place)"
                Watchdog.note("compare \(activity)")
                movePointer(to: CGPoint(x: x, y: Double(height) - top), in: window)
                browser.compare(with: file)
                try await Self.wait("the changes") { if case .changes? = browser.legend { true } else { false } }
                try await Task.sleep(for: .milliseconds(100))
                movePointer(to: CGPoint(x: x + 1, y: Double(height) - top), in: window)
                try await Task.sleep(for: .milliseconds(50))
                Watchdog.note("stop comparing \(activity)")
                browser.stopComparing()
                try await Self.wait("the kinds") { if case .kinds? = browser.legend { true } else { false } }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Some things only happen while the pointer is over the window.
    private func movePointer(to point: CGPoint, in window: NSWindow) {
        let place = window.convertPoint(toScreen: point)
        CGWarpMouseCursorPosition(CGPoint(x: place.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - place.y))
        let event = NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
        if let event { NSApp.postEvent(event, atStart: false) }
    }

    private func makeFile(_ url: URL, megabytes: Int, age: Double) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: megabytes * 1_000_000).write(to: url)
        let date = Date.now - age * 24 * 60 * 60
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
    }

    // MARK: Random use

    private var seconds: Int { Self.value(of: "--seconds").flatMap { Int($0) } ?? 30 }
    private var seed: UInt64 {
        Self.value(of: "--seed").flatMap { UInt64($0) } ?? UInt64(Date.now.timeIntervalSince1970)
    }

    private func testEverything() async throws {
        let scanned = folder.appending(path: "Monkey", directoryHint: .isDirectory)
        let (start, seed) = (ContinuousClock.now, seed)
        // Each round starts anew, and ends with a look at whether everything is right.
        for round in 0... {
            guard ContinuousClock.now - start < .seconds(seconds) else { break }
            print("round \(round), seed \(seed + UInt64(round))")
            fflush(stdout)
            try? FileManager.default.removeItem(at: scanned)
            try FileManager.default.createDirectory(at: scanned, withIntermediateDirectories: true)
            let monkey = Monkey(browser: browser, window: try window, folder: scanned, seed: seed + UInt64(round))
            try monkey.makeFiles(300)
            browser.open(scanned)
            try await Self.wait("the first scan") { browser.canSave && !browser.isScanning }
            try await monkey.run(for: .seconds(8))
            try await monkey.finish()
            print("  \(monkey.steps) steps")
        }
    }

    /// The more files there are, the longer everything takes.
    private func testWholeDisk() async throws {
        browser.open(URL(filePath: "/"))
        try await Self.wait("the scan", for: .seconds(300)) { browser.canSave && !browser.isScanning }
        print("\(browser.tree?.nodes.count ?? 0) items in \(browser.scanDuration ?? .zero)")
        let monkey = Monkey(browser: browser, window: try window, folder: nil, seed: seed)
        try await monkey.run(for: .seconds(seconds), pauses: [20, 100, 300, 600])
        print("  \(monkey.steps) steps")
        try await monkey.finish()
    }
}

/// Ends the app if it doesn't answer any more, and says what it was doing. Also knows when it took longest to answer.
enum Watchdog {
    private struct State {
        var activity = "start"
        var pauses: [String: TimeInterval] = [:]
    }

    private static let state = Mutex(State())
    private static let limit: TimeInterval = 10

    static var longestPauses: [(activity: String, seconds: TimeInterval)] {
        state.withLock(\.pauses).sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    /// What the app is about to do.
    static func note(_ activity: String) { state.withLock { $0.activity = activity } }

    static func start() {
        let thread = Thread {
            while true {
                let (answer, start) = (DispatchSemaphore(value: 0), Date.now)
                DispatchQueue.main.async { answer.signal() }
                // If it's about to do something else by the time it answers, that's not what took so long.
                if answer.wait(timeout: .now() + 0.02) == .timedOut {
                    let activity = state.withLock(\.activity)
                    if answer.wait(timeout: .now() + limit) == .timedOut { report(activity) }
                    let pause = Date.now.timeIntervalSince(start)
                    state.withLock { $0.pauses[activity] = max($0.pauses[activity] ?? 0, pause) }
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private static func report(_ activity: String) -> Never {
        print("failed: The app hasn’t answered for \(Int(limit)) seconds: \(activity)")
        fflush(stdout)
        let sample = Process()
        sample.executableURL = URL(filePath: "/usr/bin/sample")
        sample.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "1", "-file", "/dev/stdout"]
        try? sample.run()
        sample.waitUntilExit()
        exit(2)
    }
}
#endif
