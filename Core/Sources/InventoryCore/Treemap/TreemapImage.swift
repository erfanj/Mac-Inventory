import Foundation

/// A treemap drawn by the CPU. Used for exporting, for tests, and where no GPU is available.
public struct TreemapImage: Sendable {
    public let width: Int
    public let height: Int
    /// Red, green, blue and alpha for each pixel, row by row from the top, in sRGB.
    public private(set) var pixels: [UInt8]

    public init(layout: TreemapLayout, tree: FileTree, dark: Bool, shading: TreemapShading? = nil) {
        let (width, height) = (layout.width, layout.height)
        let shading = shading ?? .standard(dark: dark)
        let colors = tree.kinds.map { Self.linear($0.category.color(dark: dark)) }
        let encode = Self.encodingTable

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeMutableBufferPointer { pixels in
            func fill(_ rect: TreemapRect, _ color: RGBColor) {
                for y in Int(rect.minY)..<Int(rect.maxY) {
                    for offset in stride(from: (y * width + Int(rect.minX)) * 4, to: (y * width + Int(rect.maxX)) * 4, by: 4) {
                        pixels[offset] = UInt8(color.red * 255 + 0.5)
                        pixels[offset + 1] = UInt8(color.green * 255 + 0.5)
                        pixels[offset + 2] = UInt8(color.blue * 255 + 0.5)
                    }
                }
            }
            fill(TreemapRect(minX: 0, minY: 0, maxX: Float(width), maxY: Float(height)), shading.background)
            for cell in layout.cells {
                let rect = cell.rect
                if cell.role == .folder {
                    if let color = shading.folderColor(cell) { fill(rect, color) }
                    continue
                }
                let color = colors[Int(cell.tint)]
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

    static func linear(_ color: RGBColor) -> SIMD3<Float> {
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
