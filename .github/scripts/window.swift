// Temporary. Prints the numbers of all windows of an app, front to back: window APP
import CoreGraphics

let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for window in windows where window["kCGWindowOwnerName"] as? String == CommandLine.arguments[1] {
    let bounds = window["kCGWindowBounds"] as! [String: Double]
    if window["kCGWindowLayer"] as? Int == 0, bounds["Width"]! > 100, bounds["Height"]! > 100 { print(window["kCGWindowNumber"]!) }
}
