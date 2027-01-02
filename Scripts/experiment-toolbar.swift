// Temporary: which way of naming a menu in the toolbar does VoiceOver understand?
import AppKit
import SwiftUI

@main
struct Experiment: App {
    var body: some Scene { WindowGroup("Toolbar") { ContentView() } }
}

private struct Items: View {
    var body: some View {
        Button("First") {}
        Button("Second") {}
    }
}

private struct ContentView: View {
    private let symbol = "slider.horizontal.3"

    var body: some View {
        Text("Toolbar")
            .frame(width: 980, height: 300)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu("Options A", systemImage: symbol) { Items() }
                    Menu("Options B", systemImage: symbol) { Items() }
                        .accessibilityLabel("Options B")
                    Menu {
                        Items()
                    } label: {
                        Label {
                            Text("Options C")
                        } icon: {
                            Image(systemName: symbol).accessibilityLabel("Options C")
                        }
                    }
                    Menu("Options D", systemImage: symbol) { Items() }
                        .help("Choose D")
                    Menu {
                        Items()
                    } label: {
                        Label("Options E", systemImage: symbol).accessibilityLabel("Options E")
                    }
                    Menu {
                        Items()
                    } label: {
                        Label {
                            Text("Options F")
                        } icon: {
                            Image(nsImage: NSImage(systemSymbolName: symbol, accessibilityDescription: "Options F") ?? NSImage())
                        }
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu("Options G", systemImage: symbol) { Items() }
                        .help("Choose G")
                        .accessibilityLabel("Options G")
                    Menu("Options H", systemImage: symbol) { Items() }
                        .accessibilityLabel("Options H")
                        .help("Choose H")
                    Menu("Options I", systemImage: symbol) { Items() }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Options I")
                    Button("Button J", systemImage: "arrow.clockwise") {}
                    Button("Button K", systemImage: "arrow.clockwise") {}
                        .help("Do K")
                }
            }
            .task {
                try? await Task.sleep(for: .seconds(3))
                for item in NSApp.windows.first?.toolbar?.items ?? [] {
                    print("item \(item.label) | tip: \(item.toolTip ?? "none") | \(type(of: item)) | \(item.view.map { "\(type(of: $0))" } ?? "no view")")
                }
                fflush(stdout)
            }
    }
}
