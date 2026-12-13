#if os(iOS)
import SwiftUI
import MetalKit
import CoreImage

/// Draws the retouched frames on screen with Metal (fast, full resolution).
final class PreviewRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    weak var view: MTKView?

    private let context: CIContext
    private let queue: MTLCommandQueue
    private let lock = NSLock()
    private var image: CIImage?
    private var mirrored = false
    private var drawPending = false
    private let displaySpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(processor: BeautyProcessor) {
        device = processor.device
        context = processor.context
        queue = processor.device.makeCommandQueue()!
        super.init()
    }

    func push(_ newImage: CIImage, mirrored newMirrored: Bool) {
        lock.lock()
        image = newImage
        mirrored = newMirrored
        let alreadyPending = drawPending
        drawPending = true
        lock.unlock()
        guard !alreadyPending else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.drawPending = false
            self.lock.unlock()
            self.view?.draw()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        lock.lock()
        let img = image
        let mirror = mirrored
        lock.unlock()
        guard let img, let drawable = view.currentDrawable, let commandBuffer = queue.makeCommandBuffer() else { return }

        let ds = view.drawableSize
        let e = img.extent
        // The preview box is exactly 9:16, so this shows the full recorded frame.
        let s = min(ds.width / e.width, ds.height / e.height)
        var t = CGAffineTransform(a: s, b: 0, c: 0, d: s,
                                  tx: (ds.width - e.width * s) / 2 - e.minX * s,
                                  ty: (ds.height - e.height * s) / 2 - e.minY * s)
        if mirror {
            t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: ds.width, ty: 0))
        }
        let full = CGRect(origin: .zero, size: ds)
        let out = img.transformed(by: t).composited(over: CIImage(color: .black).cropped(to: full)).cropped(to: full)

        let destination = CIRenderDestination(width: Int(ds.width), height: Int(ds.height),
                                              pixelFormat: view.colorPixelFormat,
                                              commandBuffer: commandBuffer,
                                              mtlTextureProvider: { drawable.texture })
        destination.colorSpace = nil
        _ = try? context.startTask(toRender: out, to: destination)
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

struct CameraPreview: UIViewRepresentable {
    let renderer: PreviewRenderer

    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: renderer.device)
        v.framebufferOnly = false
        v.colorPixelFormat = .bgra8Unorm
        v.isPaused = true
        v.enableSetNeedsDisplay = false
        v.delegate = renderer
        v.backgroundColor = .black
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        renderer.view = v
        return v
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}

#endif
