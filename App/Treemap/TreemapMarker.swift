import AppKit

/// An outline around a tile.
@MainActor
final class TreemapMarker {
    enum Style { case selection, hover }

    let layer = CALayer()
    private var from = CGRect.zero
    private var to = CGRect.zero

    init(style: Style) {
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
            layer.backgroundColor = CGColor(gray: 1, alpha: 0.18)
        }
    }

    func show(from: CGRect, to: CGRect, radius: CGFloat) {
        (self.from, self.to) = (from, to)
        layer.isHidden = false
        layer.cornerRadius = radius
    }

    func hide() { layer.isHidden = true }

    func place(at progress: CGFloat) {
        if !layer.isHidden { layer.frame = from.moved(towards: to, by: progress) }
    }
}
