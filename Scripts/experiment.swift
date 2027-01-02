// Temporary: lists what VoiceOver gets to see of the app, and opens every menu like VoiceOver would.
import AppKit
import ApplicationServices

let process = pid_t(CommandLine.arguments[1])!
let app = AXUIElementCreateApplication(process)
AXUIElementSetMessagingTimeout(app, 4)
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 4)
print("trusted: \(AXIsProcessTrusted())")

func get(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func text(_ element: AXUIElement, _ name: String) -> String {
    guard let value = get(element, name) else { return "" }
    return String("\(value)".replacingOccurrences(of: "\n", with: " ").prefix(90))
}

func children(_ element: AXUIElement) -> [AXUIElement] { get(element, "AXChildren") as? [AXUIElement] ?? [] }

func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    return (names as? [String] ?? []).map { $0.hasPrefix("Name:") ? "custom" : $0 }
}

func find(_ element: AXUIElement, _ depth: Int = 0, where isWanted: (AXUIElement) -> Bool) -> [AXUIElement] {
    if depth > 25 { return [] }
    var found = isWanted(element) ? [element] : []
    for child in children(element) { found += find(child, depth + 1, where: isWanted) }
    return found
}

let controls: Set = [
    "AXButton", "AXPopUpButton", "AXMenuButton", "AXRadioButton", "AXCheckBox", "AXDisclosureTriangle", "AXTextField",
    "AXSlider", "AXOutline", "AXTable", "AXImage", "AXLink", "AXUnknown", "AXProgressIndicator", "AXLevelIndicator",
    "AXComboBox", "AXRadioGroup", "AXSwitch", "AXSearchField", "AXList",
]
var seen: Set<String> = []

func describe(_ element: AXUIElement) -> String {
    let (role, subrole) = (text(element, "AXRole"), text(element, "AXSubrole"))
    let (title, name) = (text(element, "AXTitle"), text(element, "AXDescription"))
    let label = get(element, "AXTitleUIElement").map { text($0 as! AXUIElement, "AXValue") } ?? ""
    let isWindowButton = ["AXCloseButton", "AXMinimizeButton", "AXFullScreenButton", "AXZoomButton"].contains(subrole)
    let isNameless = controls.contains(role) && title.isEmpty && name.isEmpty && label.isEmpty && !isWindowButton
    return "\(isNameless ? "NAMELESS " : "")\(role)\(subrole.isEmpty ? "" : "/\(subrole)") title “\(title)” "
        + "description “\(name)” label “\(label)” value “\(text(element, "AXValue"))” help “\(text(element, "AXHelp"))” "
        + "id “\(text(element, "AXIdentifier"))” \(actions(element))"
}

/// Prints everything that hasn't been printed before. Only the first rows of long lists.
func list(_ element: AXUIElement, _ depth: Int = 0) {
    guard depth < 25 else { return }
    let role = text(element, "AXRole")
    let line = describe(element)
    if seen.insert(line).inserted { print(String(repeating: " ", count: depth) + line) }
    var inside = children(element)
    if ["AXOutline", "AXTable", "AXList"].contains(role) { inside = Array(inside.prefix(4)) }
    if text(element, "AXIdentifier") == "map" { inside = Array(inside.prefix(3)) }
    for child in inside { list(child, depth + 1) }
}

func show(_ title: String) {
    print("\n### \(title)")
    for window in get(app, "AXWindows") as? [AXUIElement] ?? [] { list(window) }
}

func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

func window() -> AXUIElement? { (get(app, "AXWindows") as? [AXUIElement])?.first }

func openMenus() {
    guard let window = window() else { return }
    for button in find(window, where: { ["AXPopUpButton", "AXMenuButton"].contains(text($0, "AXRole")) }) {
        let possible = actions(button)
        print("\nmenu of \(describe(button))")
        for action in ["AXPress", "AXShowMenu"] where possible.contains(action) {
            let result = AXUIElementPerformAction(button, action as CFString)
            wait(0.8)
            let menus = find(button, where: { text($0, "AXRole") == "AXMenu" })
                + find(window, where: { text($0, "AXRole") == "AXMenu" })
                + children(app).filter { text($0, "AXRole") == "AXMenu" }
            let items = menus.first.map { children($0).map { text($0, "AXTitle") } } ?? []
            print("  \(action): \(result.rawValue), \(menus.count) menus, \(items.prefix(6))")
            // Escape closes it, if it's there.
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: isDown)
                if menus.isEmpty { event?.postToPid(process) } else { event?.post(tap: .cghidEventTap) }
            }
            wait(0.5)
        }
    }
}

show("the first window")
openMenus()
guard CommandLine.arguments.count > 2 else { exit(0) }
if let window = window(),
    let tile = find(window, where: { text($0, "AXIdentifier") == "map" }).first.flatMap({ children($0).last })
{
    print("\ntile \(describe(tile))")
    print("press it: \(AXUIElementPerformAction(tile, "AXPress" as CFString).rawValue)")
    wait(0.5)
}
for tab in ["Largest", "Clean Up", "Info", "Kinds"] {
    guard let window = window() else { break }
    let button = find(window) { text($0, "AXRole") == "AXRadioButton" && [text($0, "AXTitle"), text($0, "AXDescription")].contains(tab) }
    print("\n\(tab): \(button.first.map { AXUIElementPerformAction($0, "AXPress" as CFString).rawValue }.map(String.init) ?? "no tab")")
    wait(1.5)
    show(tab)
}
openMenus()
if let bar = get(app, "AXMenuBar") {
    let settings = find(bar as! AXUIElement) { text($0, "AXTitle").hasPrefix("Settings") }
    print("\nsettings: \(settings.first.map { AXUIElementPerformAction($0, "AXPress" as CFString).rawValue }.map(String.init) ?? "no item")")
    wait(2)
    show("settings")
}
print("done")
