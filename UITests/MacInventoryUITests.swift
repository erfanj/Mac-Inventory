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
    private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        // Starts with the standard view options, whatever was used last.
        app.launchArguments = arguments + ["-viewOptions", "standard"]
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

    @MainActor
    private func keepScreenshot(of app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.7)  // Lets animations finish.
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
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

    // TEMP
    @MainActor
    func testTabWithoutRecalculation() {
        let app = launch("--scan", Self.demoFolder, "-tempKeepsLoop", "YES")
        XCTAssertTrue(app.groups["map"].buttons["Holiday in Norway.mov"].waitForExistence(timeout: 10))
        app.menuBars.firstMatch.hover()
        let results = app.descendants(matching: .any)["searchResults"]
        for tab in 1...4 where !results.exists {
            app.typeKey(.tab, modifierFlags: [])
            app.typeKey("b", modifierFlags: [])
            _ = results.waitForExistence(timeout: 1)
            keepScreenshot(of: app, "tab \(tab)")
        }
        XCTAssertTrue(results.exists)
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

    @MainActor
    func testStoppingAScan() {
        let app = launch("--scan", "/")
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Home Folder"].waitForExistence(timeout: 5))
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
    }
}
