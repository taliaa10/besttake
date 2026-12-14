#if os(iOS)
import CoreImage
import CoreGraphics
import Metal
import Vision

/// Live retouch on the GPU (Core Image on Metal).
/// Vision finds your face a few times a second; we draw a soft "skin mask" from it
/// with eyes, brows and lips cut out, so smoothing never touches them.
/// Inside the skin area, smoothing also backs off wherever there is real edge detail
/// (lashes, hairline, brow hairs), which keeps those sharp.
final class BeautyProcessor {
    let device: MTLDevice
    let context: CIContext
    static let outSize = CGSize(width: 1080, height: 1920)
    static let rec709 = CGColorSpace(name: CGColorSpace.itur_709)!

    private let visionQueue = DispatchQueue(label: "firsttake.vision", qos: .userInitiated)
    private let lock = NSLock()
    private var faceMask: CIImage?
    private var misses = 0
    private var visionBusy = false
    private var frameCounter = 0
    private let maskSize = CGSize(width: 270, height: 480)
    private lazy var visionPool: CVPixelBufferPool? = {
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 360,
            kCVPixelBufferHeightKey as String: 640,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        return pool
    }()

    init() {
        device = MTLCreateSystemDefaultDevice()!
        // No color conversion anywhere: the camera's own pixel values pass straight through
        // to the file, exactly like the Camera app. (Converting caused the washed-out look.)
        context = CIContext(mtlDevice: device, options: [
            .cacheIntermediates: false,
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull(),
            .name: "FirstTake"
        ])
    }

    // MARK: Face tracking

    /// Finds faces a few times a second on a small 360x640 copy of the upright frame,
    /// so the camera's own (large) frames are released right away.
    func trackFaces(in upright: CIImage) {
        frameCounter += 1
        guard frameCounter % 3 == 0 else { return }
        lock.lock()
        if visionBusy { lock.unlock(); return }
        visionBusy = true
        lock.unlock()

        guard let pool = visionPool else { lock.lock(); visionBusy = false; lock.unlock(); return }
        var small: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &small)
        guard let buffer = small else { lock.lock(); visionBusy = false; lock.unlock(); return }
        let e = upright.extent
        let scale = min(360 / e.width, 640 / e.height)
        let shrunk = upright
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: scale, y: scale)))
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = nil
        if let task = try? context.startTask(toRender: shrunk, to: destination) { _ = try? task.waitUntilCompleted() }

        visionQueue.async { [weak self] in
            guard let self else { return }
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
            try? handler.perform([request])
            let faces = Array((request.results ?? []).sorted { $0.boundingBox.width > $1.boundingBox.width }.prefix(3))
            let newMask = faces.isEmpty ? nil : self.drawMask(faces)

            self.lock.lock()
            if let newMask {
                self.faceMask = newMask
                self.misses = 0
            } else {
                self.misses += 1
                if self.misses > 4 { self.faceMask = nil }
            }
            self.visionBusy = false
            self.lock.unlock()
        }
    }

    func clearFaces() {
        lock.lock()
        faceMask = nil
        lock.unlock()
    }

    private func drawMask(_ faces: [VNFaceObservation]) -> CIImage? {
        let w = Int(maskSize.width), h = Int(maskSize.height)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        for face in faces {
            let box = VNImageRectForNormalizedRect(face.boundingBox, w, h)
            // Skin = your real face outline: the jawline Vision finds, closed over the top by a
            // forehead dome up to about the hairline. Then pulled in a little from the edge, so
            // smoothing never reaches the background, hair or pillow next to your face.
            let outline = skinOutline(face, box: box)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.addPath(outline)
            ctx.fillPath()
            ctx.setStrokeColor(gray: 0, alpha: 1)
            ctx.setLineWidth(box.width * 0.07)
            ctx.setLineJoin(.round)
            ctx.addPath(outline)
            ctx.strokePath()

            guard let lm = face.landmarks else { continue }
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.setStrokeColor(gray: 0, alpha: 1)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            let features: [(VNFaceLandmarkRegion2D?, CGFloat)] = [
                (lm.leftEye, 0.08), (lm.rightEye, 0.08),
                (lm.leftEyebrow, 0.07), (lm.rightEyebrow, 0.07),
                (lm.outerLips, 0.035)
            ]
            for (region, widthFactor) in features {
                guard let region, region.pointCount > 1 else { continue }
                let points = region.pointsInImage(imageSize: maskSize)
                let path = CGMutablePath()
                path.addLines(between: points)
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setLineWidth(box.width * widthFactor)
                ctx.drawPath(using: .fillStroke)
            }
        }

        guard let cg = ctx.makeImage() else { return nil }
        let small = CIImage(cgImage: cg)
        let scale = BeautyProcessor.outSize.width / maskSize.width
        return small.clampedToExtent()
            .applyingGaussianBlur(sigma: 2.2)
            .cropped(to: small.extent)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: CGRect(origin: .zero, size: BeautyProcessor.outSize))
    }

    /// The face's outline in mask pixels: jawline (ear to chin to ear) + a dome over the forehead.
    private func skinOutline(_ face: VNFaceObservation, box: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard let lm = face.landmarks, let contour = lm.faceContour, contour.pointCount > 4 else {
            path.addEllipse(in: box.insetBy(dx: box.width * 0.04, dy: 0).offsetBy(dx: 0, dy: box.height * 0.06))
            return path
        }
        let jaw = contour.pointsInImage(imageSize: maskSize)
        let brows = (lm.leftEyebrow?.pointsInImage(imageSize: maskSize) ?? []) + (lm.rightEyebrow?.pointsInImage(imageSize: maskSize) ?? [])
        let chinY = jaw.map(\.y).min() ?? box.minY
        let browY = brows.map(\.y).max() ?? box.maxY
        let top = min(browY + (browY - chinY) * 0.34, box.maxY + box.height * 0.28)   // about the hairline
        guard let first = jaw.first, let last = jaw.last else { return path }
        path.addLines(between: jaw)
        // up the far temple, over the forehead, down the near temple
        let lift = (top - max(first.y, last.y)) * 1.3
        path.addCurve(to: first,
                      control1: CGPoint(x: last.x, y: last.y + lift),
                      control2: CGPoint(x: first.x, y: first.y + lift))
        path.closeSubpath()
        return path
    }

    // MARK: Per-frame processing

    func process(_ input: CIImage, settings s: RetouchSettings, enabled: Bool) -> CIImage {
        let extent = CGRect(origin: .zero, size: BeautyProcessor.outSize)
        var img = fit(input, to: extent)
        guard enabled else { return img }

        lock.lock()
        let mask = faceMask
        lock.unlock()

        let smooth = s.smooth / 100
        let brighten = s.brighten / 100
        let tone = s.tone / 100
        let warmth = s.warmth / 100
        let glow = s.glow / 100
        let hd = s.hd / 100
        let clean = s.clean / 100

        // Clean: gentle noise reduction on the whole picture.
        if clean > 0.01 {
            img = img.clampedToExtent()
                .applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.004 + 0.03 * clean, "inputSharpness": 0.25])
                .cropped(to: extent)
        }

        // Smooth, part 1: pores, bumps and fine texture.
        // Detail is only protected where there's a STRONG edge (nostrils, hairline, stray hair),
        // found on a pre-blurred copy so pores themselves don't count as "edges".
        if smooth > 0.01, let mask {
            let fine = blur(img, sigma: 2 + 4 * smooth, extent: extent)
            let edgeMap = edgeLuminance(of: img, extent: extent)
            let flat = flatness(edgeMap, threshold: 0.045, amount: 0.9 * smooth)
            let skinMask = flat
                .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
                .cropped(to: extent)
            img = fine
                .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: skinMask])
                .cropped(to: extent)

            // Smooth, part 2: smile lines and under-eye creases.
            // A wide, soft copy that can only LIGHTEN, so dark creases fade but nothing gets darker.
            let soft = blur(img, sigma: 10 + 8 * smooth, extent: extent)
            let lifted = soft
                .applyingFilter("CILightenBlendMode", parameters: [kCIInputBackgroundImageKey: img])
                .cropped(to: extent)
            let creaseMask = flatness(edgeMap, threshold: 0.08, amount: 0.45 * smooth)
                .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
                .cropped(to: extent)
            img = lifted
                .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: creaseMask])
                .cropped(to: extent)
        }

        // Even tone: blends blotchy color and dark spots toward the skin around them
        // (keeps your real light and shadow), plus a light shadow lift.
        if tone > 0.01 {
            if let mask {
                let colorSource = blur(img, sigma: 18, extent: extent)
                let evened = colorSource
                    .applyingFilter("CIColorBlendMode", parameters: [kCIInputBackgroundImageKey: img])
                    .cropped(to: extent)
                let toneMask = scaled(mask, by: 0.75 * tone)
                img = evened
                    .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: toneMask])
                    .cropped(to: extent)
            }
            img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": 0.4 * tone,
                "inputHighlightAmount": 1 - 0.15 * tone
            ]).cropped(to: extent)
        }

        if brighten > 0.01 {
            img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.5 * brighten])
        }

        if warmth > 0.01 {
            img = img.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + 1800 * warmth, y: 0),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }

        if glow > 0.01 {
            img = img.clampedToExtent()
                .applyingFilter("CIBloom", parameters: ["inputRadius": 14, "inputIntensity": 0.55 * glow])
                .cropped(to: extent)
        }

        // HD: crisp eyes, lashes, brows, hair and clothes. Skin is left soft.
        if hd > 0.01 {
            let sharp = img.clampedToExtent()
                .applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": 0.9 * hd, "inputRadius": 1.8])
                .cropped(to: extent)
            if let mask {
                img = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: sharp, kCIInputMaskImageKey: mask])
                    .cropped(to: extent)
            } else {
                img = sharp
            }
            img = img.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.2 * hd])
        }

        return img.cropped(to: extent)
    }

    /// Gaussian blur; big blurs are done at half size, which looks the same and costs a quarter.
    private func blur(_ img: CIImage, sigma: Double, extent: CGRect) -> CIImage {
        if sigma < 4 {
            return img.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
        }
        let half = img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": 0.5, "inputAspectRatio": 1.0])
        return half.clampedToExtent()
            .applyingGaussianBlur(sigma: sigma / 2)
            .transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            .cropped(to: extent)
    }

    /// How "edgy" each spot is (0 = flat). Compares two blurred copies, so tiny pores don't count.
    private func edgeLuminance(of img: CIImage, extent: CGRect) -> CIImage {
        let small = blur(img, sigma: 2.5, extent: extent)
        let wide = blur(img, sigma: 10, extent: extent)
        let lum = CIVector(x: 0.3, y: 0.59, z: 0.11, w: 0)
        return small
            .applyingFilter("CIColorAbsoluteDifference", parameters: ["inputImage2": wide])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": lum, "inputGVector": lum, "inputBVector": lum,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
    }

    /// 1 where the picture is smooth, 0 at strong edges (edges weaker than `threshold` are ignored).
    private func flatness(_ edgeMap: CIImage, threshold: CGFloat, amount: Double) -> CIImage {
        let k: CGFloat = 12
        let b = -threshold * k
        let edges = edgeMap
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: b, y: b, z: b, w: 0)
            ])
            .applyingFilter("CIColorClamp")
        let a = CGFloat(amount)
        return edges.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -a, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: -a, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: -a, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: a, y: a, z: a, w: 0)
        ])
    }

    /// Multiplies a gray mask by a strength (0...1).
    private func scaled(_ mask: CIImage, by strength: Double) -> CIImage {
        let v = CGFloat(strength)
        return mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: v, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: v, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: v, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    private func fit(_ input: CIImage, to extent: CGRect) -> CIImage {
        let e = input.extent
        if e == extent { return input }
        let s = max(extent.width / e.width, extent.height / e.height)
        let moved = input.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        // Lanczos gives a clean, sharp downscale (4K → 1080x1920) without jaggies.
        let scaled = s < 1
            ? moved.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": s, "inputAspectRatio": 1.0])
            : moved.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let tx = (extent.width - scaled.extent.width) / 2 - scaled.extent.minX
        let ty = (extent.height - scaled.extent.height) / 2 - scaled.extent.minY
        return scaled.transformed(by: CGAffineTransform(translationX: tx, y: ty)).cropped(to: extent)
    }

    func render(_ image: CIImage, to buffer: CVPixelBuffer) {
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = nil
        if let task = try? context.startTask(toRender: image, to: destination) {
            _ = try? task.waitUntilCompleted()
        }
    }
}

#endif
