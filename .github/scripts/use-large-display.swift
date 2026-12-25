// The runner's virtual display is tiny. This switches it to a mode that fits the app's window, sharp if possible.
import CoreGraphics

let display = CGMainDisplayID()
let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? [])
    .filter { $0.isUsableForDesktopGUI() }
print(Set(modes.map { "\($0.width)x\($0.height)@\($0.pixelWidth / max($0.width, 1))x" }).sorted().joined(separator: " "))

func score(_ mode: CGDisplayMode) -> Int {
    let isLargeEnough = mode.width >= 1400 && mode.height >= 860 && mode.width <= 2100
    let isSharp = mode.pixelWidth > mode.width
    return (isLargeEnough ? 4_000_000 : 0) + (isSharp ? 2_000_000 : 0) + (isLargeEnough ? -mode.width : mode.width)
}
if let best = modes.max(by: { score($0) < score($1) }) {
    var configuration: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&configuration)
    CGConfigureDisplayWithDisplayMode(configuration, display, best, nil)
    let error = CGCompleteDisplayConfiguration(configuration, .permanently)
    print("Now \(best.width)x\(best.height), \(best.pixelWidth) pixels wide, error \(error.rawValue)")
}
