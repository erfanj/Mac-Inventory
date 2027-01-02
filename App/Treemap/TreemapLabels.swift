import AppKit
import InventoryCore

/// The text on the map: titles of large folders, and names of large files.
///
/// Labels travel with their tile during a transition. Their text is only drawn again when it changes.
@MainActor
final class TreemapLabels {
    /// What people have chosen in System Settings.
    struct Look {
        var isDark: Bool
        var hasMoreContrast: Bool
    }

    /// In points.
    static let titleHeight: CGFloat = 20

    let layer = CALayer()
    /// Labels on tiles that are shown now, by the key of their cell.
    private var labels: [UInt64: Label] = [:]
    /// Labels that are fading out.
    private var leaving: [Label] = []

    func removeAll() {
        for label in Array(labels.values) + leaving { label.layer.removeFromSuperlayer() }
        labels = [:]
        leaving = []
    }

    func update(
        from old: TreemapLayout, to picture: TreemapRenderer.Picture, transition: TreemapTransition,
        content: TreemapNSView.Content, look: Look, scale: CGFloat
    ) {
        let new = picture.layout
        finishTransition()
        var previous = labels
        labels = [:]
        for (position, tile) in transition.tiles[transition.staying].enumerated().dropFirst() {
            let cell = new.cells[position]
            let frame = CGRect(cell.rect, scale: scale)
            let isTitle = cell.titleHeight > 0
            guard isTitle || cell.role == .item && frame.width >= 74 && frame.height >= 38 else { continue }

            let existing = previous.removeValue(forKey: new.keys[position])
            let label = existing ?? Label()
            if existing == nil { layer.addSublayer(label.layer) }
            labels[new.keys[position]] = label
            label.show(
                name: content.tree.name(of: cell.node),
                size: content.coloring.amount(of: cell.node, in: content.tree, metric: content.options.metric),
                style: isTitle ? .title(look) : style(ofTile: position, in: picture, of: content.tree, look: look),
                width: frame.width, scale: scale)
            label.move(from: CGRect(tile.from, scale: scale), to: frame, change: existing == nil ? .appears : .moves)
        }

        // The rest goes, either together with its tile or because the tile has become too small.
        guard !previous.isEmpty else { return }
        for tile in transition.tiles {
            let key = (tile.change == .leaves ? old : new).keys[tile.cell]
            guard let label = previous.removeValue(forKey: key) else { continue }
            label.move(from: CGRect(tile.from, scale: scale), to: CGRect(tile.to, scale: scale), change: .leaves)
            leaving.append(label)
        }
        for label in previous.values { label.layer.removeFromSuperlayer() }
    }

    func place(at progress: CGFloat) {
        for label in labels.values { label.place(at: progress) }
        for label in leaving { label.place(at: progress) }
    }

    /// Cleans up when everything has arrived.
    func finishTransition() {
        for label in leaving { label.layer.removeFromSuperlayer() }
        leaving = []
    }

    private func style(
        ofTile position: Int, in picture: TreemapRenderer.Picture, of tree: FileTree, look: Look
    ) -> Label.Style {
        // Space without files is drawn in the colours of folders, and never dimmed.
        if tree[picture.layout.cells[position].node].flags.contains(.synthetic) { return .plain(look) }
        let isDimmed = !picture.emphasis.isEmpty && picture.emphasis[position] == 0
        return isDimmed ? .dimmed(look) : .onColor(picture.colors[position], look)
    }
}

/// A name and a size, side by side in a title or one below the other on a tile.
@MainActor
private final class Label {
    struct Style {
        var isTitle = false
        var white: CGFloat
        var hasShadow = false
        /// How strong the name and the size are.
        var alpha: (name: CGFloat, size: CGFloat)

        static func title(_ look: TreemapLabels.Look) -> Style {
            Style(isTitle: true, white: look.isDark ? 1 : 0, alpha: look.hasMoreContrast ? (1, 0.8) : (0.9, 0.6))
        }

        static func plain(_ look: TreemapLabels.Look) -> Style {
            Style(white: look.isDark ? 1 : 0, alpha: look.hasMoreContrast ? (1, 0.9) : (0.9, 0.75))
        }

        /// Dimmed tiles almost have the colour of the background, whatever colour they had before.
        static func dimmed(_ look: TreemapLabels.Look) -> Style {
            Style(white: look.isDark ? 1 : 0, alpha: look.hasMoreContrast ? (0.75, 0.7) : (0.55, 0.45))
        }

        /// White looks best on strong colours. On light ones, it would be hard to read. Where white has a contrast of
        /// 4.6, black has the same.
        static func onColor(_ color: SRGBColor, _ look: TreemapLabels.Look) -> Style {
            let isWhite = 1.05 / (color.luminance + 0.05) >= (look.hasMoreContrast ? 4.6 : 2.9)
            return Style(
                white: isWhite ? 1 : 0, hasShadow: isWhite, alpha: look.hasMoreContrast ? (1, 0.9) : (0.9, 0.75))
        }
    }

    private static let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    private static let nameFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private static let sizeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    let layer = CALayer()
    private let name = TextLayer()
    private let size = TextLayer()
    private var isTitle = false
    private var from = CGRect.zero
    private var to = CGRect.zero
    private var change = TreemapTransition.Change.appears

    init() {
        layer.masksToBounds = true
        layer.addSublayer(name)
        layer.addSublayer(size)
    }

    func show(name nameText: String, size sizeText: String, style: Style, width: CGFloat, scale: CGFloat) {
        isTitle = style.isTitle
        name.show(
            nameText, font: isTitle ? Self.titleFont : Self.nameFont, white: style.white, alpha: style.alpha.name,
            hasShadow: style.hasShadow, scale: scale)
        size.show(
            sizeText, font: Self.sizeFont, white: style.white, alpha: style.alpha.size, hasShadow: style.hasShadow,
            scale: scale)
        let room = isTitle ? width - 18 : width - 12
        let roomForName = isTitle ? room - size.naturalSize.width - 10 : room
        // If there isn't enough room for both, the name is more important.
        size.isHidden = roomForName < min(name.naturalSize.width, 60) || size.naturalSize.width > room
        name.width = max(0, min(name.naturalSize.width, size.isHidden ? room : roomForName))
    }

    func move(from: CGRect, to: CGRect, change: TreemapTransition.Change) {
        (self.from, self.to, self.change) = (from, to, change)
    }

    func place(at progress: CGFloat) {
        layer.frame = from.moved(towards: to, by: progress)
        layer.opacity =
            switch change {
            case .moves: 1
            case .appears: Float(max(0, progress * 2 - 1))
            case .leaves: Float(max(0, 1 - progress * 2.5))
            }
        let (width, height) = (layer.bounds.width, layer.bounds.height)
        if isTitle {
            let top = (TreemapLabels.titleHeight - name.bounds.height) / 2 + 0.5
            name.frame.origin = CGPoint(x: 9, y: top)
            size.frame.origin = CGPoint(x: width - 9 - size.bounds.width, y: top)
        } else {
            let textHeight = name.bounds.height + (size.isHidden ? 0 : size.bounds.height)
            let top = (height - textHeight) / 2
            name.frame.origin = CGPoint(x: (width - name.bounds.width) / 2, y: top)
            size.frame.origin = CGPoint(x: (width - size.bounds.width) / 2, y: top + name.bounds.height)
        }
        // While text moves, nobody sees whether it's sharp.
        if progress == 1 || from == to { for text in [name, size] { moveToWholePixels(text) } }
    }

    /// Text that begins in the middle of a pixel would be blurred.
    private func moveToWholePixels(_ text: TextLayer) {
        let scale = text.contentsScale
        // Halves go up, even if they aren't exact.
        func rounded(_ place: CGFloat) -> CGFloat { (place * scale - 0.25).rounded() / scale }
        let place = CGPoint(x: layer.frame.minX + text.frame.minX, y: layer.frame.minY + text.frame.minY)
        text.frame.origin.x += rounded(place.x) - place.x
        text.frame.origin.y += rounded(place.y) - place.y
    }
}

/// A line of text that is shortened in the middle if there isn't enough room.
private final class TextLayer: CALayer {
    private struct Content: Equatable {
        var text: String
        var font: NSFont
        var white: CGFloat
        var alpha: CGFloat
        var hasShadow: Bool
        var scale: CGFloat
    }

    private(set) var naturalSize = CGSize.zero
    private var content: Content?
    private var text = NSAttributedString()

    var width: CGFloat {
        get { bounds.width }
        set {
            guard newValue != bounds.width else { return }
            bounds.size.width = newValue
            setNeedsDisplay()
        }
    }

    func show(_ string: String, font: NSFont, white: CGFloat, alpha: CGFloat, hasShadow: Bool, scale: CGFloat) {
        let new = Content(text: string, font: font, white: white, alpha: alpha, hasShadow: hasShadow, scale: scale)
        guard new != content else { return }
        content = new
        contentsScale = scale

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor(white: white, alpha: alpha), .paragraphStyle: paragraph,
        ]
        if hasShadow {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(white: 0, alpha: 0.4)
            shadow.shadowBlurRadius = 2
            shadow.shadowOffset = NSSize(width: 0, height: -0.5)
            attributes[.shadow] = shadow
        }
        text = NSAttributedString(string: string, attributes: attributes)
        let size = text.size()
        naturalSize = CGSize(width: size.width.rounded(.up) + 1, height: size.height.rounded(.up))
        bounds.size = naturalSize
        setNeedsDisplay()
    }

    /// Without this, Core Animation would fade from the old text to the new one.
    override func action(forKey event: String) -> (any CAAction)? { nil }

    override func draw(in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: contentsAreFlipped())
        text.draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
    }
}

extension SRGBColor {
    /// How bright the colour looks, from 0 to 1.
    fileprivate var luminance: Double {
        func linear(_ value: Float) -> Double {
            value <= 0.04045 ? Double(value) / 12.92 : pow((Double(value) + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
