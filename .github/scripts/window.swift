// Temporary. Finds the app's window, and clicks in it: window id | window click X Y | window double X Y | window move X Y
import CoreGraphics
import Foundation

let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
let window = windows.first { $0["kCGWindowOwnerName"] as? String == "Mac Inventory" && $0["kCGWindowLayer"] as? Int == 0 }!
let bounds = CGRect(dictionaryRepresentation: window["kCGWindowBounds"] as! CFDictionary)!
let arguments = CommandLine.arguments
if arguments[1] == "id" {
    print(window["kCGWindowNumber"]!)
} else {
    let point = CGPoint(x: bounds.minX + Double(arguments[2])!, y: bounds.minY + Double(arguments[3])!)
    func post(_ type: CGEventType, _ clicks: Int64) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
        event.setIntegerValueField(.mouseEventClickState, value: clicks)
        event.post(tap: .cghidEventTap)
        usleep(40_000)
    }
    post(.mouseMoved, 0)
    for click in 0..<["move": 0, "click": 1, "double": 2][arguments[1]]! {
        post(.leftMouseDown, Int64(click + 1))
        post(.leftMouseUp, Int64(click + 1))
    }
}
