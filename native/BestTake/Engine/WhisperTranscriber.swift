import Foundation
import WhisperKit

/// Whisper speech-to-text on this device (WhisperKit, Core ML): more accurate words and word timings
/// than Apple's recognizer, which makes every cut decision better. Free and private: the audio never
/// leaves the device. The model downloads once (a few hundred MB) and is kept in Application Support.
/// If anything goes wrong, the app falls back to Apple's recognizer (Transcriber).
actor WhisperTranscriber {
    static let shared = WhisperTranscriber()
    private var pipe: WhisperKit?
    private var loading: Task<WhisperKit, Error>?

    /// Most accurate model this device handles well: large-v3 turbo if supported, else WhisperKit's pick.
    static var modelName: String {
        let s = WhisperKit.recommendedModels()
        return s.supported.first { $0.contains("large-v3") && $0.contains("turbo") && !s.disabled.contains($0) } ?? s.default
    }

    private static var modelsDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WhisperModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func load() async throws -> WhisperKit {
        if let pipe { return pipe }
        if let loading { return try await loading.value }
        let t = Task { () throws -> WhisperKit in
            let cfg = WhisperKitConfig(model: Self.modelName, downloadBase: Self.modelsDir,
                                       verbose: false, logLevel: .error, prewarm: false, load: true, download: true)
            return try await WhisperKit(cfg)
        }
        loading = t
        do {
            let p = try await t.value
            pipe = p
            loading = nil
            return p
        } catch {
            loading = nil
            throw error
        }
    }

    /// Words with start/end times, from 16 kHz mono samples (AudioAnalysis.samples16k).
    func words(samples: [Float]) async throws -> [BTWord] {
        guard !samples.isEmpty else { return [] }
        let p = try await load()
        let opts = DecodingOptions(verbose: false, task: .transcribe, language: "en", temperature: 0,
                                   skipSpecialTokens: true, wordTimestamps: true, chunkingStrategy: .vad)
        let results = try await p.transcribe(audioArray: samples, decodeOptions: opts)
        var out: [BTWord] = []
        for r in results {
            for seg in r.segments {
                for w in seg.words ?? [] {
                    let text = w.word.trimmingCharacters(in: .whitespacesAndNewlines)
                    // skip special tokens and Whisper's notes like [BLANK_AUDIO] / (music)
                    if text.isEmpty || text.hasPrefix("<|") || text.hasPrefix("[") || text.hasPrefix("(") { continue }
                    let start = Double(w.start), end = max(Double(w.end), Double(w.start) + 0.05)
                    out.append(BTWord(w: text, start: start, end: end))
                }
            }
        }
        return out.sorted { $0.start < $1.start }
    }
}
