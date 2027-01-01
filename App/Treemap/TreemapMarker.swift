import AppKit

/// Lights up the tile under the pointer.
@MainActor
final class HoverMarker {
    let layer = CALayer()

    init() {
        layer.isHidden = true
        layer.borderColor = .white
        layer.borderWidth = 1
        layer.backgroundColor = CGColor(gray: 1, alpha: 0.12)
    }

    func show(_ rect: CGRect, radius: CGFloat) {
        layer.frame = rect
        layer.cornerRadius = radius
        guard layer.isHidden else { return }
        layer.isHidden = false
        // After zooming in, there can be a very large tile under the pointer. It shouldn't light up all at once.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.15
        layer.add(fade, forKey: "appear")
    }

    func hide() { layer.isHidden = true }
}

/// Draws a white line around each selected tile.
///
/// There can be thousands of them. That's why all lines are one shape, and not a layer for each.
@MainActor
final class SelectionMarker {
    struct Tile: Equatable {
        /// Where it is before and after a transition.
        var from: CGRect
        var to: CGRect
        var radius: CGFloat
    }

    let layer = CAShapeLayer()
    private var tiles: [Tile] = []
    private var drawnProgress: CGFloat?

    private static let width: CGFloat = 3

    init() {
        layer.fillColor = .white
        // The shadow around the white lines makes them stand out on light colours.
        layer.shadowOpacity = 0.9
        layer.shadowRadius = 2.5
        layer.shadowOffset = .zero
    }

    func show(_ tiles: [Tile]) {
        guard tiles != self.tiles else { return }
        self.tiles = tiles
        drawnProgress = nil
    }

    func place(at progress: CGFloat) {
        guard progress != drawnProgress else { return }
        drawnProgress = progress
        let path = CGMutablePath()
        for tile in tiles {
            let rect = tile.from.moved(towards: tile.to, by: progress)
            // Something should be left of the smallest tiles.
            let width = min(Self.width, min(rect.width, rect.height) / 3)
            path.addRoundedRect(rect, radius: tile.radius)
            // The inner edge goes around the other way, which makes it a hole. Where lines lie on top of each other, like
            // those of a folder and of the only thing in it, they stay visible.
            path.addRoundedRect(rect.insetBy(dx: width, dy: width), radius: tile.radius - width, isReversed: true)
        }
        layer.path = path
    }
}

extension CGMutablePath {
    fileprivate func addRoundedRect(_ rect: CGRect, radius: CGFloat, isReversed: Bool = false) {
        let radius = max(0, min(radius, min(rect.width, rect.height) / 2))
        // Mirrored at its own centre, a rectangle looks the same, but its outline runs in the other direction.
        let mirrored = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.minX + rect.maxX, ty: 0)
        let transform = isReversed ? mirrored : .identity
        addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius, transform: transform)
    }
}
