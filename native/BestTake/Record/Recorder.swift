#if os(iOS)
import AVFoundation
import VideoToolbox

/// Writes one take: HEVC 1080x1920, constant capture frame rate, ~12 Mbps, AAC 48 kHz stereo.
/// Frames are placed on the capture frame grid. If the camera drops a frame,
/// the previous frame is repeated so the file stays constant frame rate and in sync.
final class Recorder {
    static let videoBitRate = 12_000_000

    let url: URL
    private let frameRate: Int
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor

    /// Everything that touches the writer runs on this one queue, in order.
    private let queue = DispatchQueue(label: "firsttake.writer", qos: .userInitiated)
    /// Sound that arrived while the writer was briefly busy (written a moment later, never dropped).
    private var pendingAudio: [CMSampleBuffer] = []
    private var startTime: CMTime?
    private var lastIndex: Int64 = -1
    private var lastBuffer: CVPixelBuffer?
    private var finishing = false
    /// Optional second file with the spatial (all-mics) recording, used afterwards
    /// for Apple's Studio audio mix. Same clock and start time as the video.
    private let spatial: SpatialSidecar?

    enum RecorderError: LocalizedError {
        case setup(String)
        var errorDescription: String? {
            switch self { case .setup(let m): return m }
        }
    }

    init(url: URL, frameRate: Int, spatialURL: URL? = nil, foaSettings: [String: Any]? = nil) throws {
        self.url = url
        self.frameRate = frameRate
        if let spatialURL, let foaSettings {
            spatial = try? SpatialSidecar(url: spatialURL, foaSettings: foaSettings)
        } else {
            spatial = nil
        }
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        writer.movieTimeScale = 600

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: 1080,
            AVVideoHeightKey: 1920,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Self.videoBitRate,
                AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoMaxKeyFrameIntervalKey: frameRate,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String
            ]
        ]
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        videoInput.mediaTimeScale = 600

        adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1080,
                kCVPixelBufferHeightKey as String: 1920
            ])

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let layoutData = withUnsafeBytes(of: &layout) { Data($0) }
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
            AVChannelLayoutKey: layoutData
        ]
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw RecorderError.setup("The video writer couldn't be set up.")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw writer.error ?? RecorderError.setup("The video writer couldn't start.")
        }
    }

    func appendVideo(_ buffer: CVPixelBuffer, at time: CMTime) {
        queue.async { self.writeVideo(buffer, at: time) }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        queue.async {
            self.writeAudio(sampleBuffer)
            if !self.finishing { self.spatial?.appendStereo(sampleBuffer) }
        }
    }

    /// The 4-channel all-mics sound (only when Studio audio is on).
    func appendSpatial(_ sampleBuffer: CMSampleBuffer) {
        queue.async {
            if !self.finishing { self.spatial?.appendFOA(sampleBuffer) }
        }
    }

    private func writeVideo(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard !finishing, writer.status == .writing else { return }
        if startTime == nil {
            startTime = time
            writer.startSession(atSourceTime: time)
            spatial?.begin(at: time)
        }
        guard let start = startTime else { return }

        let elapsed = CMTimeGetSeconds(CMTimeSubtract(time, start))
        let index = Int64((elapsed * Double(frameRate)).rounded())
        if index <= lastIndex { return }

        // Fill any gap with the previous frame to maintain the selected frame cadence.
        if let previous = lastBuffer {
            var fill = lastIndex + 1
            while fill < index && fill - lastIndex <= Int64(frameRate / 2) {
                write(previous, index: fill, start: start)
                fill += 1
            }
        }
        write(buffer, index: index, start: start)
        lastIndex = index
        lastBuffer = buffer
        flushAudio()
    }

    private func write(_ buffer: CVPixelBuffer, index: Int64, start: CMTime) {
        guard videoInput.isReadyForMoreMediaData else { return }
        let pts = CMTimeAdd(start, CMTime(value: index, timescale: Int32(frameRate)))
        adaptor.append(buffer, withPresentationTime: pts)
    }

    private func writeAudio(_ sampleBuffer: CMSampleBuffer) {
        guard !finishing, writer.status == .writing, let start = startTime else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard CMTimeCompare(pts, start) >= 0 else { return }
        pendingAudio.append(sampleBuffer)
        // Keep at most ~3 seconds waiting; in practice it drains within a frame or two.
        if pendingAudio.count > 150 { pendingAudio.removeFirst(pendingAudio.count - 150) }
        flushAudio()
    }

    private func flushAudio() {
        while let next = pendingAudio.first, audioInput.isReadyForMoreMediaData {
            audioInput.append(next)
            pendingAudio.removeFirst()
        }
    }

    /// Finishes the take. The third value is the spatial sidecar file, if one was recorded.
    func finish(_ completion: @escaping (URL?, Double, URL?) -> Void) {
        queue.async { self.finishNow(completion) }
    }

    private func finishNow(_ completion: @escaping (URL?, Double, URL?) -> Void) {
        flushAudio()
        finishing = true
        guard let start = startTime, lastIndex >= 0, writer.status == .writing else {
            writer.cancelWriting()
            spatial?.cancel()
            completion(nil, 0, nil)
            return
        }
        let end = CMTimeAdd(start, CMTime(value: lastIndex + 1, timescale: Int32(frameRate)))
        writer.endSession(atSourceTime: end)
        videoInput.markAsFinished()
        audioInput.markAsFinished()
        let duration = Double(lastIndex + 1) / Double(frameRate)
        let writer = self.writer
        let url = self.url
        let spatial = self.spatial
        writer.finishWriting {
            let videoURL = writer.status == .completed ? url : nil
            guard let spatial, videoURL != nil else {
                spatial?.cancel()
                completion(videoURL, duration, nil)
                return
            }
            spatial.finish(end: end) { spatialURL in
                completion(videoURL, duration, spatialURL)
            }
        }
    }
}

/// Records the spatial (first-order ambisonics) sound into its own .mp4:
/// a stereo track, the 4-channel APAC track, and Apple's spatial metadata.
/// That's the input Apple's Audio Mix (Studio) needs. Used only on the writer queue.
final class SpatialSidecar {
    let url: URL
    private let writer: AVAssetWriter
    private let stereoInput: AVAssetWriterInput
    private let foaInput: AVAssetWriterInput
    private let metadataInput: AVAssetWriterInput?
    private let generator = AVCaptureSpatialAudioMetadataSampleGenerator()
    private var startTime: CMTime?
    private var pendingStereo: [CMSampleBuffer] = []
    private var pendingFOA: [CMSampleBuffer] = []
    private var wroteFOA = false

    init(url: URL, foaSettings: [String: Any]) throws {
        self.url = url
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let layoutData = withUnsafeBytes(of: &layout) { Data($0) }
        stereoInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
            AVChannelLayoutKey: layoutData
        ])
        foaInput = AVAssetWriterInput(mediaType: .audio, outputSettings: foaSettings)
        stereoInput.expectsMediaDataInRealTime = true
        foaInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(stereoInput), writer.canAdd(foaInput) else {
            throw Recorder.RecorderError.setup("Spatial audio writer couldn't be set up.")
        }
        writer.add(stereoInput)
        writer.add(foaInput)
        let group = AVAssetWriterInputGroup(inputs: [foaInput, stereoInput], defaultInput: foaInput)
        if writer.canAdd(group) { writer.add(group) }

        let meta = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil,
                                      sourceFormatHint: generator.timedMetadataSampleBufferFormatDescription)
        meta.expectsMediaDataInRealTime = true
        if writer.canAdd(meta) {
            writer.add(meta)
            let referent = AVAssetTrack.AssociationType.metadataReferent.rawValue
            if meta.canAddTrackAssociation(withTrackOf: foaInput, type: referent) {
                meta.addTrackAssociation(withTrackOf: foaInput, type: referent)
            }
            metadataInput = meta
        } else {
            metadataInput = nil
        }
        guard writer.startWriting() else {
            throw writer.error ?? Recorder.RecorderError.setup("Spatial audio writer couldn't start.")
        }
    }

    func begin(at time: CMTime) {
        guard startTime == nil, writer.status == .writing else { return }
        startTime = time
        writer.startSession(atSourceTime: time)
    }

    func appendStereo(_ sampleBuffer: CMSampleBuffer) {
        guard accepts(sampleBuffer) else { return }
        pendingStereo.append(sampleBuffer)
        if pendingStereo.count > 150 { pendingStereo.removeFirst(pendingStereo.count - 150) }
        flush()
    }

    func appendFOA(_ sampleBuffer: CMSampleBuffer) {
        guard accepts(sampleBuffer) else { return }
        pendingFOA.append(sampleBuffer)
        if pendingFOA.count > 150 { pendingFOA.removeFirst(pendingFOA.count - 150) }
        flush()
    }

    private func accepts(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let start = startTime, writer.status == .writing else { return false }
        return CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), start) >= 0
    }

    private func flush() {
        while let next = pendingStereo.first, stereoInput.isReadyForMoreMediaData {
            stereoInput.append(next)
            pendingStereo.removeFirst()
        }
        while let next = pendingFOA.first, foaInput.isReadyForMoreMediaData {
            if foaInput.append(next) {
                // The analyzer must see every 4-channel buffer that goes into the file, in order.
                _ = generator.analyzeAudioSample(next)
                wroteFOA = true
            }
            pendingFOA.removeFirst()
        }
    }

    func finish(end: CMTime, _ completion: @escaping (URL?) -> Void) {
        guard writer.status == .writing, startTime != nil else {
            cancel()
            completion(nil)
            return
        }
        // Give the encoder a moment to take what's still waiting.
        let deadline = Date().addingTimeInterval(1)
        while (!pendingStereo.isEmpty || !pendingFOA.isEmpty) && Date() < deadline {
            flush()
            if !pendingStereo.isEmpty || !pendingFOA.isEmpty { usleep(2_000) }
        }
        stereoInput.markAsFinished()
        foaInput.markAsFinished()
        if let metadataInput {
            if let sample = generator.newTimedMetadataSampleBufferAndResetAnalyzer()?.takeRetainedValue() {
                let wait = Date().addingTimeInterval(1)
                while !metadataInput.isReadyForMoreMediaData && Date() < wait { usleep(2_000) }
                if metadataInput.isReadyForMoreMediaData { metadataInput.append(sample) }
            }
            metadataInput.markAsFinished()
        }
        guard wroteFOA else {
            cancel()
            completion(nil)
            return
        }
        writer.endSession(atSourceTime: end)
        let writer = self.writer
        let url = self.url
        writer.finishWriting {
            if writer.status == .completed {
                completion(url)
            } else {
                try? FileManager.default.removeItem(at: url)
                completion(nil)
            }
        }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }
}

#endif
