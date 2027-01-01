#if DEBUG
import AppKit
import InventoryCore
import SwiftUI

/// Uses the app by itself, and makes sure that it always answers. Only the debug version has this. It needs neither Xcode
/// nor any permission, so it runs on every version of macOS:
///
///     "Mac Inventory.app/Contents/MacOS/Mac Inventory" --self-test comparing
@MainActor
struct SelfTest {
    let browser: Browser

    /// The name of the test that the app was started with.
    private static let name: String? = {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--self-test"), flag + 1 < arguments.count else { return nil }
        return arguments[flag + 1]
    }()
    static var isWanted: Bool { name != nil }

    private let folder = URL.temporaryDirectory.appending(
        path: "Mac Inventory Self-Test \(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)

    func run() async {
        Watchdog.start()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            switch Self.name {
            case "comparing": try await testComparing()
            case let name: throw Failure("There’s no test called “\(name ?? "")”.")
            }
            Self.end(0, "passed")
        } catch {
            Self.end(1, "failed: \(error)")
        }
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    nonisolated private static func end(_ status: Int32, _ message: String) -> Never {
        print(message)
        fflush(stdout)
        exit(status)
    }

    // MARK: Tests

    /// The list of changes used to be laid out again and again when a comparison ended.
    private func testComparing() async throws {
        let environment = ProcessInfo.processInfo.environment
        let (from, to) = (Int(environment["FROM"] ?? "") ?? 660, Int(environment["TO"] ?? "") ?? 690)
        let scanned = folder.appending(path: "Scanned", directoryHint: .isDirectory)
        let names = [
            "Film.mov", "Things.zip", "Picture.jpg", "Song.mp3", "Table.sqlite", "Library.dylib", "Letter.pdf", "Code.swift",
            "Something else",
        ]
        for (index, name) in names.enumerated() {
            try makeFile(scanned.appending(path: "Things/\(name)"), megabytes: 2 + index)
        }
        browser.open(scanned)
        try await wait("the scan") { browser.canSave && !browser.isScanning && browser.legend != nil }
        let file = folder.appending(path: "Before.inventory")
        let details = SavedScan.Details(name: "Scanned", date: Date.now - 3600)
        try SavedScan(tree: browser.tree!, details: details).write(to: file)
        try makeFile(scanned.appending(path: "New.mov"), megabytes: 2)
        browser.rescan()
        try await wait("another scan") { !browser.isScanning }
        print("scroll bars: \(NSScroller.preferredScrollerStyle == .legacy ? "always" : "only while scrolling")")

        for height in from...to {
            window?.setContentSize(NSSize(width: 1024, height: height))
            Watchdog.activity = "height \(height), comparing"
            browser.compare(with: file)
            try await wait("the comparison") { if case .changes? = browser.legend { true } else { false } }
            if height.isMultiple(of: 2) {
                browser.rescan()
                try await wait("another scan") { !browser.isScanning && browser.legend != nil }
            }
            try await Task.sleep(for: .milliseconds(200))
            let before = list
            Watchdog.activity = "height \(height), after comparing"
            browser.stopComparing()
            try await wait("the kinds") { if case .kinds? = browser.legend { true } else { false } }
            try await Task.sleep(for: .milliseconds(200))
            print("\(height): \(before) -> \(list)")
        }
    }

    private var window: NSWindow? { NSApp.windows.first { $0.isVisible && $0.canBecomeMain } }

    /// How high the list in the inspector is, and how much of it can be seen.
    private var list: String {
        func scrollViews(in view: NSView) -> [NSScrollView] {
            view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrollViews(in: $0) }
        }
        guard let window, let content = window.contentView else { return "no window" }
        let found = scrollViews(in: content).filter { view in
            let frame = view.convert(view.bounds, to: nil)
            return view.window != nil && frame.maxX > content.bounds.width - 2 && frame.minX > content.bounds.width / 2
        }
        return found.map { view in
            let bar = view.verticalScroller.map { $0.isHidden ? "hidden bar" : "bar" } ?? "no bar"
            return "\(view.documentView?.frame.height ?? 0) in \(view.contentView.bounds.height) of \(view.frame.height), \(bar)"
        }.joined(separator: " and ")
    }

    // MARK: Tools

    private func makeFile(_ url: URL, megabytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: megabytes * 1_000_000).write(to: url)
    }

    private func wait(_ what: String, until isDone: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(15)
        while !isDone() {
            guard ContinuousClock.now < end else { throw Failure("Waited in vain for \(what).") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// Ends the app if it doesn't answer any more, and says what it was doing.
private enum Watchdog {
    private static let limit: TimeInterval = 5
    nonisolated(unsafe) static var activity = ""

    static func start() {
        let thread = Thread {
            while true {
                let answer = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answer.signal() }
                if answer.wait(timeout: .now() + limit) == .timedOut { report() }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        thread.start()
    }

    private static func report() -> Never {
        print("failed: The app hasn’t answered for \(Int(limit)) seconds (\(activity)).")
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
