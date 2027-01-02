#if DEBUG
import AppKit
import InventoryCore

/// Temporary. What keeps the memory of a large scan after it was closed?
extension SelfTest {
    func testClosing() async throws {
        let results = URL(filePath: Self.value(of: "--output") ?? "").deletingLastPathComponent()
        func examine(_ name: String) async throws {
            let file = results.appending(path: "\(name).txt")
            try Data().write(to: file)
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/sudo")
            process.arguments = ["-n", "/usr/bin/vmmap", "-summary", "\(getpid())"]
            process.standardOutput = try FileHandle(forWritingTo: file)
            process.standardError = process.standardOutput
            try process.run()
            try await Self.wait("vmmap", for: .seconds(60)) { !process.isRunning }
        }
        func scan() async throws {
            browser.open(URL(filePath: "/"))
            try await Self.wait("the scan", for: .seconds(300)) { browser.canSave && !browser.isScanning }
            try await Self.wait("the numbers", for: .seconds(60)) { browser.legend != nil && browser.suggestions != nil }
            try await Task.sleep(for: .seconds(1))
            print("  \(browser.tree?.nodes.count ?? 0) items: \(Self.memory)")
        }
        func step(_ name: String, _ action: () throws -> Void) async throws {
            try action()
            try await Task.sleep(for: .seconds(1))
            print("  \(name): \(Self.memory)")
        }
        print("  at the start: \(Self.memory)")
        for round in 1...2 {
            try await scan()
            if round == 1 { try await examine("1 with the scan") }
            try await step("closed") { browser.close() }
            try await step("after an event") { Self.postEvent() }
            if round == 1 { try await examine("2 after closing it") }
            try await step("after asking for the memory") { malloc_zone_pressure_relief(nil, 0) }
            if round == 1 { try await examine("3 after asking for the memory") }
        }
        try await scan()
        try await step("closed the window") { try window.performClose(nil) }
        try await step("after an event") { Self.postEvent() }
        try await step("after asking for the memory") { malloc_zone_pressure_relief(nil, 0) }
    }
}
#endif
