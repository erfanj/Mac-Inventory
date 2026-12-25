#if canImport(Metal)
import Foundation
import IOSurface
import Metal
import OSLog
import QuartzCore

/// Draws treemaps with the GPU.
///
/// Every tile is one instance of a rectangle that carries its place before and after a transition, so animating
/// thousands of tiles only takes a new value for `progress` in each frame.
@MainActor
public final class TreemapRenderer {
    public static let pixelFormat = MTLPixelFormat.bgra8Unorm

    /// Everything about a treemap that stays the same from frame to frame.
    public struct Scene {
        fileprivate let buffer: MTLBuffer?
        fileprivate let count: Int
        /// The tiles that are left when the transition is over.
        fileprivate let staying: Range<Int>
        fileprivate let shading: TreemapShading
    }

    /// A layout with what's needed to colour it.
    public struct Picture {
        public var layout: TreemapLayout
        public var kinds: [FileKind]
        /// For each cell, 1 if it's shown normally and 0 if it's dimmed. Empty if none are dimmed.
        public var emphasis: [Float]

        public init(layout: TreemapLayout, kinds: [FileKind], emphasis: [Float] = []) {
            self.layout = layout
            self.kinds = kinds
            self.emphasis = emphasis
        }
    }

    public let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    public init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        self.queue = queue
        // Compiled when the app runs, because Xcode only builds shaders after a separate download.
        let library = try device.makeLibrary(source: treemapShaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "tileVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "tileFragment")
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = Self.pixelFormat
        target.isBlendingEnabled = true
        target.sourceRGBBlendFactor = .one
        target.sourceAlphaBlendFactor = .one
        target.destinationRGBBlendFactor = .oneMinusSourceAlpha
        target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    // MARK: Preparing

    public func makeScene(_ transition: TreemapTransition, from old: Picture, to new: Picture, dark: Bool) -> Scene {
        let shading = TreemapShading.standard(dark: dark)
        let categoryColors = FileCategory.allCases.map { TreemapImage.linear($0.color(dark: dark)) }

        func look(_ index: Int, in picture: Picture) -> Look? {
            let cell = picture.layout.cells[index]
            guard let appearance = shading.appearance(of: cell) else { return nil }
            if appearance.style == .cushion {
                let color = categoryColors[Int(picture.kinds[Int(cell.tint)].category.rawValue)]
                let emphasis = picture.emphasis.isEmpty ? 1 : picture.emphasis[index]
                return Look(style: .cushion, color: SIMD4(color, 0), inset: 0, emphasis: emphasis)
            }
            let color = SIMD4(TreemapImage.linear(appearance.color), cell.cornerRadius)
            return Look(style: appearance.style, color: color, inset: cell.inset, emphasis: 1)
        }

        func instance(_ tile: TreemapTransition.Tile) -> Instance? {
            let after = look(tile.cell, in: tile.change == .leaves ? old : new)
            let before = tile.oldCell.map { look($0, in: old) } ?? after
            // A folder may only be visible on one side, because its depth changes when zooming.
            guard let start = before ?? after, let end = after ?? before else { return nil }
            return Instance(
                from: tile.from.vector + SIMD4(1, 1, -1, -1) * start.inset,
                to: tile.to.vector + SIMD4(1, 1, -1, -1) * end.inset,
                fromSlopes: tile.fromSlopes, toSlopes: tile.toSlopes, fromColor: start.color, toColor: end.color,
                emphasis: SIMD2(start.emphasis, end.emphasis), style: end.style.rawValue,
                change: UInt32(tile.change.rawValue))
        }

        var instances = ContiguousArray<Instance>()
        instances.reserveCapacity(transition.tiles.count)
        var staying = 0..<0
        for (index, tile) in transition.tiles.enumerated() {
            if index == transition.staying.lowerBound { staying = instances.count..<instances.count }
            if let instance = instance(tile) { instances.append(instance) }
            if index == transition.staying.upperBound - 1 { staying = staying.lowerBound..<instances.count }
        }
        let buffer = instances.withUnsafeBytes { bytes in
            bytes.isEmpty ? nil : device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count)
        }
        return Scene(buffer: buffer, count: instances.count, staying: staying, shading: shading)
    }

    // MARK: Drawing

    /// Draws into a layer. The picture appears together with other changes made in the same Core Animation
    /// transaction, which keeps labels and window resizing in step with it.
    ///
    /// - Parameter progress: How far the transition is, from 0 to 1.
    /// - Returns: Whether it worked. It doesn't if all of the layer's buffers are still in use.
    public func draw(_ scene: Scene, progress: Float, scale: Float, in layer: CAMetalLayer) -> Bool {
        let start = CACurrentMediaTime()  // TEMP
        guard let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return false }
        let surface = drawable.texture.iosurface.map { (IOSurfaceGetID($0), IOSurfaceIsInUse($0)) } ?? (0, false)
        let wait = CACurrentMediaTime() - start
        encode(scene, progress: progress, scale: scale, to: drawable.texture, with: commands)
        commands.addCompletedHandler { @Sendable commands in
            let time = CACurrentMediaTime() - start
            logger.debug("TEMP surface \(surface.0), in use: \(surface.1), waited \(wait * 1000) ms, done after \(time * 1000) ms")
            guard let error = commands.error else { return }
            logger.error("The GPU couldn't draw the map: \(error.localizedDescription, privacy: .public)")
        }
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
        return true
    }

    /// Draws into memory and returns blue, green, red and alpha for each pixel.
    func image(of scene: Scene, progress: Float, scale: Float, width: Int, height: Int) -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let texture = device.makeTexture(descriptor: descriptor), let commands = queue.makeCommandBuffer() else {
            return bytes
        }
        encode(scene, progress: progress, scale: scale, to: texture, with: commands)
        commands.commit()
        commands.waitUntilCompleted()
        texture.getBytes(
            &bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }

    private func encode(
        _ scene: Scene, progress: Float, scale: Float, to texture: MTLTexture, with commands: MTLCommandBuffer
    ) {
        let shading = scene.shading
        let pass = MTLRenderPassDescriptor()
        let target = pass.colorAttachments[0]!
        target.texture = texture
        target.loadAction = .clear
        target.storeAction = .store
        target.clearColor = MTLClearColor(
            red: Double(shading.background.red), green: Double(shading.background.green),
            blue: Double(shading.background.blue), alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let buffer = scene.buffer {
            var frame = Frame(
                light: SIMD4(shading.light, shading.ambient),
                backdrop: SIMD4(TreemapImage.linear(shading.background), shading.highlight),
                size: SIMD2(Float(texture.width), Float(texture.height)), progress: progress,
                stripeWidth: 4 * scale)
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
            let tiles = progress >= 1 ? scene.staying : 0..<scene.count
            if !tiles.isEmpty {
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: tiles.count,
                    baseInstance: tiles.lowerBound)
            }
        }
        encoder.endEncoding()
    }

    private struct Look {
        var style: TreemapShading.Style
        var color: SIMD4<Float>
        var inset: Float
        var emphasis: Float
    }

    /// Has to match `Tile` in the shader.
    private struct Instance {
        var from: SIMD4<Float>
        var to: SIMD4<Float>
        var fromSlopes: SIMD4<Float>
        var toSlopes: SIMD4<Float>
        var fromColor: SIMD4<Float>
        var toColor: SIMD4<Float>
        var emphasis: SIMD2<Float>
        var style: UInt32
        var change: UInt32
    }

    /// Has to match `Frame` in the shader.
    private struct Frame {
        var light: SIMD4<Float>
        var backdrop: SIMD4<Float>
        var size: SIMD2<Float>
        var progress: Float
        var stripeWidth: Float
    }
}

extension TreemapRect {
    fileprivate var vector: SIMD4<Float> { SIMD4(minX, minY, maxX, maxY) }
}

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "InventoryCore", category: "map")

private let treemapShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Tile {
        float4 from;        // Left, top, right and bottom edge in pixels.
        float4 to;
        float4 fromSlopes;  // Slope of the surface at the left, right, top and bottom edge.
        float4 toSlopes;
        float4 fromColor;   // Linear red, green and blue, then the corner radius.
        float4 toColor;
        float2 emphasis;    // Before and after. 1 is normal, 0 is dimmed.
        uint style;         // 0 is a cushion, 1 is flat, 2 is striped.
        uint change;        // 0 moves, 1 appears, 2 leaves.
    };

    struct Frame {
        float4 light;       // Direction, then the brightness of what faces away from it.
        float4 backdrop;    // Linear colour that dimmed tiles fade to, then the strength of highlights.
        float2 size;
        float progress;
        float stripeWidth;
    };

    struct Varying {
        float4 position [[position]];
        float2 slope;
        float2 fromCenter;
        float2 halfSize [[flat]];
        float4 color [[flat]];  // Like in Tile.
        float emphasis [[flat]];
        float opacity [[flat]];
        uint style [[flat]];
    };

    vertex Varying tileVertex(
        uint corner [[vertex_id]], uint index [[instance_id]],
        const device Tile *tiles [[buffer(0)]], constant Frame &frame [[buffer(1)]])
    {
        const device Tile &tile = tiles[index];
        float t = frame.progress;
        float4 rect = mix(tile.from, tile.to, t);
        float4 slopes = mix(tile.fromSlopes, tile.toSlopes, t);
        float2 unit = float2(corner & 1, corner >> 1);
        float2 point = mix(rect.xy, rect.zw, unit);

        Varying out;
        out.position = float4(point / frame.size * float2(2, -2) + float2(-1, 1), 0, 1);
        out.slope = float2(mix(slopes.x, slopes.y, unit.x), mix(slopes.z, slopes.w, unit.y));
        out.halfSize = (rect.zw - rect.xy) / 2;
        out.fromCenter = (unit * 2 - 1) * out.halfSize;
        out.color = mix(tile.fromColor, tile.toColor, t);
        out.emphasis = mix(tile.emphasis.x, tile.emphasis.y, t);
        // New tiles are there before old ones start to fade, so the background never shines through.
        out.opacity = tile.change == 1 ? smoothstep(0.0, 0.4, t) : tile.change == 2 ? 1 - smoothstep(0.4, 1.0, t) : 1;
        out.style = tile.style;
        return out;
    }

    fragment float4 tileFragment(Varying in [[stage_in]], constant Frame &frame [[buffer(1)]])
    {
        float3 color = in.color.rgb;
        float opacity = in.opacity;
        if (in.style == 0) {
            // The same formula as in TreemapShading.shade.
            float facing = 0.5 + 0.5 * dot(normalize(float3(-in.slope, 1)), frame.light.xyz);
            float level = 0.5 + 0.5 * frame.light.z;
            float brightness = frame.light.w + (1 - frame.light.w) * (facing * facing) / (level * level);
            float glow = max(0.0, brightness - 1);
            color = saturate(color * brightness + glow * glow * frame.backdrop.w);
        }
        color = mix(frame.backdrop.rgb, color, mix(0.14, 1.0, in.emphasis));
        float3 encoded = select(1.055 * pow(color, 1 / 2.4) - 0.055, color * 12.92, color <= 0.0031308);

        float2 pixel = floor(in.position.xy);
        if (in.style == 2 && int((pixel.x + pixel.y) / frame.stripeWidth) % 2 == 0) {
            encoded *= \(TreemapShading.stripeBrightness);
        }
        float radius = in.color.w;
        if (in.style != 0 && radius > 0) {
            float2 corner = abs(in.fromCenter) - in.halfSize + radius;
            float distance = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - radius;
            opacity *= saturate(0.5 - distance);
        }
        if (in.style == 0) {
            // Noise of less than one step hides the bands that large smooth areas would otherwise show.
            float noise = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
            encoded += (noise - 0.5) / 255;
        }
        return float4(encoded * opacity, opacity);
    }
    """
#endif
