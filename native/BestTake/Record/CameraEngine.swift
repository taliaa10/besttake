#if os(iOS)
import AVFoundation
import CoreImage
import UIKit

/// The camera itself. Uses the iPhone's own image pipeline (noise reduction,
/// auto exposure, video HDR, stabilization), configured for up to 60 fps.
/// Every frame goes through the retouch, then to the screen and (while recording) to the file.
final class CameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let processor = BeautyProcessor()
    let preview: PreviewRenderer
    var onStats: ((String) -> Void)?

    private let sessionQueue = DispatchQueue(label: "firsttake.session")
    private let dataQueue = DispatchQueue(label: "firsttake.data", qos: .userInteractive)
    /// Sound has its own queue so heavy video work can never hold it up.
    private let audioQueue = DispatchQueue(label: "firsttake.audio", qos: .userInteractive)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    /// 4-channel "all mics" sound for Apple's Studio audio mix (iPhone 16 and newer).
    private let spatialOutput = AVCaptureAudioDataOutput()
    private var spatialSupported = false
    private var foaSettings: [String: Any]?
    private var videoInput: AVCaptureDeviceInput?
    private var initialSelfieFocus: DispatchWorkItem?
    private var micInput: AVCaptureDeviceInput?
    private var configured = false
    private var pool: CVPixelBufferPool?

    private let stateLock = NSLock()
    private var retouch = RetouchSettings()
    private var retouchOn = true
    private var mirrorSaved = false
    private var isFront = true
    private var captureFrameRate = 30
    private var cameraDescription = "starting camera"

    // Shared between the video and audio queues, so it's guarded by a lock.
    private let recorderLock = NSLock()
    private var _recorder: Recorder?
    private var audioChunks = 0
    private var recorder: Recorder? {
        recorderLock.lock(); defer { recorderLock.unlock() }
        return _recorder
    }
    private var frames = 0
    private var drops: [String: Int] = [:]
    private var fpsWindowStart = CACurrentMediaTime()
    private var lastFrameTime: CFTimeInterval?
    /// Photo mode: the next frame (with Retouch, exactly as you see it) gets handed back as a picture.
    private var photoHandler: ((CGImage?) -> Void)?

    func takePhoto(_ done: @escaping (CGImage?) -> Void) {
        stateLock.lock(); photoHandler = done; stateLock.unlock()
    }

    override init() {
        preview = PreviewRenderer(processor: processor)
        super.init()
        pool = CameraEngine.makePool()
        NotificationCenter.default.addObserver(self, selector: #selector(subjectAreaChanged),
                                               name: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil)
    }

    // MARK: Settings from the UI

    func setRetouch(_ settings: RetouchSettings, enabled: Bool) {
        stateLock.lock()
        retouch = settings
        retouchOn = enabled
        stateLock.unlock()
    }

    func setMirrorSaved(_ mirror: Bool) {
        stateLock.lock()
        mirrorSaved = mirror
        stateLock.unlock()
    }

    // MARK: Start / stop

    func start(front: Bool) {
        sessionQueue.async {
            self.initialSelfieFocus?.cancel()
            self.initialSelfieFocus = nil
            self.configure(front: front)
            if !self.session.isRunning { self.session.startRunning() }
            if front { self.scheduleInitialSelfieFocus() }
        }
    }

    func stop() {
        sessionQueue.async {
            self.initialSelfieFocus?.cancel()
            self.initialSelfieFocus = nil
            if self.session.isRunning { self.session.stopRunning() }
            BTAudio.playback()          // back to playing sound out loud for the editor
        }
    }

    private func configureAudio(front: Bool) {
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try s.setPreferredSampleRate(48_000)
            try s.setActive(true)
        } catch {
            // Recording still works with the default audio setup.
        }
        // Use the built-in mics in stereo when the phone supports it.
        guard let mic = s.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return }
        try? s.setPreferredInput(mic)
        let wanted: AVAudioSession.Orientation = front ? .front : .back
        let stereo = (mic.dataSources ?? []).filter { $0.supportedPolarPatterns?.contains(.stereo) == true }
        if let source = stereo.first(where: { $0.orientation == wanted }) ?? stereo.first {
            try? source.setPreferredPolarPattern(.stereo)
            try? mic.setPreferredDataSource(source)
            try? s.setPreferredInputOrientation(.portrait)
        }
    }

    private func configure(front: Bool) {
        if !configured {
            micInput = AVCaptureDevice.default(for: .audio).flatMap { try? AVCaptureDeviceInput(device: $0) }
            let builtInOnly = AVAudioSession.sharedInstance().currentRoute.inputs.allSatisfy { $0.portType == .builtInMic }
            spatialSupported = builtInOnly && (micInput?.isMultichannelAudioModeSupported(.firstOrderAmbisonics) ?? false)
        }
        // With spatial sound, the capture session sets up the mics itself (Apple's setup,
        // which is what turns on the full mic array). Otherwise we set up stereo ourselves.
        if !spatialSupported { configureAudio(front: front) }
        // Center Stage crops in and follows your face. Keep it off so the framing
        // matches the regular Camera app.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false
        session.beginConfiguration()

        if !configured {
            session.sessionPreset = .inputPriority
            session.automaticallyConfiguresApplicationAudioSession = spatialSupported
            session.automaticallyConfiguresCaptureDeviceForWideColor = false
            if let micInput, session.canAddInput(micInput) {
                session.addInput(micInput)
                if spatialSupported { micInput.multichannelAudioMode = .firstOrderAmbisonics }
            } else {
                spatialSupported = false
            }
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: dataQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
            audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
            if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
            if spatialSupported {
                spatialOutput.setSampleBufferDelegate(self, queue: audioQueue)
                if session.canAddOutput(spatialOutput) {
                    session.addOutput(spatialOutput)
                    audioOutput.spatialAudioChannelLayoutTag = kAudioChannelLayoutTag_Stereo
                    spatialOutput.spatialAudioChannelLayoutTag = kAudioChannelLayoutTag_HOA_ACN_SN3D | 4
                } else {
                    spatialSupported = false
                    micInput?.multichannelAudioMode = .none
                }
            }
            configured = true
        }

        if let old = videoInput {
            session.removeInput(old)
            videoInput = nil
        }
        let position: AVCaptureDevice.Position = front ? .front : .back
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)
        videoInput = input
        let (description, frameRate) = applyBestFormat(to: device)

        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            if connection.isVideoStabilizationSupported {
                // Stabilization trims the edges. Front camera (usually on a stand): off. Back: standard.
                connection.preferredVideoStabilizationMode = front ? .off : .standard
            }
        }
        session.commitConfiguration()
        processor.clearFaces()
        if spatialSupported && foaSettings == nil {
            foaSettings = CameraEngine.apacSettings(
                recommended: spatialOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mp4))
        }

        stateLock.lock()
        isFront = front
        cameraDescription = description
        captureFrameRate = frameRate
        stateLock.unlock()
    }

    /// Use native 1080p at 60 fps when available to avoid resizing a 4K frame on every callback.
    private func applyBestFormat(to device: AVCaptureDevice) -> (String, Int) {
        let fullRange = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let candidates = device.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return (size.width == 3840 && size.height == 2160) || (size.width == 1920 && size.height == 1080)
        }
        func supports(_ format: AVCaptureDevice.Format, fps: Double) -> Bool {
            format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= fps && $0.maxFrameRate >= fps }
        }
        func score(_ format: AVCaptureDevice.Format) -> Int {
            var value = Int(format.videoFieldOfView.rounded()) * 100
            if CMVideoFormatDescriptionGetDimensions(format.formatDescription).width == 3840 { value += 8 }
            if format.isVideoHDRSupported { value += 4 }
            if CMFormatDescriptionGetMediaSubType(format.formatDescription) == fullRange { value += 2 }
            return value
        }
        let motionFormats = candidates.filter {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width == 1920 && supports($0, fps: 60)
        }
        let frameRate = motionFormats.isEmpty ? 30 : 60
        let formats = motionFormats.isEmpty ? candidates.filter { supports($0, fps: 30) } : motionFormats
        guard let format = formats.max(by: { score($0) < score($1) }) else {
            return ("cam default", 30)
        }

        var hdr = false
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let duration = CMTime(value: 1, timescale: Int32(frameRate))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.videoZoomFactor = device.minAvailableVideoZoomFactor
            if format.supportedColorSpaces.contains(.sRGB) { device.activeColorSpace = .sRGB }
            if format.isVideoHDRSupported {
                device.automaticallyAdjustsVideoHDREnabled = false
                device.isVideoHDREnabled = true
                hdr = true
            }
            if device.isLowLightBoostSupported {
                // Low light boost would drop the frame rate, so keep it off.
                device.automaticallyEnablesLowLightBoostWhenAvailable = false
            }
            if device.position == .front, device.isFocusModeSupported(.autoFocus), device.isFocusModeSupported(.locked) {
                // A single face-driven focus pass runs after the first preview frames arrive.
                device.focusMode = .locked
            } else if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            // Only watch for scene changes after you tap to focus (see focus(at:)).
            device.isSubjectAreaChangeMonitoringEnabled = false
            device.unlockForConfiguration()
        } catch {
            return ("cam setup failed", 30)
        }
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let source = dims.width == 3840 ? "4K" : "1080p"
        return ("cam \(source)@\(frameRate) → 1080×1920 · \(hdr ? "HDR on" : "HDR n/a")", frameRate)
    }

    // MARK: Focus / exposure

    private func scheduleInitialSelfieFocus() {
        guard let device = videoInput?.device, device.position == .front,
              device.isFocusModeSupported(.autoFocus) else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session.isRunning, self.videoInput?.device === device,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            self.initialSelfieFocus = nil
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
            }
            device.automaticallyAdjustsFaceDrivenAutoFocusEnabled = false
            device.isFaceDrivenAutoFocusEnabled = true
            // One autofocus adjustment, then the lens holds its position.
            device.focusMode = .autoFocus
        }
        initialSelfieFocus = work
        sessionQueue.asyncAfter(deadline: .now() + .milliseconds(400), execute: work)
    }

    /// point is in camera sensor coordinates (0...1).
    func focus(at point: CGPoint) {
        sessionQueue.async {
            guard let d = self.videoInput?.device, (try? d.lockForConfiguration()) != nil else { return }
            self.initialSelfieFocus?.cancel()
            self.initialSelfieFocus = nil
            if d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.autoFocus) {
                if d.position == .front {
                    d.automaticallyAdjustsFaceDrivenAutoFocusEnabled = false
                    d.isFaceDrivenAutoFocusEnabled = false
                }
                d.focusPointOfInterest = point
                d.focusMode = .autoFocus
            }
            if d.isExposurePointOfInterestSupported && d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposurePointOfInterest = point
                d.exposureMode = .continuousAutoExposure
            }
            // Selfies hold the tapped distance. The rear camera resumes tracking scene changes.
            d.isSubjectAreaChangeMonitoringEnabled = d.position != .front
            d.unlockForConfiguration()
        }
    }

    @objc private func subjectAreaChanged() {
        sessionQueue.async {
            guard let d = self.videoInput?.device, d.position != .front,
                  (try? d.lockForConfiguration()) != nil else { return }
            let center = CGPoint(x: 0.5, y: 0.5)
            if d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusPointOfInterest = center
                d.focusMode = .continuousAutoFocus
            }
            if d.isExposurePointOfInterestSupported && d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposurePointOfInterest = center
                d.exposureMode = .continuousAutoExposure
            }
            // Back to normal: stop watching until the next tap.
            d.isSubjectAreaChangeMonitoringEnabled = false
            d.unlockForConfiguration()
        }
    }

    // MARK: Recording

    /// Whether this phone can record spatial sound for Studio audio.
    var canRecordSpatial: Bool { spatialSupported && foaSettings != nil }

    func startRecording(to url: URL, studio: Bool) throws {
        var spatialURL: URL?
        if studio && canRecordSpatial {
            spatialURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "_spatial.mp4")
        }
        stateLock.lock()
        let frameRate = captureFrameRate
        stateLock.unlock()
        let rec = try Recorder(url: url, frameRate: frameRate, spatialURL: spatialURL, foaSettings: foaSettings)
        recorderLock.lock()
        _recorder = rec
        audioChunks = 0
        recorderLock.unlock()
    }

    func stopRecording(_ done: @escaping (URL?, Double, URL?) -> Void) {
        recorderLock.lock()
        let rec = _recorder
        _recorder = nil
        recorderLock.unlock()
        guard let rec else {
            DispatchQueue.main.async { done(nil, 0, nil) }
            return
        }
        rec.finish { url, duration, spatialURL in
            DispatchQueue.main.async { done(url, duration, spatialURL) }
        }
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput || output === spatialOutput {
            recorderLock.lock()
            let rec = _recorder
            if rec != nil && output === audioOutput { audioChunks += 1 }
            recorderLock.unlock()
            if output === spatialOutput {
                rec?.appendSpatial(sampleBuffer)
            } else {
                rec?.appendAudio(sampleBuffer)
            }
            return
        }
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        stateLock.lock()
        let settings = retouch
        let on = retouchOn
        let front = isFront
        let mirrorOutput = mirrorSaved && isFront
        let description = cameraDescription
        let frameRate = captureFrameRate
        stateLock.unlock()

        // If the camera hands us a sideways (landscape) frame, turn it upright ourselves.
        // Front and back sensors are mounted opposite ways, so they turn opposite directions.
        let sideways = CVPixelBufferGetWidth(source) > CVPixelBufferGetHeight(source)
        let orientation: CGImagePropertyOrientation = sideways ? (front ? .left : .right) : .up
        let upright = CIImage(cvPixelBuffer: source, options: [.colorSpace: NSNull()]).oriented(orientation)

        if on { processor.trackFaces(in: upright, frameRate: frameRate) }
        var image = processor.process(upright, settings: settings, enabled: on)
        if mirrorOutput {
            image = image.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: BeautyProcessor.outSize.width, ty: 0))
        }

        stateLock.lock()
        let wantsPhoto = photoHandler
        photoHandler = nil
        stateLock.unlock()
        if let wantsPhoto {
            // flipped the same way as your videos (Settings › mirror saved)
            let cg = processor.context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            DispatchQueue.main.async { wantsPhoto(cg) }
        }

        if let recorder, let pool {
            var outBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuffer)
            if let out = outBuffer {
                CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
                CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
                if processor.render(image, to: out) {
                    recorder.appendVideo(out, at: time)
                    image = CIImage(cvPixelBuffer: out, options: [.colorSpace: NSNull()])
                }
            }
        }
        // While idle, render directly to the display instead of producing a recording buffer.
        preview.push(image, mirrored: front && !mirrorOutput)

        let now = CACurrentMediaTime()
        if lastFrameTime.map({ now - $0 > 1 }) ?? true {
            // Leave time away from the camera out of the next FPS sample.
            fpsWindowStart = now
            frames = 0
            drops.removeAll()
        } else {
            frames += 1
        }
        lastFrameTime = now
        if now - fpsWindowStart >= 1 {
            let fps = Double(frames) / (now - fpsWindowStart)
            frames = 0
            fpsWindowStart = now
            var text = "\(description) · \(Int(fps.rounded())) fps · HEVC \(Recorder.videoBitRate / 1_000_000) Mbps" + (canRecordSpatial ? " · studio mic" : "")
            recorderLock.lock()
            let recording = _recorder != nil
            let heardAudio = audioChunks > 0
            audioChunks = 0
            recorderLock.unlock()
            if recording && !heardAudio { text += " · NO MIC AUDIO" }
            if !drops.isEmpty {
                let parts = drops.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
                text += " · dropped: " + parts.joined(separator: ", ")
                drops = [:]
            }
            DispatchQueue.main.async { self.onStats?(text) }
        }
    }

    /// Called when the camera had to throw a frame away. Records why, for the info line.
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === videoOutput else { return }
        var reason = "other"
        if let raw = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil) as? String {
            if raw == (kCMSampleBufferDroppedFrameReason_FrameWasLate as String) { reason = "late" }
            else if raw == (kCMSampleBufferDroppedFrameReason_OutOfBuffers as String) { reason = "buffers" }
            else if raw == (kCMSampleBufferDroppedFrameReason_Discontinuity as String) { reason = "camera" }
        }
        drops[reason, default: 0] += 1
    }

    /// Writer settings for the 4-channel spatial track: Apple's recommended APAC settings.
    private static func apacSettings(recommended: [String: Any]?) -> [String: Any] {
        if let recommended, (recommended[AVFormatIDKey] as? NSNumber)?.uint32Value == kAudioFormatAPAC {
            return recommended
        }
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_HOA_ACN_SN3D | 4
        let layoutData = withUnsafeBytes(of: &layout) { Data($0) }
        return [
            AVFormatIDKey: kAudioFormatAPAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 4,
            AVChannelLayoutKey: layoutData
        ]
    }

    private static func makePool() -> CVPixelBufferPool? {
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1080,
            kCVPixelBufferHeightKey as String: 1920,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault,
                                [kCVPixelBufferPoolMinimumBufferCountKey as String: 10] as CFDictionary,
                                attributes as CFDictionary, &pool)
        return pool
    }
}

#endif
