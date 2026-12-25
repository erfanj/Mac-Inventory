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
    private func launch(_ arguments: String..., dark: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launch()
        return app
    }

    /// Starts the app with a scan of the demo folder and waits until that's done.
    @MainActor
    private func launchWithDemoFolder(dark: Bool = false) -> XCUIApplication {
        let app = launch("--scan", Self.demoFolder, dark: dark)
        XCTAssertTrue(app.groups["map"].buttons["Holiday in Norway.mov"].waitForExistence(timeout: 10))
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

    @MainActor
    private func waitForTitle(_ title: String, in app: XCUIApplication) {
        let window = app.windows.matching(NSPredicate(format: "title == %@", title)).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5), "The window should be called \(title)")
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
        app.typeKey("+", modifierFlags: .command)
        waitForTitle("Virtual Machines", in: app)
        app.typeKey("0", modifierFlags: .command)
        waitForTitle("Mac Inventory Demo", in: app)
    }

    @MainActor
    func testSearchingAndHighlighting() {
        let app = launchWithDemoFolder(dark: true)
        keepScreenshot(of: app, "main dark")

        app.typeKey("f", modifierFlags: .command)
        app.typeText("invoice")
        XCTAssertTrue(app.staticTexts["Invoices"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "search")
        app.typeKey(.escape, modifierFlags: [])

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

        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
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

        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)))
        XCTAssertLessThan(window.frame.width, 900)
        XCTAssertTrue(map.exists)
        keepScreenshot(of: app, "narrow")

        app.typeKey("i", modifierFlags: [.command, .option])
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3))
        keepScreenshot(of: app, "narrow without inspector")
        app.typeKey("i", modifierFlags: [.command, .option])
        XCTAssertTrue(picker.waitForExistence(timeout: 3))

        // The same size again after a new start.
        app.terminate()
        app.launch()
        XCTAssertTrue(map.buttons["Holiday in Norway.mov"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testScanningTheWholeDisk() {
        let app = launch("--scan", "/")
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        keepScreenshot(of: app, "scanning")
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 180))
        keepScreenshot(of: app, "disk")
        app.menuBars.menuItems["Show System & Hidden Space"].click()
        app.menuBars.menuItems["Show Free Space"].click()
        keepScreenshot(of: app, "disk with free space")
    }
}
