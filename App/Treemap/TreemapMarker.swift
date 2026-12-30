import AppKit

/// An outline around a tile.
@MainActor
final class TreemapMarker {
    enum Style { case selection, hover }

    let layer = CALayer()
    private let style: Style
    private var from = CGRect.zero
    private var to = CGRect.zero

    init(style: Style) {
        self.style = style
        layer.isHidden = true
        layer.borderColor = .white
        switch style {
        case .selection:
            // The shadow around the white line makes it stand out on light colours.
            layer.borderWidth = 3
            layer.shadowOpacity = 0.9
            layer.shadowRadius = 2.5
            layer.shadowOffset = .zero
        case .hover:
            layer.borderWidth = 1
            layer.backgroundColor = CGColor(gray: 1, alpha: 0.12)
        }
    }

    func show(from: CGRect, to: CGRect, radius: CGFloat) {
        (self.from, self.to) = (from, to)
        layer.cornerRadius = radius
        guard layer.isHidden else { return }
        layer.isHidden = false
        guard style == .hover else { return }
        // After zooming in, there can be a very large tile under the pointer. It shouldn't light up all at once.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.15
        layer.add(fade, forKey: "appear")
    }

    func hide() { layer.isHidden = true }

    func place(at progress: CGFloat) {
        if !layer.isHidden { layer.frame = from.moved(towards: to, by: progress) }
    }
}
