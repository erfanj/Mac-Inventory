// Prints whether the system asks for less motion, and how a display link announces its frames.
import AppKit

final class LinkedView: NSView {
    private var link: CADisplayLink?
    private var count = 0

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link = displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let times = [link.timestamp - now, link.targetTimestamp - now, link.duration].map { "\(($0 * 10_000).rounded() / 10) ms" }
        print("last frame \(times[0]), next frame \(times[1]), duration \(times[2])")
        count += 1
        if count == 6 { exit(0) }
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
print("Reduce Motion:", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(
    contentRect: CGRect(x: 200, y: 200, width: 200, height: 200), styleMask: .titled, backing: .buffered, defer: false)
window.contentView = LinkedView()
window.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
    print("Not enough frames. Visible: \(window.occlusionState.contains(.visible)), screen: \(window.screen?.localizedName ?? "none")")
    exit(0)
}
app.run()
