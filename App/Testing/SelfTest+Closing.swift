#if DEBUG
import AppKit
import InventoryCore

/// Temporary. Do windows keep their scans as tabs?
extension SelfTest {
    func testTabs() async throws {
        let names = (1...4).map { "Folder \($0)" }
        let places = names.map { folder.appending(path: $0, directoryHint: .isDirectory) }
        for place in places {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 20_000).write(to: place.appending(path: "File"))
        }
        var windows: [NSWindow] { NSApp.windows.filter(\.canBecomeMain) }
        var pictures = 0
        func describe(_ moment: String) async throws {
            print("  == \(moment): key \(NSApp.keyWindow?.windowNumber ?? 0), hasWindow \(browser.hasWindow), target \(browser.target?.name ?? "none")")
            for window in windows {
                print("    \(window.windowNumber) “\(window.title)”, visible: \(window.isVisible), on screen: \(window.occlusionState.contains(.visible)), tabs: \(window.tabbedWindows?.count ?? 0), selected: \(window.tabGroup?.selectedWindow?.windowNumber ?? 0), mode: \(window.tabbingMode.rawValue), bar: \(window.tabGroup?.isTabBarVisible ?? false), identifier: \(window.tabbingIdentifier.suffix(60))")
            }
            pictures += 1
            if let window = NSApp.keyWindow { print("picture \(window.windowNumber) \(pictures)") }
            try await Task.sleep(for: .seconds(1))
        }
        func selectEach() async throws {
            for window in windows {
                if let group = window.tabGroup, group.windows.count > 1 {
                    group.selectedWindow = window
                } else {
                    window.makeKeyAndOrderFront(nil)
                }
                try await Task.sleep(for: .milliseconds(700))
            }
        }
        func describeMenus() {
            for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                menu.update()
                for item in menu.items where item.title.contains("Tab") || item.title.contains("Merge") {
                    print("    menu \(menu.title): “\(item.title)”, enabled: \(item.isEnabled), hidden: \(item.isHidden)")
                }
            }
        }
        print("  preference: \(NSWindow.userTabbingPreference.rawValue), allowed: \(NSWindow.allowsAutomaticWindowTabbing)")
        browser.open(anyOf: places)
        try await Task.sleep(for: .seconds(4))
        try await describe("opened")
        describeMenus()
        try await selectEach()
        try await describe("each of them selected")
        windows.first?.mergeAllWindows(nil)
        try await Task.sleep(for: .seconds(2))
        try await describe("merged")
        try await selectEach()
        try await describe("each of them selected once more")
        if let first = windows.first {
            for other in windows.dropFirst() where other.tabGroup !== first.tabGroup || other.tabGroup == nil {
                first.addTabbedWindow(other, ordered: .above)
            }
        }
        try await Task.sleep(for: .seconds(2))
        try await describe("added as tabs")
        describeMenus()
        try await selectEach()
        try await describe("each tab selected")
        NSApp.keyWindow?.newWindowForTab(nil)
        try await Task.sleep(for: .seconds(2))
        try await describe("a new tab")
        NSApp.keyWindow?.moveTabToNewWindow(nil)
        try await Task.sleep(for: .seconds(2))
        try await describe("moved to a new window")
        NSApp.hide(nil)
        try await Task.sleep(for: .seconds(1))
        NSApp.unhideWithoutActivation()
        try await Task.sleep(for: .seconds(1))
        try await describe("hidden for a while")
    }
}
#endif
