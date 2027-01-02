// Temporary: why are some texts in a list pale on macOS 27 although someone wants more contrast?
import AppKit
import SwiftUI

@main
struct Experiment: App {
    var body: some Scene {
        WindowGroup("List") {
            NavigationSplitView {
                ListView().navigationSplitViewColumnWidth(330)
            } detail: {
                VStack(alignment: .leading) {
                    Text("111 GB SwiftUI").foregroundStyle(.secondary)
                    Text("Detail")
                }
            }
            .frame(width: 900, height: 560)
            .task { await report() }
        }
    }

    private func report() async {
        try? await Task.sleep(for: .seconds(4))
        describe("at first")
        try? await Task.sleep(for: .seconds(4))
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try? await Task.sleep(for: .seconds(1))
        NSApp.appearance = nil
        try? await Task.sleep(for: .seconds(1))
        describe("after a change")
    }

    private func describe(_ title: String) {
        print("== \(title), more contrast: \(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)")
        print("app \(NSApp.effectiveAppearance.name.rawValue), window \(NSApp.windows.first?.effectiveAppearance.name.rawValue ?? "")")
        for field in Cell.all {
            var color = ""
            field.effectiveAppearance.performAsCurrentDrawingAppearance {
                let resolved = NSColor.secondaryLabelColor.usingColorSpace(.sRGB)
                color = resolved.map { String(format: "%.2f alpha %.2f", $0.redComponent, $0.alphaComponent) } ?? "?"
            }
            print("\(field.stringValue): \(field.effectiveAppearance.name.rawValue), vibrant \(field.allowsVibrancy), \(color), \(field.layer.map { "\(type(of: $0))" } ?? "no layer")")
        }
        fflush(stdout)
    }
}

enum Variant: Int, CaseIterable {
    case plain, afterMoving, later, redraw, notVibrant, withAlpha, dynamic, attributed, onChange, inLayout
}

final class Quiet: NSTextField {
    override var allowsVibrancy: Bool { false }
}

final class Cell: NSTableCellView {
    static var all: [NSTextField] = []
    let variant: Variant
    let size: NSTextField

    init(_ variant: Variant) {
        self.variant = variant
        size = variant == .notVibrant ? Quiet(labelWithString: "") : NSTextField(labelWithString: "")
        super.init(frame: .zero)
        size.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        size.stringValue = "111 GB \(variant)"
        size.textColor = .secondaryLabelColor
        switch variant {
        case .withAlpha: size.textColor = .labelColor.withAlphaComponent(0.6)
        case .dynamic:
            size.textColor = NSColor(name: nil) { appearance in
                print("  asked for \(appearance.name.rawValue)")
                return .secondaryLabelColor
            }
        case .attributed:
            size.attributedStringValue = NSAttributedString(
                string: "111 GB \(variant)",
                attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)])
        case .later:
            Task {
                try? await Task.sleep(for: .seconds(2))
                self.size.textColor = .labelColor
                self.size.textColor = .secondaryLabelColor
            }
        case .redraw:
            Task {
                try? await Task.sleep(for: .seconds(2))
                self.size.needsDisplay = true
            }
        default: break
        }
        addSubview(size)
        Self.all.append(size)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard variant == .afterMoving else { return }
        size.textColor = .labelColor
        size.textColor = .secondaryLabelColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        print("  \(variant) changes to \(effectiveAppearance.name.rawValue), in a window: \(window != nil)")
        guard variant == .onChange else { return }
        size.textColor = .labelColor
        size.textColor = .secondaryLabelColor
    }

    override func layout() {
        super.layout()
        size.frame = CGRect(x: 20, y: 6, width: bounds.width - 20, height: 18)
        guard variant == .inLayout else { return }
        size.textColor = .labelColor
        size.textColor = .secondaryLabelColor
    }
}

struct ListView: NSViewRepresentable {
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        let items = Variant.allCases.map { NSNumber(value: $0.rawValue) }
        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item == nil ? items.count : 0 }
        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { items[index] }
        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { false }
        func outlineView(_ outlineView: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
            Variant(rawValue: (item as? NSNumber)?.intValue ?? 0).map(Cell.init)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = NSOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.rowHeight = 30
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        let scrollView = NSScrollView()
        scrollView.documentView = outline
        scrollView.drawsBackground = false
        return scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}
