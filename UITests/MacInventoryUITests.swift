import AppKit
import XCTest

/// Uses the app like a person would, on the folder that `Scripts/make-demo-folder.swift` makes.
///
/// Every test keeps screenshots, so that a look at the test report shows whether everything still looks right.
final class MacInventoryUITests: XCTestCase {
    private static let demoFolder =
        ProcessInfo.processInfo.environment["DEMO_FOLDER"] ?? "/Users/Shared/Mac Inventory Demo"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: Self.demoFolder),
            "Run this first: swift Scripts/make-demo-folder.swift \"\(Self.demoFolder)\"")
    }

    @MainActor
    private func launch(_ arguments: String..., leavesNothingOut: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        // Starts with the standard view options, whatever the last test has left behind.
        app.launchArguments = arguments + ["-viewOptions", "standard"]
        if leavesNothingOut { app.launchArguments += ["-leftOutFolders", "()"] }
        app.launch()
        return app
    }

    /// Starts the app with a scan of the demo folder and waits until that's done.
    @MainActor
    private func launchWithDemoFolder() -> XCUIApplication {
        let app = launch("--scan", Self.demoFolder)
        XCTAssertTrue(app.groups["map"].buttons["Holiday in Norway.mov"].waitForExistence(timeout: 10))
        // With the pointer on the map, the path at the bottom would be about what's there, and not about the selection.
        app.menuBars.firstMatch.hover()
        return app
    }

    /// Without an app, it's a picture of the whole screen.
    @MainActor
    private func keepScreenshot(of app: XCUIApplication? = nil, _ name: String) {
        Thread.sleep(forTimeInterval: 0.7)  // Lets animations finish.
        let attachment = XCTAttachment(screenshot: app?.windows.firstMatch.screenshot() ?? XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Red, green, blue and alpha of each pixel, from 0 to 255.
    @MainActor
    private func pixels(of screenshot: XCUIScreenshot) throws -> [UInt8] {
        let picture = screenshot.image
        let image = try XCTUnwrap(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(
                data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            try XCTUnwrap(context).draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    /// The share of pixels that clearly differ, from 0 to 1.
    @MainActor
    private func difference(between a: XCUIScreenshot, and b: XCUIScreenshot) throws -> Double {
        let (a, b) = (try pixels(of: a), try pixels(of: b))
        guard a.count == b.count else { return 1 }
        var count = 0
        for index in stride(from: 0, to: a.count, by: 4)
        where (0..<3).contains(where: { abs(Int(a[index + $0]) - Int(b[index + $0])) > 8 }) { count += 1 }
        return Double(count) / Double(a.count / 4)
    }

    @MainActor
    private func waitForTitle(_ title: String, in app: XCUIApplication) {
        // The title that apps like VoiceOver get to see includes the subtitle.
        let window = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5), "The window should be called \(title)")
    }

    /// Moves a file to the Trash, like someone who has thought about it.
    @MainActor
    private func moveToTrash(_ name: String, in app: XCUIApplication) {
        let tile = app.groups["map"].buttons[name]
        tile.click()
        app.typeKey(.delete, modifierFlags: .command)
        let confirm = app.sheets.firstMatch.buttons["Move to Trash"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        XCTAssertTrue(tile.waitForNonExistence(timeout: 5))
        app.menuBars.firstMatch.hover()
    }

    /// Lets a panel for files go to a folder or a file.
    @MainActor
    private func goTo(_ path: String, in app: XCUIApplication) {
        XCTAssertTrue(app.dialogs.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("g", modifierFlags: [.command, .shift])
        Thread.sleep(forTimeInterval: 1)
        app.typeText(path + "\r")
        Thread.sleep(forTimeInterval: 1)
    }

    /// Fills in a panel for saving a file.
    @MainActor
    private func save(_ name: String, in folder: String, with button: String, of app: XCUIApplication) {
        let panel = app.dialogs.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        app.typeText(name)
        goTo(folder, in: app)
        panel.buttons[button].firstMatch.click()
        // There's one from the last time.
        let replace = panel.sheets.buttons["Replace"]
        if replace.waitForExistence(timeout: 1) { replace.click() }
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
    }

    private func waitForFile(_ path: String) throws -> Data {
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: path) { Thread.sleep(forTimeInterval: 0.1) }
        return try Data(contentsOf: URL(filePath: path))
    }

    /// Drags the right edge of a window.
    @MainActor
    private func resize(_ window: XCUIElement, toWidth width: CGFloat) {
        let (before, middle) = (window.frame.width, window.frame.height / 2)
        let left = window.coordinate(withNormalizedOffset: .zero)
        // How far from the edge that's possible depends on the version of macOS.
        for distance in [-1.0, 0, 1, 2, -2] where window.frame.width == before {
            left.withOffset(CGVector(dx: before + distance, dy: middle))
                .click(forDuration: 0.2, thenDragTo: left.withOffset(CGVector(dx: width, dy: middle)))
        }
    }

    // MARK: Tests

    @MainActor
    func testStartScreen() {
        let app = launch()
        XCTAssertTrue(app.buttons["Home Folder"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Choose Folder…"].exists)
        let disk = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Scan ")).firstMatch
        XCTAssertTrue(disk.waitForExistence(timeout: 5))
        keepScreenshot(of: app, "start")
        // The workflow has opened the disk image that the app comes on, as people do before they start it for the first time.
        XCTAssertFalse(app.buttons["Scan Mac Inventory"].exists)

        // macOS forgets Full Disk Access with an update, and the app says so.
        let updated = launch(
            "-pretendsToLackAccess", "YES", "-fullDiskAccessBuild", "unknown", "-hidesAccessHint", "NO")
        XCTAssertTrue(updated.buttons["Open System Settings…"].waitForExistence(timeout: 10))
        let explanation = NSPredicate(format: "value CONTAINS %@", "macOS forgets this")
        XCTAssertTrue(updated.staticTexts.matching(explanation).firstMatch.exists)
        keepScreenshot(of: updated, "start after an update")

        // Since macOS 27.3, that takes several steps. The app shows them for as long as System Settings is open.
        let guided = launch("-pretendsToLackAccess", "YES", "-hidesAccessHint", "NO", "-showsAccessGuide", "YES")
        let guide = guided.descendants(matching: .any)["Allow Full Disk Access"].firstMatch
        XCTAssertTrue(guided.buttons["Open System Settings…"].waitForExistence(timeout: 10))
        XCTAssertFalse(guide.exists)
        guided.buttons["Open System Settings…"].click()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.systempreferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 20))
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        keepScreenshot("guide to Full Disk Access")
        settings.terminate()
        XCTAssertTrue(guide.waitForNonExistence(timeout: 10))

        // Some people don't want to allow it. Where this test ran before, the hint is hidden already.
        let other = launch("-pretendsToLackAccess", "YES")
        let hide = other.buttons["Don’t Show Again"]
        if hide.waitForExistence(timeout: 5) {
            keepScreenshot(of: other, "start without Full Disk Access")
            hide.click()
        }
        XCTAssertTrue(other.buttons["Open System Settings…"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(other.buttons["Home Folder"].exists)
    }

    @MainActor
    func testAboutPanel() {
        let app = launch()
        app.menuBars.menuItems["About Mac Inventory"].click()
        // Only the version, without the number of the build after it.
        let version = app.staticTexts.matching(NSPredicate(format: "value MATCHES %@", "Version [0-9.]+")).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertTrue(app.links["@erfanj"].exists)
        let credits = NSPredicate(format: "value CONTAINS %@", "The Basics Well Made Series")
        XCTAssertTrue(app.textViews.matching(credits).firstMatch.exists)
        keepScreenshot(of: app, "about")

        // There's always an item for help. Without the other one, it's the one that says that there isn't any.
        app.menuBars.menuBarItems["Help"].click()
        XCTAssertTrue(app.menuBars.menuItems["Mac Inventory Help"].isHittable)
        XCTAssertTrue(app.menuBars.menuItems["Report a Problem…"].isEnabled)
        keepScreenshot(of: app, "help")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// Some people can't see the window, or not well. Xcode knows some of what VoiceOver and other helpers need then, such as
    /// a name for every button.
    @MainActor
    func testAccessibility() throws {
        continueAfterFailure = true
        // Most people see it like this first, with the hint about Full Disk Access.
        let start = launch("-pretendsToLackAccess", "YES", "-hidesAccessHint", "NO")
        XCTAssertTrue(start.buttons["Open System Settings…"].waitForExistence(timeout: 10))
        try lookForMistakes(in: start, "the start screen")

        let home = Self.demoFolder + " Home"
        let app = launch("--scan", home, "-homeFolder", home)
        let files = app.outlines["files"]
        XCTAssertTrue(files.staticTexts["Movies"].waitForExistence(timeout: 10))
        files.staticTexts["Movies"].click()
        for tab in ["Largest", "Clean Up", "Info", "Kinds"] {
            app.radioButtons[tab].click()
            try lookForMistakes(in: app, tab)
        }
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(app.sheets.firstMatch.buttons["Move to Trash"].waitForExistence(timeout: 5))
        try lookForMistakes(in: app, "the question before something goes to the Trash")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("f", modifierFlags: .command)
        app.typeText("iPhone")
        XCTAssertTrue(app.descendants(matching: .any)["searchResults"].waitForExistence(timeout: 5))
        try lookForMistakes(in: app, "search results")
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Add…"].waitForExistence(timeout: 5))
        try lookForMistakes(in: app, "the settings")
        app.typeKey("w", modifierFlags: .command)
    }

    /// This leaves out how well colours can be told apart. All text has those of macOS, which get stronger for people who
    /// want that. And on a screen with few pixels, small text never gets as dark as its colour.
    @MainActor
    private func lookForMistakes(in app: XCUIApplication, _ place: String) throws {
        try app.performAccessibilityAudit(
            for: [.sufficientElementDescription, .action, .parentChild, .hitRegion, .elementDetection]
        ) { issue in
            // That's true for the names of many files. Nobody can change that.
            if issue.compactDescription == "Label not human-readable" { return true }
            // Finding an element takes up to two seconds, so nothing else should be here by now.
            guard let element = try? issue.element?.snapshot() else { return issue.auditType == .parentChild }
            let isFromSystem =
                switch element.elementType {
                // SwiftUI puts some around everything, and around the headers of lists.
                case .group: element.identifier.isEmpty
                case .touchBar: true
                case .menuButton, .popUpButton: issue.auditType == .action
                default: false
                }
            if !isFromSystem {
                XCTFail(
                    "\(issue.compactDescription) in \(place): “\(element.label)” “\(element.identifier)” "
                        + "“\(element.value ?? "")”, type \(element.elementType.rawValue), at \(element.frame)")
            }
            return true
        }
    }

    @MainActor
    func testExploring() {
        let app = launchWithDemoFolder()
        let map = app.groups["map"]
        let files = app.outlines["files"]
        keepScreenshot(of: app, "main")

        // Selecting on the map also selects in the list, and the other way round.
        map.buttons["Holiday in Norway.mov"].click()
        XCTAssertTrue(files.staticTexts["Holiday in Norway.mov"].waitForExistence(timeout: 3))
        keepScreenshot(of: app, "selected")
        files.staticTexts["Pictures"].click()
        XCTAssertTrue(app.groups["path"].buttons["Pictures"].waitForExistence(timeout: 3))

        // A double click zooms in. Then there's a way back.
        map.buttons["Holiday in Norway.mov"].doubleClick()
        waitForTitle("Movies", in: app)
        keepScreenshot(of: app, "zoomed")
        app.typeKey("[", modifierFlags: .command)
        waitForTitle("Mac Inventory Demo", in: app)
        app.typeKey("]", modifierFlags: .command)
        waitForTitle("Movies", in: app)
        app.typeKey("-", modifierFlags: .command)
        waitForTitle("Mac Inventory Demo", in: app)

        // From the keyboard, one level at a time.
        map.buttons["Linux.utm"].click()
        app.typeKey("+", modifierFlags: .command)
        waitForTitle("Developer", in: app)
        app.typeKey("=", modifierFlags: .command)
        waitForTitle("Virtual Machines", in: app)
        app.typeKey("0", modifierFlags: .command)
        waitForTitle("Mac Inventory Demo", in: app)
    }

    @MainActor
    func testKeyboard() {
        let app = launchWithDemoFolder()
        let path = app.groups["path"]
        let results = app.descendants(matching: .any)["searchResults"]

        // The map has the focus from the start. The first arrow selects the first file.
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(path.buttons["Holiday in Norway.mov"].waitForExistence(timeout: 3))
        app.typeKey(.return, modifierFlags: [])
        waitForTitle("Movies", in: app)
        // Escape first deselects the file and then goes back.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(path.buttons["Holiday in Norway.mov"].waitForNonExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        waitForTitle("Mac Inventory Demo", in: app)

        // The Tab key sooner or later leads to the search field.
        for _ in 1...4 where !results.exists {
            app.typeKey(.tab, modifierFlags: [])
            app.typeKey("b", modifierFlags: [])
            _ = results.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(results.exists)
        app.typeText("ackup")
        XCTAssertTrue(results.staticTexts["Old Phone Backup.tar"].waitForExistence(timeout: 3))
        // From there, the Down arrow moves on to what was found.
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(path.buttons["Backup 2023.zip"].waitForExistence(timeout: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(path.buttons["Old Phone Backup.tar"].waitForExistence(timeout: 3))
        keepScreenshot(of: app, "result")
        // Escape first empties the search field and then goes back to the map.
        app.typeKey("f", modifierFlags: .command)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(results.waitForNonExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(path.buttons["Old Phone Backup.tar"].waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testSearchingAndHighlightingInDarkMode() throws {
        let previous = XCUIDevice.shared.appearance
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = previous }
        let app = launchWithDemoFolder()
        keepScreenshot(of: app, "main dark")
        let list = try pixels(of: app.outlines["files"].screenshot())
        XCTAssertLessThan(list.reduce(0) { $0 + Int($1) } / list.count, 128, "The list should be dark")

        let results = app.descendants(matching: .any)["searchResults"]
        app.typeKey("f", modifierFlags: .command)
        app.typeText("invoice")
        XCTAssertTrue(results.staticTexts["Invoices"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "search")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(results.waitForNonExistence(timeout: 5))

        app.buttons["category-images"].click()
        keepScreenshot(of: app, "highlighted")
        app.buttons["category-images"].click()

        app.radioButtons["Largest"].click()
        XCTAssertTrue(app.staticTexts["assistant-7b.gguf"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "largest")
        app.radioButtons["Info"].click()
        app.groups["map"].buttons["Installer.dmg"].click()
        XCTAssertTrue(app.staticTexts["Size on disk"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "info")
        app.radioButtons["Kinds"].click()

        // Finding something brings back a hidden sidebar.
        app.typeKey("s", modifierFlags: [.command, .control])
        Thread.sleep(forTimeInterval: 0.7)
        app.typeKey("f", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 0.7)
        app.typeText("norway")
        XCTAssertTrue(results.staticTexts["Holiday in Norway.mov"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testMovingToTheTrashAndBack() {
        let app = launchWithDemoFolder()
        let path = Self.demoFolder + "/Downloads/Installer.dmg"
        let tile = app.groups["map"].buttons["Installer.dmg"]
        tile.click()
        app.typeKey(.delete, modifierFlags: .command)
        let confirm = app.sheets.firstMatch.buttons["Move to Trash"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        let effect = NSPredicate(format: "value ENDSWITH %@", "That space becomes free when you empty the Trash.")
        XCTAssertTrue(app.sheets.firstMatch.staticTexts.matching(effect).firstMatch.exists)
        keepScreenshot(of: app, "trash")
        confirm.click()
        XCTAssertTrue(tile.waitForNonExistence(timeout: 5))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        // Selecting the file has opened its folder in the list. It's still open.
        let files = app.outlines["files"]
        XCTAssertFalse(files.staticTexts["Installer.dmg"].exists)
        XCTAssertTrue(files.staticTexts["Dataset.csv"].exists)

        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        XCTAssertTrue(files.staticTexts["Installer.dmg"].exists)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    /// Waits until the end of the path bar says something.
    @MainActor
    private func waitForSize(_ text: String, in app: XCUIApplication, line: UInt = #line) {
        let size = app.staticTexts.matching(identifier: "pathBarSize").matching(NSPredicate(format: "value == %@", text))
        XCTAssertTrue(size.firstMatch.waitForExistence(timeout: 5), "It should say: \(text)", line: line)
    }

    @MainActor
    private func click(_ element: XCUIElement, holding modifiers: XCUIElement.KeyModifierFlags) {
        XCUIElement.perform(withKeyModifiers: modifiers) { element.click() }
    }

    @MainActor
    func testSelectingSeveralItems() {
        let app = launchWithDemoFolder()
        let (map, files) = (app.groups["map"], app.outlines["files"])
        let path = app.groups["path"]
        app.radioButtons["Info"].click()

        // In the list, the Command key adds one more, and the Shift key everything in between.
        files.staticTexts["Pictures"].click()
        click(files.staticTexts["Music"], holding: .command)
        app.menuBars.firstMatch.hover()
        waitForSize("2 items, 5.7 GB", in: app)
        let title = app.descendants(matching: .any)["selectedItems"]
        XCTAssertTrue("\(title.label) \(title.value ?? "")".contains("2 items"), "\(title.label), \(title.value ?? "nil")")
        keepScreenshot(of: app, "several in the list")
        click(files.staticTexts["Pictures"], holding: .command)
        app.menuBars.firstMatch.hover()
        waitForSize("1.83 GB", in: app)
        files.staticTexts["Pictures"].click()
        click(files.staticTexts["Documents"], holding: .shift)
        app.menuBars.firstMatch.hover()
        waitForSize("4 items, 9.45 GB", in: app)

        // The same on the map. The path leads to the folder that all of them are in.
        map.buttons["Holiday in Norway.mov"].click()
        click(map.buttons["Anna’s Wedding.mp4"], holding: .command)
        app.menuBars.firstMatch.hover()
        waitForSize("2 items, 3.35 GB", in: app)
        XCTAssertTrue(path.buttons["Movies"].exists)
        click(map.buttons["Installer.dmg"], holding: .shift)
        app.menuBars.firstMatch.hover()
        waitForSize("3 items, 4.21 GB", in: app)
        XCTAssertFalse(path.buttons["Movies"].exists)
        keepScreenshot(of: app, "several on the map")
        click(map.buttons["Installer.dmg"], holding: .command)
        app.menuBars.firstMatch.hover()
        waitForSize("2 items, 3.35 GB", in: app)

        // A package isn't open in the list, but what's in it can be selected on the map.
        app.menuBars.menuItems["Show Package Contents"].click()
        map.buttons["Take 1.mov"].click()
        app.menuBars.menuItems["Show Package Contents"].click()
        app.menuBars.firstMatch.hover()
        waitForSize("620 MB", in: app)
        click(files.staticTexts["Music"], holding: .command)
        app.menuBars.firstMatch.hover()
        waitForSize("2 items, 2.45 GB", in: app)
        files.staticTexts["Short Film.fcpbundle"].click()
        app.menuBars.firstMatch.hover()
        waitForSize("1.45 GB", in: app)

        // With the keyboard, one tile after the other.
        map.buttons["Holiday in Norway.mov"].click()
        app.typeKey(.downArrow, modifierFlags: .shift)
        app.menuBars.firstMatch.hover()
        waitForSize("2 items, 3.35 GB", in: app)
        app.typeKey(.escape, modifierFlags: [])
        waitForSize("21.03 GB", in: app)
        app.radioButtons["Kinds"].click()
    }

    /// One question, one step, and one undo for all of them.
    @MainActor
    func testMovingSeveralItemsToTheTrashAndBack() {
        let app = launchWithDemoFolder()
        let map = app.groups["map"]
        let names = ["Holiday in Norway.mov", "Installer.dmg", "Linux.utm"]
        let paths = ["Movies/Holiday in Norway.mov", "Downloads/Installer.dmg", "Developer/Virtual Machines/Linux.utm"]
        func areThere() -> [Bool] { paths.map { FileManager.default.fileExists(atPath: Self.demoFolder + "/" + $0) } }

        map.buttons[names[0]].click()
        for name in names.dropFirst() { click(map.buttons[name], holding: .command) }
        app.typeKey(.delete, modifierFlags: .command)
        let sheet = app.sheets.firstMatch
        let confirm = sheet.buttons["Move to Trash"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.staticTexts["Move 3 items to the Trash?"].exists)
        let message = "“Holiday in Norway.mov”, “Installer.dmg” and “Linux.utm” contain 3 files and use 5.26 GB. "
            + "That space becomes free when you empty the Trash."
        XCTAssertTrue(sheet.staticTexts.matching(NSPredicate(format: "value == %@", message)).firstMatch.exists)
        keepScreenshot(of: app, "trash several")
        confirm.click()
        for name in names { XCTAssertTrue(map.buttons[name].waitForNonExistence(timeout: 5)) }
        XCTAssertEqual(areThere(), [false, false, false])

        app.typeKey("z", modifierFlags: .command)
        for name in names { XCTAssertTrue(map.buttons[name].waitForExistence(timeout: 5)) }
        XCTAssertEqual(areThere(), [true, true, true])
        app.menuBars.firstMatch.hover()
        waitForSize("3 items, 5.26 GB", in: app)

        app.typeKey("z", modifierFlags: [.command, .shift])
        for name in names { XCTAssertTrue(map.buttons[name].waitForNonExistence(timeout: 5)) }
        XCTAssertEqual(areThere(), [false, false, false])
        app.typeKey("z", modifierFlags: .command)
        for name in names { XCTAssertTrue(map.buttons[name].waitForExistence(timeout: 5)) }
        XCTAssertEqual(areThere(), [true, true, true])
    }

    /// Puts things from all over the folder aside, and then moves them to the Trash together.
    @MainActor
    func testCollecting() {
        let app = launchWithDemoFolder()
        let map = app.groups["map"]
        let paths = ["Downloads/Installer.dmg", "Movies/Anna’s Wedding.mp4"]
        func areThere() -> [Bool] { paths.map { FileManager.default.fileExists(atPath: Self.demoFolder + "/" + $0) } }
        let collected = app.descendants(matching: .any)["collected"]
        func waitForCollected(_ text: String, line: UInt = #line) {
            let size = collected.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch
            XCTAssertTrue(size.waitForExistence(timeout: 5), "It should say: \(text)", line: line)
        }

        XCTAssertFalse(collected.exists)
        map.buttons["Installer.dmg"].click()
        app.typeKey("d", modifierFlags: .command)
        waitForCollected("1 item, 860 MB")
        // It stays there whatever else the inspector shows.
        app.radioButtons["Largest"].click()
        waitForCollected("1 item, 860 MB")
        map.buttons["Linux.utm"].rightClick()
        // The menu bar has one of these as well, but that isn't open.
        let add = app.menuItems.matching(NSPredicate(format: "title == %@", "Add to Collected"))
        XCTAssertTrue(add.firstMatch.waitForExistence(timeout: 5))
        add.allElementsBoundByIndex.first { $0.isHittable }?.click()
        waitForCollected("2 items, 3.16 GB")
        map.buttons["Anna’s Wedding.mp4"].click()
        app.typeKey("d", modifierFlags: .command)
        waitForCollected("3 items, 4.41 GB")
        keepScreenshot(of: app, "collected")

        // They're still there after another scan.
        app.typeKey("r", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1)
        waitForCollected("3 items, 4.41 GB")
        collected.buttons["Remove “Linux.utm” from Collected"].click()
        waitForCollected("2 items, 2.11 GB")

        collected.buttons["Move to Trash…"].click()
        let confirm = app.sheets.firstMatch.buttons["Move to Trash"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        keepScreenshot(of: app, "trash collected")
        confirm.click()
        XCTAssertTrue(collected.waitForNonExistence(timeout: 5))
        XCTAssertEqual(areThere(), [false, false])
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(map.buttons["Anna’s Wedding.mp4"].waitForExistence(timeout: 5))
        XCTAssertTrue(map.buttons["Installer.dmg"].exists)
        XCTAssertEqual(areThere(), [true, true])
        app.radioButtons["Kinds"].click()
    }

    /// Two copies that share their data only free something together.
    @MainActor
    func testCollectingCopies() {
        let app = launch("--scan", Self.demoFolder + " Copies")
        let map = app.groups["map"]
        XCTAssertTrue(map.buttons["Trailer.mov"].waitForExistence(timeout: 10))
        let copies = map.buttons.matching(NSPredicate(format: "label == %@", "Premiere.mov"))
        XCTAssertEqual(copies.count, 2)
        app.radioButtons["Info"].click()
        copies.element(boundBy: 0).click()
        let answer = app.staticTexts["little or nothing"]
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        app.typeKey("d", modifierFlags: .command)
        let collected = app.descendants(matching: .any)["collected"]
        XCTAssertTrue(collected.staticTexts["little or nothing"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "one of two copies")
        map.buttons["Trailer.mov"].click()
        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(collected.staticTexts["at least 20 MB"].waitForExistence(timeout: 5))
        copies.element(boundBy: 1).click()
        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(collected.staticTexts["3 items, 140 MB"].waitForExistence(timeout: 5))
        // All of it becomes free, which isn't worth mentioning.
        XCTAssertTrue(collected.staticTexts["at least 20 MB"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(answer.exists, "It's still about the last one that was selected")
        app.radioButtons["Kinds"].click()
    }

    /// A scan can be kept, looked at again later, and given to other programs.
    @MainActor
    func testSavedScans() throws {
        let app = launchWithDemoFolder()
        let map = app.groups["map"]
        let (folder, name) = ("/Users/Shared", "Saved by a Test")
        let panel = app.dialogs.firstMatch

        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        let suggestion = panel.textFields.firstMatch.value as? String ?? ""
        XCTAssertTrue(suggestion.hasPrefix("Mac Inventory Demo 20"), suggestion)
        save(name, in: folder, with: "Save", of: app)
        let file = "\(folder)/\(name).inventory"
        XCTAssertGreaterThan(try waitForFile(file).count, 10_000)

        app.menuBars.menuItems["Table (CSV)…"].click()
        save(name, in: folder, with: "Export", of: app)
        let table = String(decoding: try waitForFile("\(folder)/\(name).csv"), as: UTF8.self)
        XCTAssertTrue(table.contains("\n\(Self.demoFolder)/Downloads/Installer.dmg,File,"))
        app.menuBars.menuItems["JSON…"].click()
        save(name, in: folder, with: "Export", of: app)
        let objects = try JSONSerialization.jsonObject(with: try waitForFile("\(folder)/\(name).json"))
        XCTAssertEqual((objects as? [String: Any])?["scannedFolder"] as? String, Self.demoFolder)

        app.typeKey("o", modifierFlags: [.command, .shift])
        goTo(file, in: app)
        panel.buttons["Open"].firstMatch.click()
        let note = app.descendants(matching: .any)["savedScanNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        let trash = app.menuBars.menuItems["Move to Trash…"]
        map.buttons["Installer.dmg"].click()
        XCTAssertFalse(trash.isEnabled, "Nobody knows what's there by now")
        app.radioButtons["Info"].click()
        keepScreenshot(of: app, "saved scan")
        note.buttons["Scan Again"].click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10))
        XCTAssertTrue(trash.isEnabled)

        // It's on the start screen from now on.
        app.typeKey("c", modifierFlags: [.command, .shift])
        let recent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        keepScreenshot(of: app, "start with a saved scan")
        recent.click()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        app.radioButtons["Kinds"].click()
    }

    /// What ate all that space since the last time?
    @MainActor
    func testComparing() throws {
        let app = launchWithDemoFolder()
        let map = app.groups["map"]
        let (folder, name) = ("/Users/Shared", "Compared by a Test")
        let file = "\(folder)/\(name).inventory"
        let note = app.descendants(matching: .any)["comparisonNote"]
        func row(_ change: String, _ amount: String) -> XCUIElement {
            let text = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", amount, amount)
            return app.buttons.matching(identifier: "change-\(change)").matching(text).firstMatch
        }

        // To that scan, one file is new and another one is gone.
        moveToTrash("Dataset.csv", in: app)
        app.typeKey("s", modifierFlags: .command)
        save(name, in: folder, with: "Save", of: app)
        _ = try waitForFile(file)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(map.buttons["Dataset.csv"].waitForExistence(timeout: 5))
        moveToTrash("Installer.dmg", in: app)

        app.menuBars.menuItems["Compare with Earlier Scan…"].click()
        goTo(file, in: app)
        app.dialogs.firstMatch.buttons["Compare"].firstMatch.click()
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertTrue(app.radioButtons["Changes"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["−530 MB"].waitForExistence(timeout: 5))
        XCTAssertTrue(row("new", "+330 MB").exists)
        XCTAssertTrue(row("gone", "−860 MB").exists)
        XCTAssertEqual(map.buttons["Dataset.csv"].value as? String, "+330 MB")
        XCTAssertTrue(app.outlines["files"].staticTexts["−530 MB"].exists, "Downloads has changed as a whole")
        keepScreenshot(of: app, "changes")
        row("new", "+330 MB").click()
        keepScreenshot(of: app, "new files")
        row("new", "+330 MB").click()

        // It stays right when something changes, and after another scan.
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["+330 MB"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["change-gone"].waitForNonExistence(timeout: 5))
        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(row("new", "+330 MB").waitForExistence(timeout: 10))
        note.buttons["Stop Comparing"].click()
        XCTAssertTrue(app.radioButtons["Kinds"].waitForExistence(timeout: 5))
        XCTAssertFalse(note.exists)

        // The short way from a saved scan to what has changed since.
        app.typeKey("o", modifierFlags: [.command, .shift])
        goTo(file, in: app)
        app.dialogs.firstMatch.buttons["Open"].firstMatch.click()
        let showChanges = app.buttons["Show Changes"]
        XCTAssertTrue(showChanges.waitForExistence(timeout: 10))
        showChanges.click()
        XCTAssertTrue(row("new", "+330 MB").waitForExistence(timeout: 10))
        XCTAssertTrue(note.exists)
        note.buttons["Stop Comparing"].click()
    }

    /// Colours can stand for the age of files instead, and a filter picks those that matter.
    @MainActor
    func testColorsAndFilters() {
        let app = launchWithDemoFolder()
        let files = app.outlines["files"]
        let picker = app.popUpButtons["coloring"]
        picker.click()
        picker.menuItems["Date Modified"].click()
        let old = app.buttons["age-older"]
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        XCTAssertTrue(app.radioButtons["Ages"].exists)
        keepScreenshot(of: app, "ages")
        XCUIDevice.shared.appearance = .dark
        keepScreenshot(of: app, "ages dark")
        XCUIDevice.shared.appearance = .light
        old.click()
        keepScreenshot(of: app, "old files")
        // That's also at the bottom of the map, where a click ends it.
        let chip = app.buttons["Over 5 Years Ago"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.click()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 5))

        // One comes from the inspector, and one from the menu bar.
        let note = app.descendants(matching: .any)["filterNote"]
        let filter = app.descendants(matching: .any)["filter"].firstMatch
        filter.click()
        filter.menuItems["Larger than 1 GB"].click()
        XCTAssertTrue(note.staticTexts["7 files, 11.41 GB"].waitForExistence(timeout: 5))
        app.menuBars.menuItems["Not Changed in 2 Years"].click()
        XCTAssertTrue(note.staticTexts["1 file, 1.25 GB"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "filtered")
        app.radioButtons["Largest"].click()
        XCTAssertTrue(app.staticTexts["Anna’s Wedding.mp4"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Linux.utm"].exists, "That's larger, but new")

        // A folder without any such file, and a search for something else.
        files.staticTexts["Applications"].doubleClick()
        XCTAssertTrue(app.staticTexts["Nothing in this folder fits the filter."].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "nothing fits")
        app.typeKey("f", modifierFlags: .command)
        app.typeText("norway")
        let clear = app.buttons["Clear Filter"].firstMatch
        XCTAssertTrue(app.staticTexts["No Results"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "nothing found with a filter")
        clear.click()
        let results = app.descendants(matching: .any)["searchResults"]
        XCTAssertTrue(results.staticTexts["Holiday in Norway.mov"].waitForExistence(timeout: 5))
        XCTAssertFalse(note.exists)
        app.radioButtons["Ages"].click()
    }

    /// Some folders are of no interest, or take forever to scan.
    @MainActor
    func testLeavingOutFolders() {
        let app = launch("--scan", Self.demoFolder, leavesNothingOut: false)
        let files = app.outlines["files"]
        let leftOut = files.staticTexts["Left out"]
        XCTAssertTrue(files.staticTexts["Developer"].waitForExistence(timeout: 10))
        XCTAssertFalse(leftOut.exists)

        app.typeKey(",", modifierFlags: .command)
        let add = app.buttons["Add…"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        goTo(Self.demoFolder + "/Developer", in: app)
        app.dialogs.firstMatch.buttons["Leave Out"].firstMatch.click()
        // The inspector can show the same path.
        let folder = app.descendants(matching: .any)["leftOutFolders"].staticTexts[Self.demoFolder + "/Developer"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        let settings = XCTAttachment(screenshot: app.windows.containing(.button, identifier: "Add…").firstMatch.screenshot())
        settings.name = "settings"
        settings.lifetime = .keepAlways
        self.add(settings)
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(add.waitForNonExistence(timeout: 5))

        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(leftOut.waitForExistence(timeout: 10))
        files.staticTexts["Developer"].click()
        app.radioButtons["Info"].click()
        XCTAssertTrue(app.buttons["Open Settings…"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "left out")
        // Someone who scans this folder wants to see it.
        app.typeKey("r", modifierFlags: [.command, .option])
        XCTAssertTrue(leftOut.waitForNonExistence(timeout: 10))

        XCTAssertTrue(app.buttons["Open Settings…"].waitForNonExistence(timeout: 5))
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.click()
        app.buttons["Remove"].click()
        XCTAssertTrue(folder.waitForNonExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        app.typeKey("r", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(files.staticTexts["Developer"].exists)
        XCTAssertFalse(leftOut.exists)
        app.radioButtons["Kinds"].click()
    }

    @MainActor
    func testUnreadableFolders() throws {
        let folder = Self.demoFolder + " Locked"
        let app = launch("--scan", folder)
        let button = app.buttons["1 not readable"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.click()
        let list = app.popovers.firstMatch
        XCTAssertTrue(list.staticTexts[folder + "/Letters"].waitForExistence(timeout: 5))
        XCTAssertTrue(list.staticTexts["Permission denied"].exists)
        // That wouldn't help.
        XCTAssertFalse(list.buttons["Open System Settings…"].exists)
        keepScreenshot(of: app, "unreadable folders")
        try lookForMistakes(in: app, "the list of unreadable folders")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))

        let other = launch("--scan", folder + "/Letters")
        let text = NSPredicate(format: "value == %@", "“Letters” couldn’t be scanned")
        let message = other.staticTexts.matching(text).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        keepScreenshot(of: other, "unreadable folder")
        other.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        XCTAssertTrue(other.buttons["Home Folder"].exists)
    }

    @MainActor
    func testOpeningADamagedScan() {
        let app = launch("--scan", Self.demoFolder + " Copies/Damaged.inventory")
        let text = NSPredicate(format: "value == %@", "“Damaged.inventory” couldn’t be opened")
        let message = app.staticTexts.matching(text).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        keepScreenshot(of: app, "damaged scan")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Home Folder"].exists)
    }

    /// The app knows what people can probably do without. It says why, and leaves everything where it is until they decide.
    @MainActor
    func testCleaningUp() {
        let home = Self.demoFolder + " Home"
        let app = launch("--scan", home, "-homeFolder", home)
        let tab = app.radioButtons["Clean Up"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.click()
        func suggestion(_ kind: String) -> XCUIElement { app.buttons["suggestion-\(kind)"] }
        func item(_ name: String) -> XCUIElement {
            app.buttons.matching(identifier: "suggestedItem")
                .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", name, name)).firstMatch
        }
        XCTAssertTrue(suggestion("xcodeBuilds").waitForExistence(timeout: 10))
        for kind in [
            "deviceSupport", "simulators", "oldProjects", "downloads", "appCaches", "deviceBackups", "docker", "trash",
        ] { XCTAssertTrue(suggestion(kind).exists, "\(kind) should be suggested") }
        keepScreenshot(of: app, "suggestions")

        // A click shows all of it on the map.
        suggestion("xcodeBuilds").click()
        let size = app.descendants(matching: .any)["pathBarSize"]
        XCTAssertTrue((size.value as? String ?? "").hasPrefix("2 items, "), "\(size.value ?? "nothing")")
        app.buttons["Show items of Xcode Builds"].click()
        XCTAssertTrue(item("Weather").waitForExistence(timeout: 5))
        XCTAssertTrue(item("Chess").exists)
        // These have names that say nothing. Something else tells what people call them.
        app.buttons["Show items of Unused Simulators"].click()
        XCTAssertTrue(item("iPhone 17 Pro (iOS 26.1)").waitForExistence(timeout: 5))
        // Xcode has to delete them, or it has simulators that can't start.
        XCTAssertTrue(app.buttons["Open Xcode"].exists)
        XCTAssertFalse(app.buttons["collect-simulators"].exists)
        keepScreenshot(of: app, "suggested items")
        app.buttons["Hide items of Xcode Builds"].click()
        XCTAssertTrue(item("Chess").waitForNonExistence(timeout: 5))

        let builds = home + "/Library/Developer/Xcode/DerivedData"
        func buildsAreThere() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: builds).count) ?? 0 }
        XCTAssertEqual(buildsAreThere(), 2)
        app.buttons["collect-xcodeBuilds"].click()
        let collected = app.descendants(matching: .any)["collected"]
        XCTAssertTrue(collected.waitForExistence(timeout: 5))
        keepScreenshot(of: app, "suggestion collected")
        XCTAssertEqual(buildsAreThere(), 2)
        collected.buttons["Move to Trash…"].click()
        let confirm = app.sheets.firstMatch.buttons["Move to Trash"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        XCTAssertTrue(suggestion("xcodeBuilds").waitForNonExistence(timeout: 5))
        XCTAssertEqual(buildsAreThere(), 0)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(suggestion("xcodeBuilds").waitForExistence(timeout: 5))
        XCTAssertEqual(buildsAreThere(), 2)

        // Nothing like that is in here.
        app.outlines["files"].staticTexts["Movies"].click()
        app.typeKey("o", modifierFlags: .command)
        goTo(home + "/Movies", in: app)
        app.dialogs.firstMatch.buttons["Scan"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Nothing to Clean Up"].waitForExistence(timeout: 10))
        keepScreenshot(of: app, "nothing to clean up")
        app.radioButtons["Kinds"].click()
    }

    /// Nobody has to wait for the disk, or listen to the fans, unless they want to know.
    @MainActor
    func testMeasuringManyFiles() {
        let app = launch("--scan", Self.demoFolder, "-measuringLimit", "1000")
        let files = app.outlines["files"]
        XCTAssertTrue(files.staticTexts["Pictures"].waitForExistence(timeout: 10))
        app.radioButtons["Info"].click()
        let measure = app.buttons["Measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 5))
        keepScreenshot(of: app, "many files")
        // There are 544 files in here, so this doesn't need a decision.
        files.staticTexts["Pictures"].click()
        XCTAssertTrue(measure.waitForNonExistence(timeout: 5))
        files.staticTexts["Developer"].click()
        XCTAssertTrue(measure.waitForExistence(timeout: 5))
        measure.click()
        let answer = app.staticTexts["all of it"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        keepScreenshot(of: app, "measured")

        // Those of this folder aren't asked about again, so what's left isn't too much any more.
        app.buttons["scannedFolder"].click()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 5))
        XCTAssertFalse(measure.waitForExistence(timeout: 1))
        app.radioButtons["Kinds"].click()
    }

    /// What one window moves to the Trash or puts back also has to go from the other windows, or come back there.
    @MainActor
    func testTwoWindows() {
        let app = launchWithDemoFolder()
        let names = ["Dataset.csv", "Installer.dmg"]
        func areThere() -> [Bool] {
            names.map { FileManager.default.fileExists(atPath: Self.demoFolder + "/Downloads/" + $0) }
        }
        func window(_ title: String) -> XCUIElement {
            app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", title)).firstMatch
        }
        // Both show the same scan. One of them is in a folder, so that their titles tell them apart.
        let (first, second) = (window("Downloads"), window("Mac Inventory Demo"))
        func tile(_ name: String, in window: XCUIElement) -> XCUIElement { window.groups["map"].buttons[name] }
        func askToMove(_ name: String, in window: XCUIElement) {
            tile(name, in: window).click()
            app.typeKey(.delete, modifierFlags: .command)
            XCTAssertTrue(window.sheets.firstMatch.buttons["Move to Trash"].waitForExistence(timeout: 5))
        }
        func confirm(in window: XCUIElement) {
            let sheet = window.sheets.firstMatch
            sheet.buttons["Move to Trash"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        }
        func switchWindow() { app.typeKey("`", modifierFlags: .command) }

        tile(names[1], in: second).doubleClick()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        app.typeKey("n", modifierFlags: .command)
        let recent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Mac Inventory Demo")).firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.click()
        XCTAssertTrue(tile(names[0], in: second).waitForExistence(timeout: 10))
        askToMove(names[0], in: second)
        confirm(in: second)
        XCTAssertTrue(tile(names[0], in: second).waitForNonExistence(timeout: 5))
        switchWindow()
        XCTAssertTrue(tile(names[0], in: first).waitForNonExistence(timeout: 5))
        XCTAssertTrue(tile(names[1], in: first).exists)

        // It's gone before the question is answered. That's what the person wanted, so there's nothing to explain.
        askToMove(names[1], in: first)
        switchWindow()
        askToMove(names[1], in: second)
        confirm(in: second)
        XCTAssertTrue(tile(names[1], in: second).waitForNonExistence(timeout: 5))
        switchWindow()
        confirm(in: first)
        XCTAssertTrue(tile(names[1], in: first).waitForNonExistence(timeout: 5))
        XCTAssertFalse(first.sheets.firstMatch.waitForExistence(timeout: 1))
        XCTAssertTrue(tile("Old Phone Backup.tar", in: first).exists)
        XCTAssertEqual(areThere(), [false, false])
        keepScreenshot(of: app, "two windows")

        switchWindow()
        for name in names.reversed() {
            app.typeKey("z", modifierFlags: .command)
            XCTAssertTrue(tile(name, in: second).waitForExistence(timeout: 5))
        }
        XCTAssertEqual(areThere(), [true, true])
        switchWindow()
        for name in names { XCTAssertTrue(tile(name, in: first).waitForExistence(timeout: 5)) }
        switchWindow()
        app.typeKey("w", modifierFlags: .command)
    }

    /// Layout in a narrow window once was an endless loop, which made macOS stop the app.
    @MainActor
    func testNarrowWindow() {
        let app = launchWithDemoFolder()
        let window = app.windows.firstMatch
        let map = app.groups["map"]
        let picker = app.radioGroups["inspectorTabs"]
        XCTAssertTrue(picker.exists)

        let width = window.frame.width
        resize(window, toWidth: 300)
        XCTAssertLessThan(window.frame.width, 900)
        XCTAssertTrue(map.exists)
        keepScreenshot(of: app, "narrow")

        app.typeKey("i", modifierFlags: [.command, .option])
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3))
        keepScreenshot(of: app, "narrow without inspector")
        app.typeKey("i", modifierFlags: [.command, .option])
        XCTAssertTrue(picker.waitForExistence(timeout: 3))

        // The same size again after a new start.
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch()
        XCTAssertTrue(map.buttons["Holiday in Norway.mov"].waitForExistence(timeout: 10))
        XCTAssertLessThan(window.frame.width, 900)
        // The next test starts with the size that this one leaves behind.
        resize(window, toWidth: width)
        XCTAssertGreaterThan(window.frame.width, 900)
        keepScreenshot(of: app, "wide again")
    }

    /// The path of something deep in folders once was too long for a narrow window. It pushed the map aside, and what was
    /// below the pointer could stay highlighted for good.
    @MainActor
    func testPointingInANarrowWindow() {
        let app = launchWithDemoFolder()
        let window = app.windows.firstMatch
        let (map, path) = (app.groups["map"], app.groups["path"])
        let tabs = app.radioGroups["inspectorTabs"]
        let width = window.frame.width
        resize(window, toWidth: 300)
        XCTAssertLessThan(window.frame.width, 900)
        app.outlines["files"].staticTexts["Developer"].click()
        app.typeKey("+", modifierFlags: .command)
        waitForTitle("Developer", in: app)
        app.menuBars.firstMatch.hover()
        Thread.sleep(forTimeInterval: 0.7)

        let (mapFrame, tabsFrame) = (map.frame, tabs.frame)
        // The 1,600 small packages of a website are in the corner.
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.93)).hover()
        XCTAssertTrue(path.buttons["node_modules"].waitForExistence(timeout: 3))
        keepScreenshot(of: app, "narrow with a long path")
        // That's what VoiceOver calls the menu with the three dots.
        XCTAssertTrue(path.descendants(matching: .any)["Folders in Between"].firstMatch.exists)
        XCTAssertEqual(map.frame, mapFrame)
        XCTAssertEqual(tabs.frame, tabsFrame)
        XCTAssertLessThanOrEqual(app.staticTexts["pathBarSize"].frame.maxX, mapFrame.maxX)

        app.menuBars.firstMatch.hover()
        XCTAssertTrue(path.buttons["node_modules"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(path.buttons["Developer"].exists)
        resize(window, toWidth: width)
        XCTAssertGreaterThan(window.frame.width, 900)
    }

    /// SwiftUI's own explanations stayed for ten seconds if the pointer left with its very first movement. In a test, it
    /// always does.
    @MainActor
    func testExplanations() {
        let app = launchWithDemoFolder()
        let explanation = app.helpTags.firstMatch
        for name in ["filter", "category-images"] {
            app.descendants(matching: .any)[name].firstMatch.hover()
            XCTAssertTrue(explanation.waitForExistence(timeout: 5), name)
            app.groups["map"].hover()
            XCTAssertTrue(explanation.waitForNonExistence(timeout: 3), name)
        }

        // In a list, the menu of a file has to work below it as well.
        app.radioButtons["Largest"].click()
        let file = app.staticTexts["Anna’s Wedding.mp4"].firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.hover()
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        keepScreenshot(of: app, "explanation in a list")
        file.rightClick()
        let add = app.menuItems.matching(NSPredicate(format: "title == %@", "Add to Collected"))
        XCTAssertTrue(add.firstMatch.waitForExistence(timeout: 5))
        add.allElementsBoundByIndex.first { $0.isHittable }?.click()
        XCTAssertTrue(app.buttons["Remove “Anna’s Wedding.mp4” from Collected"].waitForExistence(timeout: 5))

        // Names in the path can be shortened, so all of it is there in full as well.
        app.groups["map"].hover()
        XCTAssertTrue(explanation.waitForNonExistence(timeout: 3))
        app.groups["path"].hover()
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        keepScreenshot(of: app, "explanation of the path")
    }

    @MainActor
    func testStoppingAScan() {
        let app = launch("--scan", "/")
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Home Folder"].waitForExistence(timeout: 5))
        // Nothing of the scan comes back.
        XCTAssertFalse(app.groups["map"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Home Folder"].exists)
    }

    @MainActor
    func testScanningTheWholeDisk() throws {
        let app = launch("--scan", "/")
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        keepScreenshot(of: app, "scanning")
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 180))
        app.menuBars.firstMatch.hover()
        keepScreenshot(of: app, "disk")

        // The tiles once stayed where they were before the scan ended. Drawing them again mustn't change anything.
        let map = app.groups["map"]
        let picture = map.screenshot()
        for _ in 1...2 {
            app.menuBars.menuItems["Show Folder Names in Map"].click()
            Thread.sleep(forTimeInterval: 0.7)
        }
        // The tile below the pointer is brighter.
        app.menuBars.firstMatch.hover()
        Thread.sleep(forTimeInterval: 0.7)
        let change = try difference(between: picture, and: map.screenshot())

        app.menuBars.menuItems["Show System & Hidden Space"].click()
        app.menuBars.menuItems["Show Free Space"].click()
        keepScreenshot(of: app, "disk with free space")
        XCTAssertLessThan(change, 0.001)

        // Some of the space isn't in any file. People can read what it's for, and go where they can do something about it.
        app.outlines["files"].staticTexts["System & hidden space"].click()
        app.radioButtons["Info"].click()
        XCTAssertTrue(app.buttons["Open Storage Settings…"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "hidden space")
        app.radioButtons["Kinds"].click()
    }
}
