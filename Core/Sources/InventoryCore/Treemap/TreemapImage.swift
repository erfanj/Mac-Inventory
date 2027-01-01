import Foundation

/// A treemap drawn by the CPU. The app draws with the GPU. This is for the command line tool, and for checking
/// that the GPU gets it right.
public struct TreemapImage: Sendable {
    public let width: Int
    public let height: Int
    /// Red, green, blue and alpha for each pixel, row by row from the top, in sRGB.
    public private(set) var pixels: [UInt8]

    public init(layout: TreemapLayout, colors: TreemapColors, dark: Bool, shading: TreemapShading? = nil) {
        let (width, height) = (layout.width, layout.height)
        let shading = shading ?? .standard(dark: dark)
        let palette = colors.palette.map(Self.linear)
        let encode = Self.encodingTable

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeMutableBufferPointer { pixels in
            func fill(_ rect: TreemapRect, _ color: SRGBColor, radius: Float = 0, isStriped: Bool = false) {
                let bytes = SIMD3(color.red, color.green, color.blue) * 255
                for y in Int(rect.minY)..<Int(rect.maxY) {
                    for x in Int(rect.minX)..<Int(rect.maxX) {
                        var bytes = bytes
                        if isStriped, (x + y) / 8 % 2 == 0 { bytes *= TreemapShading.stripeBrightness }
                        let coverage = Self.coverage(x: Float(x) + 0.5, y: Float(y) + 0.5, rect, radius: radius)
                        let offset = (y * width + x) * 4
                        for channel in 0..<3 {
                            let below = Float(pixels[offset + channel])
                            pixels[offset + channel] = UInt8(below + (bytes[channel] - below) * coverage + 0.5)
                        }
                    }
                }
            }
            fill(TreemapRect(minX: 0, minY: 0, maxX: Float(width), maxY: Float(height)), shading.background)
            for (index, cell) in layout.cells.enumerated() {
                guard let appearance = shading.appearance(of: cell) else { continue }
                var rect = cell.rect
                if appearance.style != .cushion {
                    rect.inset(by: cell.inset)
                    fill(rect, appearance.color, radius: cell.cornerRadius, isStriped: appearance.style == .striped)
                    continue
                }
                let color = palette[Int(colors.positions[index])]
                let stepX = (cell.slopes[1] - cell.slopes[0]) / rect.width
                let stepY = (cell.slopes[3] - cell.slopes[2]) / rect.height
                for y in Int(rect.minY)..<Int(rect.maxY) {
                    let slopeY = cell.slopes[2] + stepY * (Float(y) + 0.5 - rect.minY)
                    for x in Int(rect.minX)..<Int(rect.maxX) {
                        let slopeX = cell.slopes[0] + stepX * (Float(x) + 0.5 - rect.minX)
                        let lit = shading.shade(color, slopeX: slopeX, slopeY: slopeY)
                        let offset = (y * width + x) * 4
                        pixels[offset] = encode[Int(min(max(lit.x, 0), 1) * 4095)]
                        pixels[offset + 1] = encode[Int(min(max(lit.y, 0), 1) * 4095)]
                        pixels[offset + 2] = encode[Int(min(max(lit.z, 0), 1) * 4095)]
                    }
                }
            }
        }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// How much of a pixel is inside a rounded rectangle.
    private static func coverage(x: Float, y: Float, _ rect: TreemapRect, radius: Float) -> Float {
        guard radius > 0 else { return 1 }
        let dx = abs(x - (rect.minX + rect.maxX) / 2) - rect.width / 2 + radius
        let dy = abs(y - (rect.minY + rect.maxY) / 2) - rect.height / 2 + radius
        let outside = (max(dx, 0) * max(dx, 0) + max(dy, 0) * max(dy, 0)).squareRoot()
        return min(max(0.5 - (outside + min(max(dx, dy), 0) - radius), 0), 1)
    }

    static func linear(_ color: SRGBColor) -> SIMD3<Float> {
        func decode(_ value: Float) -> Float {
            value <= 0.04045 ? value / 12.92 : Float(pow((Double(value) + 0.055) / 1.055, 2.4))
        }
        return SIMD3(decode(color.red), decode(color.green), decode(color.blue))
    }

    private static let encodingTable: [UInt8] = (0..<4096).map { index in
        let value = (Double(index) + 0.5) / 4096
        let encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
        return UInt8(min(max(encoded * 255 + 0.5, 0), 255))
    }
}
