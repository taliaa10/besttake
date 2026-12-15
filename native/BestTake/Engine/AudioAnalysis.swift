import Foundation
import AVFoundation
import Speech

/// Reads a video's sound as 16 kHz mono and measures it the same way the artifact does
/// (peaks 50/s for the waveform + cuts, envelope 100/s for word edges, voicing 50/s).
enum AudioAnalysis {
    static func samples16k(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(out)
        reader.startReading()
        var s: [Float] = []
        while let buf = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buf) else { continue }
            let len = CMBlockBufferGetDataLength(block)
            var data = [Float](repeating: 0, count: len / 4)
            data.withUnsafeMutableBytes { p in _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: p.baseAddress!) }
            s.append(contentsOf: data)
        }
        return s
    }

    static func peaks(_ s: [Float], rate: Int) -> [Float] {
        let hop = 16000 / rate, n = s.count / hop
        guard n > 0 else { return [] }
        var out = [Float](repeating: 0, count: n)
        s.withUnsafeBufferPointer { p in
            for i in 0..<n { var m: Float = 0; for j in (i * hop)..<((i + 1) * hop) { m = max(m, abs(p[j])) }; out[i] = m }
        }
        let sorted = out.sorted()
        let ref = max(sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))], 1e-6)
        return out.map { min(1, $0 / ref) }
    }

    static func envelope(_ s: [Float], rate: Int) -> [Float] {
        let hop = 16000 / rate, n = s.count / hop
        guard n > 0 else { return [] }
        var out = [Float](repeating: 0, count: n)
        s.withUnsafeBufferPointer { p in
            for i in 0..<n { var sum: Float = 0; for j in (i * hop)..<((i + 1) * hop) { sum += p[j] * p[j] }; out[i] = sqrt(sum / Float(hop)) }
        }
        return out
    }

    /// Where your VOICE is: a voice has pitch, a box or a bump doesn't. 50 values/s, 1 = voiced.
    /// Stretches where you're clearly talking (voicing, 50 per second) but the transcript has no words:
    /// speech-to-text missed them. At least 1 s of voice, near-by bits joined.
    static func unheard(_ words: [BTWord], voice: [UInt8], duration: Double) -> [(Double, Double)] {
        let R = 50.0
        guard voice.count > 50 else { return [] }
        var covered = [Bool](repeating: false, count: voice.count)
        for w in words {
            let a = max(0, Int((w.start - 0.5) * R)), b = min(voice.count - 1, Int((w.end + 0.5) * R))
            if a <= b { for i in a...b { covered[i] = true } }
        }
        var out: [(Double, Double, Int)] = []      // start, end, voiced frames
        for i in voice.indices where voice[i] != 0 && !covered[i] {
            let t = Double(i) / R
            if let l = out.last, t - l.1 < 1.0 { out[out.count - 1].1 = t + 1 / R; out[out.count - 1].2 += 1 }
            else { out.append((t, t + 1 / R, 1)) }
        }
        return out.filter { Double($0.2) / R >= 1.0 }.map { (max(0, $0.0 - 0.3), min(duration, $0.1 + 0.3)) }
    }

    static func voicing(_ s16: [Float]) -> [UInt8] {
        let D = 4, n4 = s16.count / D
        guard n4 > 300 else { return [] }
        var x = [Float](repeating: 0, count: n4)
        for i in 0..<n4 { x[i] = (s16[i * D] + s16[i * D + 1] + s16[i * D + 2] + s16[i * D + 3]) / 4 }
        let hop = 80, win = 160, lo = 10, hi = 62
        let frames = max(0, (n4 - win - hi) / hop)
        var raw = [UInt8](repeating: 0, count: frames + 4)
        var pk: Float = 0
        var i = 0; while i < n4 { pk = max(pk, abs(x[i])); i += 7 }
        let minE = pow(max(1e-4, pk) * 0.02, 2) * Float(win)
        x.withUnsafeBufferPointer { xp in
            for f in 0..<frames {
                let p = f * hop
                var e0: Float = 0
                for i in 0..<win { e0 += xp[p + i] * xp[p + i] }
                if e0 < minE { continue }
                var best: Float = 0
                for l in lo...hi {
                    var c: Float = 0, e1: Float = 0
                    for i in 0..<win { let b = xp[p + i + l]; c += xp[p + i] * b; e1 += b * b }
                    best = max(best, c / sqrt(e0 * e1 + 1e-12))
                }
                if best > 0.55 { raw[f + 1] = 1 }
            }
        }
        var out = [UInt8](repeating: 0, count: raw.count)
        if raw.count > 2 { for i in 1..<(raw.count - 1) { out[i] = Int(raw[i - 1]) + Int(raw[i]) + Int(raw[i + 1]) >= 2 ? 1 : 0 } }
        return out
    }
}

/// Apple's on-device speech recognition with word timings. Nothing leaves the device.
enum Transcriber {
    enum Failure: LocalizedError {
        case notAllowed, unavailable
        var errorDescription: String? {
            switch self {
            case .notAllowed: return "Speech recognition is off. Allow BestTake in Settings › Privacy › Speech Recognition."
            case .unavailable: return "Speech recognition isn't available on this device right now."
            }
        }
    }

    static func authorize() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    /// Recognizes the file in ~50-second pieces (the recognizer is most reliable that way) and joins the words.
    static func words(_ url: URL, duration: Double, progress: @escaping (Double) -> Void) async throws -> [BTWord] {
        try await words(url, from: 0, to: duration, progress: progress)
    }

    /// Just one stretch of the file (used to fill in words another recognizer missed).
    static func words(_ url: URL, from: Double, to duration: Double, progress: @escaping (Double) -> Void = { _ in }) async throws -> [BTWord] {
        guard await authorize() else { throw Failure.notAllowed }
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), rec.isAvailable else { throw Failure.unavailable }
        let piece = 50.0
        var all: [BTWord] = []
        var start = from
        while start < duration - 0.05 {
            let len = min(piece, duration - start)
            let clip = try await exportAudio(url, from: start, length: len)
            defer { try? FileManager.default.removeItem(at: clip) }
            let ws = try await recognize(clip, rec)
            all += ws.map { BTWord(w: $0.w, start: $0.start + start, end: $0.end + start) }
            start += piece
            progress(min(1, (start - from) / max(duration - from, 0.1)))
        }
        return all
    }

    private static func recognize(_ url: URL, _ rec: SFSpeechRecognizer) async throws -> [BTWord] {
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = false
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.addsPunctuation = false
        return try await withCheckedThrowingContinuation { c in
            var done = false
            rec.recognitionTask(with: req) { result, error in
                if done { return }
                if let result, result.isFinal {
                    done = true
                    c.resume(returning: result.bestTranscription.segments.map {
                        BTWord(w: $0.substring, start: $0.timestamp, end: $0.timestamp + max(0.05, $0.duration))
                    })
                } else if let error {
                    done = true
                    let ns = error as NSError
                    // "no speech detected" is not a failure: the piece is just silent
                    if ns.code == 1110 || ns.code == 203 { c.resume(returning: []) } else { c.resume(throwing: error) }
                }
            }
        }
    }

    private static func exportAudio(_ url: URL, from: Double, length: Double) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Failure.unavailable }
        ex.outputURL = out
        ex.outputFileType = .m4a
        ex.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: CMTime(seconds: length, preferredTimescale: 600))
        await ex.export()
        guard ex.status == .completed else { throw ex.error ?? Failure.unavailable }
        return out
    }
}

/// Runs the whole AI cut on a project: sound → transcript → best take / dead air / ums → clips.
enum CutPipeline {
    static func run(_ p: BTProject, library: Library, progress: @escaping (Double) -> Void) async throws -> BTProject {
        var p = p
        let url = library.videoURL(p)
        let s16 = try await AudioAnalysis.samples16k(url)
        let wave = AudioAnalysis.peaks(s16, rate: 50)
        let env = AudioAnalysis.envelope(s16, rate: 100)
        let voice = AudioAnalysis.voicing(s16)
        progress(0.08)
        // Whisper on this device (best words + timings); Apple's recognizer if Whisper isn't ready or fails
        var raw: [BTWord]
        if let w = await WhisperTranscriber.shared.wordsIfReady(samples: s16, duration: p.sourceDuration), !w.isEmpty {
            raw = w
            progress(0.93)
        } else {
            raw = try await Transcriber.words(url, duration: p.sourceDuration) { f in progress(0.08 + 0.85 * f) }
        }
        // speech-to-text sometimes skips a stretch (the end of a long video, a fast part): you're clearly
        // talking there but there are no words, so it would be cut as dead air. Listen to those parts again.
        for (a, b) in AudioAnalysis.unheard(raw, voice: voice, duration: p.sourceDuration) {
            if let more = try? await Transcriber.words(url, from: a, to: b) {
                raw += more.filter { w in !raw.contains { abs($0.start - w.start) < 0.05 } }
            }
        }
        raw.sort { $0.start < $1.start }
        var words = CutEngine.prepare(raw, env: env)
        // AI (artifact: claudeFixWords + claudeEdit): Claude → Apple Intelligence → rules
        progress(0.94)
        let offline = library.settings.aiOffline
        let fixedBy = await AIService.fixWords(&words, offlineOK: offline)
        progress(0.97)
        let ai = p.cut.bestTake ? await AIService.edit(words, offlineOK: offline) : nil
        p.aiCuts = ai?.cuts
        p.aiBy = (ai?.by ?? fixedBy)?.rawValue
        p.words = words
        p.waveform = wave
        p.segments = CutEngine.build(words: words, duration: p.sourceDuration, s: p.cut, wave: wave, voice: voice, ai: p.aiCuts)
        p.baseline = p.segments
        Learning.apply(to: &p, library.settings.learn)   // your usual trims, speed, captions
        p.status = "ready"
        progress(1)
        return p
    }
}
