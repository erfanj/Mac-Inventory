import InventoryCore
import SwiftUI

/// The menu bar. Commands act on the window in front.
struct AppCommands: Commands {
    @FocusedValue(Browser.self) private var browser
    @AppStorage(Inspector.isShownKey) private var showsInspector = true

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Mac Inventory", systemImage: "info.circle", action: AboutPanel.show)
        }

        CommandGroup(after: .newItem) {
            Button("Scan Folder…", systemImage: "folder.badge.gearshape") { browser?.chooseFolder() }
                .keyboardShortcut("o")
                .disabled(browser == nil)
            Button("Open Saved Scan…", systemImage: "clock.arrow.circlepath") { browser?.chooseSavedScan() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(browser == nil)
            Button("Scan Again", systemImage: "arrow.clockwise") { browser?.rescan() }
                .keyboardShortcut("r")
                .disabled(browser?.canRescan != true)
        }

        CommandGroup(before: .saveItem) {
            Button("Save Scan…", systemImage: "square.and.arrow.down") { browser?.save() }
                .keyboardShortcut("s")
                .disabled(browser?.canSave != true)
            Menu("Export As", systemImage: "square.and.arrow.up") {
                Button("Table (CSV)…") { browser?.export(as: .csv) }
                Button("JSON…") { browser?.export(as: .json) }
            }
            .disabled(browser?.canSave != true)
            if browser?.comparison == nil {
                Button("Compare with Earlier Scan…", systemImage: "plus.forwardslash.minus") {
                    browser?.chooseEarlierScan()
                }
                .disabled(browser?.canSave != true)
            } else {
                Button("Stop Comparing", systemImage: "plus.forwardslash.minus") { browser?.stopComparing() }
            }
            Divider()
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find by Name", systemImage: "magnifyingglass") { browser?.find() }
                .keyboardShortcut("f")
                .disabled(browser?.target == nil)
        }

        CommandGroup(before: .toolbar) {
            if let browser { ViewOptionsMenu(browser: browser) }
            Divider()
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Button(showsInspector ? "Hide Inspector" : "Show Inspector") { showsInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(browser?.target == nil)
        }

        CommandMenu("Go") {
            Button("Back") { browser?.goBack() }
                .keyboardShortcut("[")
                .disabled(browser?.canGoBack != true)
            Button("Forward") { browser?.goForward() }
                .keyboardShortcut("]")
                .disabled(browser?.canGoForward != true)
            Divider()
            Button("Zoom In") { browser?.zoomIn() }
                .keyboardShortcut("+")
                .disabled(browser?.zoomInTarget == nil)
            Button("Zoom Out") { browser?.zoomOut() }
                .keyboardShortcut("-")
                .disabled(browser?.canZoomOut != true)
            Button("Show Everything") { browser?.display(.root) }
                .keyboardShortcut("0")
                .disabled(browser?.canZoomOut != true)
            Divider()
            Button("Select Enclosing Folder") { browser?.selectParent() }
                .keyboardShortcut("u")
                .disabled(browser?.selection == nil || browser?.selection == .root)
            Divider()
            // The same shortcut as for "Computer" in Finder.
            Button("Disks & Folders") { browser?.close() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(browser?.target == nil)
        }

        CommandMenu("Item") {
            item(.quickLook, "y")
            item(.open, .downArrow, [.command, .shift])
            item(.showInFinder, "r", [.command, .shift])
            Divider()
            item(.copyPath, "c", [.command, .option])
            item(.rescan, "r", [.command, .option])
            Divider()
            item(isAvailable(.uncollect) ? .uncollect : .collect, "d")
            item(.moveToTrash, .delete)
            Divider()
            Button("Move Collected to Trash…") {
                if let browser { browser.perform(.moveToTrash, on: browser.collected.items) }
            }
            .disabled(browser.map { !$0.isAvailable(.moveToTrash, for: $0.collected.items) } ?? true)
        }

        // The usual item would only say that there's no help.
        CommandGroup(replacing: .help) {
            link("Mac Inventory Help", "questionmark.circle", "#readme")
                .keyboardShortcut("?")
            // Shows first what others have reported. Writing something there takes an account.
            link("Report a Problem…", "exclamationmark.bubble", "/issues")
        }
    }

    /// Opens a page about this app in the browser.
    private func link(_ title: String, _ symbol: String, _ page: String) -> some View {
        Button(title, systemImage: symbol) {
            if let url = URL(string: "https://github.com/erfanj/Mac-Inventory" + page) { NSWorkspace.shared.open(url) }
        }
    }

    private func item(
        _ action: ItemAction, _ key: KeyEquivalent, _ modifiers: EventModifiers = .command
    ) -> some View {
        Button(action.title, systemImage: action.symbol) {
            // While someone types, Command-Delete is about the text and not about files.
            if action == .moveToTrash, let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                editor.deleteToBeginningOfLine(nil)
            } else if let browser {
                browser.perform(action, on: browser.selectedItems)
            }
        }
        .keyboardShortcut(key, modifiers: modifiers)
        .disabled(!isAvailable(action))
    }

    private func isAvailable(_ action: ItemAction) -> Bool {
        browser.map { $0.isAvailable(action, for: $0.selectedItems) } ?? false
    }
}

/// How the scan is shown. Appears in the toolbar and in the View menu.
struct ViewOptionsMenu: View {
    @Bindable var browser: Browser

    var body: some View {
        Picker("Measure by", selection: $browser.options.metric) {
            ForEach(SizeMetric.allCases, id: \.self) { Text($0.title) }
        }
        .pickerStyle(.inline)
        Picker("Sort List by", selection: $browser.options.order) {
            ForEach(ViewOptions.Order.allCases) { Text($0.title) }
        }
        Picker("Color by", selection: $browser.options.coloring) {
            ForEach(ViewOptions.Coloring.allCases) { Text($0.title) }
        }
        // During a comparison, colours stand for what has changed.
        .disabled(browser.comparison != nil)
        Divider()
        FilterPickers(browser: browser)
        Divider()
        Toggle("Show Package Contents", isOn: $browser.options.opensPackages)
        Toggle("Show Folder Names in Map", isOn: $browser.options.showsTitles)
        Divider()
        // These only exist after scanning a whole volume.
        Toggle("Show Free Space", isOn: $browser.options.showsFreeSpace)
            .disabled(browser.target?.space == nil)
        Toggle("Show System & Hidden Space", isOn: $browser.options.showsOtherSpace)
            .disabled(browser.target?.space == nil)
    }
}
