// Temporary probe: proves a Metal-backed SwiftUI window can render and be captured on the runner.
import AppKit
import Metal
import MetalKit
import SwiftUI

let shader = """
#include <metal_stdlib>
using namespace metal;
struct V { float4 p [[position]]; float2 s; };
vertex V vs(uint i [[vertex_id]], uint n [[instance_id]]) {
  float2 c = float2(i & 1, i >> 1);
  float2 o = float2(n % 8, n / 8) / 8.0;
  V v; float2 q = o + c / 8.0; v.p = float4(q.x * 2 - 1, 1 - q.y * 2, 0, 1);
  v.s = (c * 2 - 1) * 1.2; return v;
}
fragment float4 fs(V v [[stage_in]]) {
  float3 n = normalize(float3(v.s, 1)); float l = max(0.0, dot(n, normalize(float3(-1, -2, 5))));
  return float4(float3(0.25, 0.5, 0.95) * (0.35 + 0.75 * l), 1);
}
"""

final class R: NSObject, MTKViewDelegate {
  let q: MTLCommandQueue, p: MTLRenderPipelineState
  init(_ d: MTLDevice) throws {
    q = d.makeCommandQueue()!
    let t = Date(); let lib = try d.makeLibrary(source: shader, options: nil)
    print("runtime shader compile ms:", Date().timeIntervalSince(t) * 1000)
    let r = MTLRenderPipelineDescriptor()
    r.vertexFunction = lib.makeFunction(name: "vs"); r.fragmentFunction = lib.makeFunction(name: "fs")
    r.colorAttachments[0].pixelFormat = .bgra8Unorm
    p = try d.makeRenderPipelineState(descriptor: r)
  }
  func mtkView(_ v: MTKView, drawableSizeWillChange s: CGSize) {}
  func draw(in v: MTKView) {
    guard let d = v.currentDrawable, let rp = v.currentRenderPassDescriptor, let b = q.makeCommandBuffer(),
      let e = b.makeRenderCommandEncoder(descriptor: rp) else { print("no drawable"); return }
    e.setRenderPipelineState(p); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 64)
    e.endEncoding(); b.present(d); b.commit()
  }
}
struct Map: NSViewRepresentable {
  func makeCoordinator() -> R { try! R(MTLCreateSystemDefaultDevice()!) }
  func makeNSView(context: Context) -> MTKView {
    let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice()); v.delegate = context.coordinator; return v
  }
  func updateNSView(_ v: MTKView, context: Context) {}
}
struct Root: View {
  var body: some View {
    NavigationSplitView { List(0..<20) { Text("Row \($0)") }.navigationSplitViewColumnWidth(240) } detail: {
      ZStack(alignment: .bottom) {
        Map()
        if #available(macOS 26, *) { Text("Glass pill 12.4 GB").padding(12).glassEffect().padding() }
      }
    }
    .toolbar { Button("Zoom", systemImage: "plus.magnifyingglass") {} }
    .navigationTitle("Probe")
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
if let d = MTLCreateSystemDefaultDevice() {
  print("metal:", d.name, "apple7:", d.supportsFamily(.apple7), "mac2:", d.supportsFamily(.mac2), "metal3:", d.supportsFamily(.metal3))
} else { print("metal: NONE") }
print("screens:", NSScreen.screens.map { "\($0.frame.size) @\($0.backingScaleFactor)x \($0.maximumFramesPerSecond)Hz" })
let w = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 640), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
w.contentViewController = NSHostingController(rootView: Root()); w.setContentSize(NSSize(width: 1000, height: 640))
w.makeKeyAndOrderFront(nil); app.activate()
print("window:", w.windowNumber); fflush(stdout)
DispatchQueue.main.asyncAfter(deadline: .now() + 9) { exit(0) }
app.run()
