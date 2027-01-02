#if DEBUG
import AppKit
import InventoryCore

/// People don't only throw things away with this app. They also use Finder.
extension SelfTest {
    /// Throws files away, puts them back and deletes them, with the app and behind its back. The window has to follow.
    func testTrash() async throws {
        let home = URL(filePath: ScanSettings.homeFolder, directoryHint: .isDirectory)
        // No other file in the Trash has one of these names, so they keep them there.
        let id = ProcessInfo.processInfo.processIdentifier
        let (place, trash) = (home.appending(path: "Self-Test \(id)"), home.appending(path: ".Trash"))
        let (one, two, three) = ("one \(id)", "two \(id)", "three \(id)")
        let files = [one, two, three]
        let many = place.appending(path: "many")
        try FileManager.default.createDirectory(at: many, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: place)
            for name in files { try? FileManager.default.removeItem(at: trash.appending(path: name)) }
        }
        for name in files { try Data(repeating: 1, count: 300_000).write(to: place.appending(path: name)) }
        for number in 1...80 { try Data(repeating: 1, count: 5000 * number).write(to: many.appending(path: "\(number)")) }

        Watchdog.note("scan")
        browser.open(home)
        try await Self.wait("the scan", for: .seconds(300)) { browser.canSave && !browser.isScanning }
        print("  \(browser.tree?.nodes.count ?? 0) items in \(browser.scanDuration ?? .zero)")

        func isListed(_ name: String, in folder: URL) -> Bool {
            browser.tree?.node(atPath: folder.appending(path: name).path(percentEncoded: false)) != nil
        }
        func isOnDisk(_ name: String, in folder: URL) -> Bool {
            FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false))
        }
        func whereabouts(of name: String) -> String {
            let places = [
                ("on the disk", isOnDisk(name, in: place)), ("in the Trash", isOnDisk(name, in: trash)),
                ("listed", isListed(name, in: place)), ("listed in the Trash", isListed(name, in: trash)),
            ]
            return "“\(name)” is " + places.filter(\.1).map(\.0).joined(separator: " and ")
        }
        // The folder with many files is open, and someone looks at the middle of it.
        browser.select(browser.tree?.node(atPath: many.appending(path: "40").filePath))
        try await Task.sleep(for: .seconds(1))
        browser.select(nil as NodeID?)
        try await Task.sleep(for: .milliseconds(200))
        guard try list.rows > 80, try list.position > 300 else { throw Failure("The list is at \(try list).") }

        /// Everything else has to be in the Trash, or gone.
        ///
        /// - Parameter before: How the list was before that. It has to stay where it is, with the same open folders.
        func expect(
            _ names: [String], gone: [String] = [], from before: (rows: Int, position: CGFloat)? = nil, _ moment: String
        ) async throws {
            do {
                try await Self.wait("the disk, \(moment)") {
                    files.allSatisfy { isOnDisk($0, in: place) == names.contains($0) }
                }
                try await Self.wait("the window, \(moment)") {
                    !browser.isScanning && files.allSatisfy { name in
                        isListed(name, in: place) == names.contains(name)
                            && isListed(name, in: trash) == (!names.contains(name) && !gone.contains(name))
                    }
                }
            } catch {
                throw Failure("\(error) \(files.map(whereabouts).joined(separator: ", "))")
            }
            guard browser.problem == nil else { throw Failure("\(moment): \(String(describing: browser.problem))") }
            if let before {
                try await Task.sleep(for: .milliseconds(200))
                let after = try list
                guard after.position == before.position, abs(after.rows - before.rows) <= files.count else {
                    throw Failure("\(moment): The list was at \(before), and now is at \(after).")
                }
            }
            print("  \(moment): right")
        }
        func item(_ name: String) throws -> NodeID {
            guard let id = browser.tree?.node(atPath: place.appending(path: name).filePath) else {
                throw Failure("“\(name)” isn’t there.")
            }
            return id
        }
        func throwAway(_ name: String) throws {
            let id = try item(name)
            browser.moveToTrash([id].compactMap { browser.tree?.scannedItem($0) }, treeRevision: browser.treeRevision)
        }
        /// Each key that someone presses is an event of its own.
        func act(_ action: @escaping () throws -> Void) async throws { try await Self.duringEvent(action) }

        Watchdog.note("use the app")
        try await expect(files, "after the scan")
        var before = try list
        try await act { try throwAway(one) }
        try await expect([two, three], from: before, "one is in the Trash")
        // Nobody has to wait until the last thing is in the Trash before they can take it back.
        try await act { try throwAway(two) }
        try await act { browser.undoManager?.undo() }
        try await expect([two, three], "undone in a hurry")
        try await act { browser.undoManager?.undo() }
        try await expect(files, "undone twice")
        try await act { browser.undoManager?.redo() }
        try await act { browser.undoManager?.redo() }
        try await expect([three], "redone twice")
        try await act { browser.undoManager?.undo() }
        try await expect([two, three], "undone again")

        // What isn't there can't be shown or thrown away, and there's nothing to undo then.
        try FileManager.default.removeItem(at: place.appending(path: three))
        try await act { browser.perform(.showInFinder, on: [try item(three)]) }
        try await Self.answer("Cancel")
        try await act { try throwAway(three) }
        try await Self.answer("Scan Again")
        try await expect([two], gone: [three], "after looking again")
        try await act { browser.undoManager?.undo() }
        try await Self.wait("the one before it") { isListed(one, in: place) && isOnDisk(one, in: place) }
        guard browser.undoManager?.canUndo == false else { throw Failure("There’s more to undo than what was done.") }
        try Data(repeating: 1, count: 300_000).write(to: place.appending(path: three))
        browser.rescan()
        try await expect(files, "after another scan")
        try await act { browser.undoManager?.redo() }
        try await expect([two, three], "redone after another scan")
        try await act { browser.undoManager?.undo() }
        try await expect(files, "undone after another scan")

        // Some things can't be thrown away without a password, or only after a question. Finder can ask.
        let locked = place.appending(path: three)
        _ = chflags(locked.path(percentEncoded: false), UInt32(UF_IMMUTABLE))
        try await act { try throwAway(three) }
        try await Self.wait("another explanation") { browser.problem != nil }
        _ = chflags(locked.path(percentEncoded: false), 0)
        guard browser.problem?.filesForFinder.map(\.lastPathComponent) == [three] else {
            throw Failure("\(String(describing: browser.problem))")
        }
        try await Self.answer("OK")
        try await expect(files, "with a locked file")

        Watchdog.note("use Finder")
        /// Does something while another app is in front.
        func behindItsBack(_ action: () throws -> Void) async throws {
            NSApp.hide(nil)
            try await Self.wait("the app to go away") { !NSApp.isActive }
            try action()
            try await Task.sleep(for: .milliseconds(200))
            try await Self.comeBack()
        }
        before = try list
        try await behindItsBack {
            for name in [one, two] {
                try FileManager.default.trashItem(at: place.appending(path: name), resultingItemURL: nil)
            }
        }
        try await expect([three], from: before, "thrown away in Finder")
        try await behindItsBack {
            try FileManager.default.moveItem(at: trash.appending(path: one), to: place.appending(path: one))
        }
        try await expect([one, three], from: before, "put back in Finder")
        try await behindItsBack { try FileManager.default.removeItem(at: trash.appending(path: two)) }
        try await expect([one, three], gone: [two], from: before, "deleted in Finder")
        // It's in the Trash already, so there's nothing to do, and nothing to explain.
        try FileManager.default.trashItem(at: place.appending(path: three), resultingItemURL: nil)
        try await act { try throwAway(three) }
        try await expect([one], gone: [two], from: before, "thrown away twice")
        browser.close()
    }
}
#endif
