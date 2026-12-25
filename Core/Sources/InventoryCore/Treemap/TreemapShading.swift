/// How a treemap surface is lit.
///
/// The GPU renderer uses the same formula and gets its constants from here. A flat surface shows exactly the
/// category's colour, so tiles match the colours in the list next to the treemap.
public struct TreemapShading: Sendable, Hashable {
    /// Direction to the light. Has length 1.
    public var light: SIMD3<Float>
    /// Brightness of a surface that faces away from the light.
    public var ambient: Float
    /// How much white is added where the surface faces the light.
    public var highlight: Float
    /// Colour between the outermost folders.
    public var background: RGBColor
    /// Colour of titles and gaps, for folders one, two and three levels down.
    public var folders: [RGBColor]

    public static func standard(dark: Bool) -> TreemapShading {
        TreemapShading(
            light: normalized(SIMD3(-0.42, -0.58, 1)), ambient: dark ? 0.08 : 0.12, highlight: dark ? 3.5 : 4.5,
            background: RGBColor(hex: dark ? 0x1B1B1D : 0xF4F4F6),
            folders: (dark ? [0x2D2D31, 0x3A3A3F, 0x47474D] : [0xE2E3E9, 0xD3D5DD, 0xC5C8D2]).map(RGBColor.init(hex:)))
    }

    /// The flat colour behind a folder's contents. Nil if all of it is covered.
    public func folderColor(_ cell: TreemapCell) -> RGBColor? {
        cell.role == .folder && (1...folders.count).contains(Int(cell.depth)) ? folders[Int(cell.depth) - 1] : nil
    }

    private static func normalized(_ v: SIMD3<Float>) -> SIMD3<Float> { v / (v * v).sum().squareRoot() }

    /// Lights a colour given in linear light, for a surface with the given slopes.
    @inline(__always)
    func shade(_ color: SIMD3<Float>, slopeX: Float, slopeY: Float) -> SIMD3<Float> {
        // Light wraps around the surface ("half Lambert"), so that even the steepest parts still have shape.
        let length = (slopeX * slopeX + slopeY * slopeY + 1).squareRoot()
        let facing = 0.5 + 0.5 * (-slopeX * light.x - slopeY * light.y + light.z) / length
        let flat = 0.5 + 0.5 * light.z
        let brightness = ambient + (1 - ambient) * (facing * facing) / (flat * flat)
        // Squaring makes the highlight fade in smoothly instead of starting with a visible edge.
        let glow = max(0, brightness - 1)
        return color * brightness + SIMD3<Float>(repeating: glow * glow * highlight)
    }
}
