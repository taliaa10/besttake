#if os(iOS)
import AVFoundation
#if canImport(Cinematic) && !targetEnvironment(simulator)
import Cinematic
#endif

/// After a take: applies Apple's Studio Audio Mix (the same one in the Camera app)
/// to the spatial recording, evens out the loudness, and swaps that sound into the take.
/// If anything goes wrong, the take keeps its normal sound.
enum StudioAudio {
    enum StudioError: Error { case noSpatialTrack, readFailed, writeFailed }

    /// How strong the Studio effect is (0...1). The Camera app's default sits around the middle-high.
    static let intensity: Float = 0.8
    /// Target speaking loudness (RMS of the voice parts), about where TikTok voices land.
    static let targetLevel: Float = 0.16
    static let sampleRate = 48_000

    static func bake(take: URL, spatial: URL, completion: @escaping (Bool) -> Void) {
        Task.detached(priority: .userInitiated) {
            var ok = false
            do {
                try await run(take: take, spatial: spatial)
                ok = true
            } catch {
                ok = false
            }
            try? FileManager.default.removeItem(at: spatial)
            DispatchQueue.main.async { completion(ok) }
        }
    }

    private static func run(take: URL, spatial: URL) async throws {
        var samples = try await studioMix(of: spatial)
        evenLoudness(&samples)
        try await replaceAudio(in: take, with: samples)
    }

    // MARK: 1. Studio mix → stereo samples

    private static func studioMix(of spatial: URL) async throws -> [Float] {
        #if !(canImport(Cinematic) && !targetEnvironment(simulator))
        throw StudioError.noSpatialTrack   // the simulator has no spatial audio
        #else
        let asset = AVURLAsset(url: spatial)
        let info = try await CNAssetSpatialAudioInfo(asset: asset)
        let mix = info.audioMix(effectIntensity: intensity, renderingStyle: .studio)

        // Read only the track(s) the mix is built for (the 4-channel spatial track).
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let mixTrackIDs = Set(mix.inputParameters.map { $0.trackID })
        var tracks = audioTracks.filter { mixTrackIDs.contains($0.trackID) }
        if tracks.isEmpty {
            for track in audioTracks {
                let formats = try await track.load(.formatDescriptions)
                if let format = formats.first,
                   let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                   asbd.mChannelsPerFrame == 4 {
                    tracks = [track]
                }
            }
        }
        guard !tracks.isEmpty else { throw StudioError.noSpatialTrack }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: pcmSettings)
        output.audioMix = mix
        guard reader.canAdd(output) else { throw StudioError.readFailed }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? StudioError.readFailed }

        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
            }
            if status == noErr { samples.append(contentsOf: chunk) }
        }
        guard reader.status == .completed, !samples.isEmpty else {
            throw reader.error ?? StudioError.readFailed
        }
        return samples
            #endif
    }

    /// 48 kHz stereo, 32-bit float, interleaved.
    private static let pcmSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false
    ]

    // MARK: 2. Loudness

    /// Brings the voice up to a steady, TikTok-like level, then a soft limiter
    /// keeps loud moments from crackling. Silence between sentences isn't counted.
    static func evenLoudness(_ samples: inout [Float]) {
        let window = 9_600 // 0.1 s of stereo samples
        var energy: Double = 0
        var counted = 0
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + window)
            var sum: Double = 0
            for i in index..<end { sum += Double(samples[i] * samples[i]) }
            let meanSquare = sum / Double(end - index)
            if meanSquare > 0.0001 { // ignore quiet gaps (below about -40 dB)
                energy += meanSquare
                counted += 1
            }
            index = end
        }
        guard counted > 0 else { return }
        let rms = Float((energy / Double(counted)).squareRoot())
        let gain = min(8, max(0.5, targetLevel / max(rms, 0.0001)))

        let knee: Float = 0.8
        for i in samples.indices {
            let y = samples[i] * gain
            let magnitude = abs(y)
            if magnitude > knee {
                let over = (magnitude - knee) / (1 - knee)
                let limited = knee + (1 - knee) * tanhf(over) * 0.97
                samples[i] = y < 0 ? -limited : limited
            } else {
                samples[i] = y
            }
        }
    }

    // MARK: 3. Put the new sound into the take

    private final class Progress: @unchecked Sendable {
        var frame = 0
    }

    private static func replaceAudio(in take: URL, with samples: [Float]) async throws {
        let asset = AVURLAsset(url: take)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw StudioError.readFailed
        }
        let videoFormats = try await videoTrack.load(.formatDescriptions)

        let reader = try AVAssetReader(asset: asset)
        let videoOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        videoOut.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOut) else { throw StudioError.readFailed }
        reader.add(videoOut)

        let temp = take.deletingLastPathComponent()
            .appendingPathComponent("studio_\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: temp, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: videoFormats.first)
        videoIn.expectsMediaDataInRealTime = false

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let layoutData = withUnsafeBytes(of: &layout) { Data($0) }
        let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
            AVChannelLayoutKey: layoutData
        ])
        audioIn.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoIn), writer.canAdd(audioIn) else { throw StudioError.writeFailed }
        writer.add(videoIn)
        writer.add(audioIn)

        guard let format = floatFormat() else { throw StudioError.writeFailed }
        guard reader.startReading(), writer.startWriting() else { throw StudioError.writeFailed }
        writer.startSession(atSourceTime: .zero)

        let totalFrames = samples.count / 2
        let progress = Progress()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            group.enter()
            group.enter()
            videoIn.requestMediaDataWhenReady(on: DispatchQueue(label: "firsttake.studio.video")) {
                while videoIn.isReadyForMoreMediaData {
                    if let buffer = videoOut.copyNextSampleBuffer() {
                        videoIn.append(buffer)
                    } else {
                        videoIn.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }
            audioIn.requestMediaDataWhenReady(on: DispatchQueue(label: "firsttake.studio.audio")) {
                while audioIn.isReadyForMoreMediaData {
                    if progress.frame >= totalFrames {
                        audioIn.markAsFinished()
                        group.leave()
                        return
                    }
                    let count = min(1_024, totalFrames - progress.frame)
                    if let buffer = makeBuffer(samples, frame: progress.frame, count: count, format: format) {
                        audioIn.append(buffer)
                    }
                    progress.frame += count
                }
            }
            group.notify(queue: .global()) { continuation.resume() }
        }

        await writer.finishWriting()
        guard writer.status == .completed, reader.status == .completed else {
            try? FileManager.default.removeItem(at: temp)
            throw writer.error ?? StudioError.writeFailed
        }
        _ = try FileManager.default.replaceItemAt(take, withItemAt: temp)
    }

    private static func floatFormat() -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                       formatDescriptionOut: &format)
        return format
    }

    private static func makeBuffer(_ samples: [Float], frame: Int, count: Int,
                                   format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let bytes = count * 2 * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                 blockLength: bytes, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes,
                                                 flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let status = samples.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base.advanced(by: frame * 2 * MemoryLayout<Float>.size),
                                                 blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard status == noErr else { return nil }
        var buffer: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: count, presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &buffer) == noErr else { return nil }
        return buffer
    }
}

#endif
