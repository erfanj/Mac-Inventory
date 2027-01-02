#if DEBUG
import AppKit
import InventoryCore
import Synchronization

/// Uses the app by itself, and makes sure that it always answers and shows what's really there. Only debug versions have
/// this. It needs neither Xcode nor any permission, so it runs on every version of macOS:
///
///     "Mac Inventory.app/Contents/MacOS/Mac Inventory" --self-test monkey --seconds 60
///
/// Some things only happen in an active window. To get one, open the app, and let it write into a file:
///
///     open -n -W "Mac Inventory.app" --args --self-test lists --output ~/Desktop/lists.txt
///
/// The tests are `lists`, `crowd`, `trash`, `windows`, `leave`, `return`, `quit`, `access`, `monkey`, `disk`, `pictures`
/// and `start`. `Scripts/self-test.sh` runs most of them.
@MainActor
struct SelfTest {
    let browser: Browser

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// What's in the window that was opened last.
    private static weak var newestBrowser: Browser?
    private static var hasStarted = false

    /// Starts the test that the app was opened for, if there is one. It goes on if its window is closed.
    static func start(with browser: Browser) -> Bool {
        guard value(of: "--self-test") != nil else { return false }
        newestBrowser = browser
        guard !hasStarted else { return false }
        hasStarted = true
        Task { await SelfTest(browser: browser).run() }
        return true
    }

    static func value(of argument: String) -> String? {
        let arguments = CommandLine.arguments
        guard let position = arguments.firstIndex(of: argument), position + 1 < arguments.count else { return nil }
        return arguments[position + 1]
    }

    /// Where the tests put their files. With `--folder`, that can be on another disk or on a server.
    let folder = (Self.value(of: "--folder").map { URL(filePath: $0) } ?? .temporaryDirectory).appending(
        path: "Mac Inventory Self-Test \(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)

    func run() async {
        if let file = Self.value(of: "--output") {
            try? Data().write(to: URL(filePath: file))
            // Like this, neither of them overwrites what the other one has written.
            for stream in [stdout, stderr] { freopen(file, "a", stream) }
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        NSApp.activate()
        for _ in 0..<100 where !NSApp.isActive { try? await Task.sleep(for: .milliseconds(20)) }
        print("  The window is \(NSApp.isActive ? "active" : "in the background").")
        Watchdog.start(limit: Self.value(of: "--limit").flatMap { TimeInterval($0) } ?? 10)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            switch Self.value(of: "--self-test") {
            case "lists": try await testLists()
            case "crowd": try await testCrowd()
            case "trash": try await testTrash()
            case "windows": try await testWindows()
            case "leave": try await leaveWindows()
            case "return": try await returnToWindow()
            case "quit": try await testQuitting()
            case "access": try await testAccess()
            case "monkey": try await testEverything()
            case "disk": try await testWholeDisk()
            case "pictures": try await takePictures()
            case "start": try await testStart()
            case let name: throw Failure("There’s no test called “\(name ?? "")”.")
            }
            try? FileManager.default.removeItem(at: folder)
            Self.end(0, "passed")
        } catch {
            Self.end(1, "failed: \(error)")
        }
    }

    nonisolated static func end(_ status: Int32, _ message: String) -> Never {
        print("  The longest pauses:")
        for (activity, seconds) in Watchdog.longestPauses.prefix(12) {
            print("  \(Int(seconds * 1000)) ms: \(activity)")
        }
        print(message)
        fflush(stdout)
        exit(status)
    }

    var window: NSWindow {
        get throws {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else {
                throw Failure("There’s no window.")
            }
            return window
        }
    }

    /// How many rows the list of files has, and how far down it was scrolled.
    var list: (rows: Int, position: CGFloat) {
        get throws {
            guard let outline = Monkey.fileList(in: try window) else { throw Failure("There’s no list.") }
            return (outline.numberOfRows, outline.enclosingScrollView?.contentView.bounds.minY ?? 0)
        }
    }

    /// How much memory the app needs, the way Activity Monitor counts it.
    static var memory: String {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { usage in
            usage.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? "\(usage.ri_phys_footprint / 1_000_000) MB" : "unknown"
    }

    static func wait(_ what: String, for limit: Duration = .seconds(30), until isDone: () -> Bool) async throws {
        let end = ContinuousClock.now + limit
        while !isDone() {
            guard ContinuousClock.now < end else { throw Failure("Waited in vain for \(what).") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Does something during an event, like a person with a key or a click. Undo steps end together with the event in which
    /// they were made. Without any events, everything would be one step.
    static func duringEvent(_ action: @escaping () throws -> Void) async throws {
        var result: Result<Void, any Error>?
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .applicationDefined) { event in
            if result == nil { result = Result(catching: action) }
            return event
        }
        postEvent()
        try await wait("the event") { result != nil }
        if let monitor { NSEvent.removeMonitor(monitor) }
        try result?.get()
    }

    /// Brings the app to the front, as if someone had clicked on its icon. An app can't do that by itself.
    static func comeBack() async throws {
        let command = Process()
        command.executableURL = URL(filePath: "/usr/bin/open")
        command.arguments = ["-a", Bundle.main.bundlePath]
        try command.run()
        try await wait("the app to come back") { NSApp.isActive }
    }

    @discardableResult
    static func openNewWindow() async throws -> Browser {
        let last = newestBrowser
        for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            let item = menu.items.firstIndex { $0.keyEquivalent == "n" }
            if let item { menu.performActionForItem(at: item) }
        }
        try await wait("a new window") { newestBrowser != nil && newestBrowser !== last }
        guard let newestBrowser else { throw Failure("The new window is gone already.") }
        return newestBrowser
    }

    /// Answers a question, either in a sheet or in a window of its own.
    static func answer(_ title: String) async throws {
        var question: NSWindow? { NSApp.modalWindow ?? NSApp.windows.lazy.compactMap(\.attachedSheet).first }
        try await wait("the question") { question != nil }
        try await Task.sleep(for: .milliseconds(500))
        let panel = question
        guard let button = Monkey.view(NSButton.self, in: panel?.contentView, where: { $0.title == title }) else {
            throw Failure("There’s no button “\(title)”.")
        }
        button.performClick(nil)
        postEvent()
        try await wait("the question to go away") { question == nil || question !== panel }
    }

    /// Some things only go on when there's an event.
    static func postEvent() {
        let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            subtype: 0, data1: 0, data2: 0)
        if let event { NSApp.postEvent(event, atStart: false) }
    }

    /// Some things only happen while the pointer is over the window.
    static func movePointer(to point: CGPoint, in window: NSWindow) {
        let place = window.convertPoint(toScreen: point)
        // The system counts from the top of the first screen.
        CGWarpMouseCursorPosition(CGPoint(x: place.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - place.y))
        let event = NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
        if let event { NSApp.postEvent(event, atStart: false) }
    }

    static func click(_ point: CGPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            if let event { NSApp.postEvent(event, atStart: false) }
        }
    }

    // MARK: Disks

    /// A server that doesn't answer any more shouldn't keep people from looking at their other disks. This needs one.
    private func testStart() async throws {
        let volumes = Inquiry { (place: URL) in Volume(url: place) }
        let places = Volume.visibleMountPoints()
        volumes.ask(about: places)
        try await Self.wait("the startup disk", for: .seconds(5)) { volumes.answers.contains(where: \.isStartupVolume) }
        try await Task.sleep(for: .seconds(2))
        print("  \(places.count) disks, \(volumes.answers.count) of them answer")
        for _ in 0..<50 {
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            try await Task.sleep(for: .milliseconds(20))
        }
        Watchdog.note("scan the startup disk")
        browser.open(URL(filePath: "/"))
        try await Self.wait("the scan", for: .seconds(300)) { browser.canSave && !browser.isScanning }
        try await Self.wait("the numbers") { browser.legend != nil && !browser.largestFiles.isEmpty }
        print("  \(browser.tree?.nodes.count ?? 0) items in \(browser.scanDuration ?? .zero)")
    }

    // MARK: Random use

    var seconds: Int { Self.value(of: "--seconds").flatMap { Int($0) } ?? 30 }
    var seed: UInt64 {
        Self.value(of: "--seed").flatMap { UInt64($0) } ?? UInt64(Date.now.timeIntervalSince1970)
    }

    private func testEverything() async throws {
        let scanned = folder.appending(path: "Monkey", directoryHint: .isDirectory)
        let (start, seed) = (ContinuousClock.now, seed)
        // Each round starts anew, and ends with a look at whether everything is right.
        for round in 0... {
            guard ContinuousClock.now - start < .seconds(seconds) else { break }
            print("round \(round), seed \(seed + UInt64(round))")
            try? FileManager.default.removeItem(at: scanned)
            try FileManager.default.createDirectory(at: scanned, withIntermediateDirectories: true)
            let monkey = Monkey(browser: browser, window: try window, folder: scanned, seed: seed + UInt64(round))
            try monkey.makeFiles(300)
            browser.open(scanned)
            try await Self.wait("the first scan") { browser.canSave && !browser.isScanning }
            try await monkey.run(for: .seconds(8))
            try await monkey.finish()
            print("  \(monkey.steps) steps, memory: \(Self.memory)")
        }
    }

    /// The more files there are, the longer everything takes.
    private func testWholeDisk() async throws {
        browser.open(URL(filePath: "/"))
        try await Self.wait("the scan", for: .seconds(300)) { browser.canSave && !browser.isScanning }
        print("\(browser.tree?.nodes.count ?? 0) items in \(browser.scanDuration ?? .zero)")
        try await rest()
        try await useRandomly()
        for _ in 0..<3 {
            browser.close()
            try await Task.sleep(for: .seconds(1))
            print("  memory without the scan: \(Self.memory)")
            browser.open(URL(filePath: "/"))
            try await Self.wait("another scan", for: .seconds(300)) { browser.canSave && !browser.isScanning }
            try await Self.wait("the numbers", for: .seconds(60)) { browser.legend != nil && browser.suggestions != nil }
            print("  memory with it: \(Self.memory)")
        }
        try await closeWindow()
    }

    /// An app that keeps the processor busy while nobody uses it empties the battery.
    func rest() async throws {
        Watchdog.note("rest")
        try await Self.wait("the numbers", for: .seconds(60)) { browser.legend != nil && browser.suggestions != nil }
        try await Task.sleep(for: .seconds(3))
        let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        try await Task.sleep(for: .seconds(5))
        let busy = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 5_000_000_000
        print("  busy for \((busy * 100).formatted(.number.precision(.fractionLength(1)))) % of the time at rest")
        // Some of that is this test, which keeps asking whether the app still answers.
        guard busy < 0.1 else { throw Failure("The app never rests.") }
    }

    /// Nothing in here keeps the window afterwards.
    private func useRandomly() async throws {
        let monkey = Monkey(browser: browser, window: try window, folder: nil, seed: seed)
        try await monkey.run(for: .seconds(seconds), pauses: [20, 100, 300, 600])
        print("  \(monkey.steps) steps, memory: \(Self.memory)")
        try await monkey.finish()
    }

    /// Whatever was in a window has to go away together with it, also if nobody opens another one.
    private func closeWindow() async throws {
        Watchdog.note("close the window")
        func find() throws -> (window: () -> NSWindow?, map: () -> TreemapNSView?) {
            let window = try window
            let map = Monkey.view(TreemapNSView.self, in: window.contentView)
            return ({ [weak window] in window }, { [weak map] in map })
        }
        // Nothing in here may keep them.
        let (closed, map) = try find()
        let memory = Self.memory
        closed()?.performClose(nil)
        try await Self.wait("the window to close") { closed()?.isVisible != true }
        // macOS 26 keeps it until something else happens.
        Self.postEvent()
        try await Self.wait("the end of the window", for: .seconds(10)) { closed() == nil && map() == nil }
        print("  memory before the window was closed: \(memory), and after that: \(Self.memory)")
    }
}

/// Ends the app if it doesn't answer any more, and says what it was doing. Also knows when it took longest to answer, and
/// writes down what it does when it takes much too long.
enum Watchdog {
    private struct State {
        var activity = "start"
        var pauses: [String: TimeInterval] = [:]
    }

    private static let state = Mutex(State())

    static var longestPauses: [(activity: String, seconds: TimeInterval)] {
        state.withLock(\.pauses).sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    /// What the app is about to do.
    static func note(_ activity: String) { state.withLock { $0.activity = activity } }

    /// - Parameter limit: How many seconds the app may take to answer.
    static func start(limit: TimeInterval) {
        let thread = Thread {
            while true {
                let (answer, start) = (DispatchSemaphore(value: 0), Date.now)
                DispatchQueue.main.async { answer.signal() }
                // If it's about to do something else by the time it answers, that's not what took so long.
                if answer.wait(timeout: .now() + 0.02) == .timedOut {
                    let activity = state.withLock(\.activity)
                    if answer.wait(timeout: .now() + 2) == .timedOut {
                        print("  The app needs more than 2 seconds: \(activity)")
                        writeSample()
                        if answer.wait(timeout: .now() + limit) == .timedOut {
                            print("failed: The app hasn’t answered for \(Int(limit)) seconds: \(activity)")
                            writeSample()
                            exit(2)
                        }
                    }
                    let pause = Date.now.timeIntervalSince(start)
                    state.withLock { $0.pauses[activity] = max($0.pauses[activity] ?? 0, pause) }
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Writes down what each thread of the app is doing.
    private static func writeSample() {
        fflush(stdout)
        let sample = Process()
        sample.executableURL = URL(filePath: "/usr/bin/sample")
        sample.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "1", "-file", "/dev/stdout"]
        try? sample.run()
        sample.waitUntilExit()
    }
}
#endif
