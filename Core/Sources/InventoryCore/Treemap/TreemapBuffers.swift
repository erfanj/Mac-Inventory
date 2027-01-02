#if canImport(Metal)
import CoreGraphics
import CoreVideo
import IOSurface
import Metal

/// The memory that the pictures of one view are drawn into. While one is on screen, the next one can be drawn.
///
/// `CAMetalLayer` brings its own, but when the window server is slow to give them back, it blocks the main thread for
/// up to a second. After that, old tiles could stay on screen under new labels (seen on macOS 27.0). The contents of an
/// ordinary layer always change together with the layers around it.
@MainActor
public final class TreemapBuffers {
    private let device: MTLDevice
    /// The latest one is at the end.
    private var textures: [MTLTexture] = []

    public init(device: MTLDevice) { self.device = device }

    /// Memory for the next picture. Its `iosurface` can be the contents of a layer.
    ///
    /// Returns nil if the window server still needs all that there is.
    public func next(width: Int, height: Int) -> MTLTexture? {
        if let last = textures.last, last.width != width || last.height != height { textures = [] }
        // The window server may not know about the latest one yet, and still show the one before.
        let free = textures.dropLast(2).firstIndex { $0.iosurface.map { !IOSurfaceIsInUse($0) } ?? true }
        if let free {
            textures.append(textures.remove(at: free))
        } else if textures.count < 4, let new = makeTexture(width: width, height: height) {
            textures.append(new)
        } else {
            return nil
        }
        return textures.last
    }

    /// Frees the memory. What's on screen stays there for as long as a layer shows it.
    public func removeAll() { textures = [] }

    private func makeTexture(width: Int, height: Int) -> MTLTexture? {
        let properties: [CFString: Any] = [
            kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4,
            kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
        ]
        guard let surface = IOSurfaceCreate(properties as CFDictionary) else { return nil }
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, CGColorSpace.sRGB)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: TreemapRenderer.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        return device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0)
    }
}
#endif
