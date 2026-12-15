import Foundation
import SwiftUI
import WhisperKit

/// What Settings shows about Whisper.
@MainActor final class WhisperStatus: ObservableObject {
    static let shared = WhisperStatus()
    enum State: Equatable { case notDownloaded, downloading(Double), preparing, ready, failed(String) }
    @Published var state: State = WhisperTranscriber.isDownloaded ? .preparing : .notDownloaded
    @Published var idle = true    // nothing is happening right now (so "preparing" means "not loaded yet")
}

/// Whisper speech-to-text on this device (WhisperKit, Core ML): more accurate words and word timings
/// than Apple's recognizer, which makes every cut decision better. Free and private: the audio never
/// leaves the device. The model downloads once (a few hundred MB) and is kept in Application Support.
/// If anything goes wrong, the app falls back to Apple's recognizer (Transcriber).
actor WhisperTranscriber {
    static let shared = WhisperTranscriber()
    private var pipe: WhisperKit?
    private var loading: Task<WhisperKit, Error>?

    /// Mac: large-v3 turbo (most accurate). iPhone: WhisperKit's pick for this phone: the large model
    /// takes many minutes to download and get ready on a phone, and drains the battery doing it.
    static var modelName: String {
        let s = WhisperKit.recommendedModels()
        #if os(macOS)
        return s.supported.first { $0.contains("large-v3") && $0.contains("turbo") && !s.disabled.contains($0) } ?? s.default
        #else
        return s.default
        #endif
    }

    /// The downloaded model's folder, if it's on this device.
    static var localFolder: URL? {
        let name = modelName
        guard let e = FileManager.default.enumerator(at: modelsDir, includingPropertiesForKeys: nil) else { return nil }
        for case let u as URL in e where u.lastPathComponent == name || u.lastPathComponent.hasSuffix(name) {
            let fm = FileManager.default
            if ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"].allSatisfy({ fm.fileExists(atPath: u.appendingPathComponent($0).path) }) { return u }
        }
        return nil
    }
    /// Is the model already on this device? (Then loading it is quick and needs no internet.)
    static var isDownloaded: Bool { localFolder != nil }

    /// App open: load Whisper in the background so the first video already uses it.
    /// Only when it's already downloaded: the first big download never starts just from opening the app.
    func warmUpIfDownloaded() { if Self.isDownloaded { warmUp() } }

    /// True once the model is downloaded and loaded.
    var isReady: Bool { pipe != nil }

    /// Start getting the model ready in the background (download once, then load). Cuts never wait for this:
    /// until it's ready they use Apple's recognizer.
    func warmUp() {
        guard pipe == nil, loading == nil else { return }
        Task { _ = try? await self.load() }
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
            @Sendable func set(_ st: WhisperStatus.State) { Task { @MainActor in WhisperStatus.shared.state = st; WhisperStatus.shared.idle = false } }
            func download() async throws -> URL {
                set(.downloading(0))
                return try await WhisperKit.download(variant: Self.modelName, downloadBase: Self.modelsDir) { p in
                    set(.downloading(p.fractionCompleted))
                }
            }
            func open(_ folder: URL) async throws -> WhisperKit {
                set(.preparing)
                let cfg = WhisperKitConfig(model: Self.modelName, downloadBase: Self.modelsDir, modelFolder: folder.path,
                                           verbose: false, logLevel: .error, prewarm: false, load: true, download: false)
                return try await WhisperKit(cfg)
            }
            if let f = Self.localFolder, let w = try? await open(f) { return w }
            return try await open(try await download())   // not here yet, or a half-finished download: get it (finished files are kept)
        }
        loading = t
        do {
            let p = try await t.value
            pipe = p
            loading = nil
            Task { @MainActor in WhisperStatus.shared.state = .ready; WhisperStatus.shared.idle = true }
            return p
        } catch {
            loading = nil
            let msg = (error as NSError).localizedDescription
            Task { @MainActor in WhisperStatus.shared.state = .failed(msg); WhisperStatus.shared.idle = true }
            throw error
        }
    }

    /// Words with start/end times, from 16 kHz mono samples (AudioAnalysis.samples16k).
    /// Returns nil when the model isn't ready yet (it starts getting ready), or when Whisper is too slow:
    /// the cut then uses Apple's recognizer instead of sitting stuck.
    func wordsIfReady(samples: [Float], duration: Double) async -> [BTWord]? {
        if pipe == nil {
            warmUp()
            // already downloaded and loading from the phone/Mac itself: that's quick, so wait a little for it
            if Self.isDownloaded { for _ in 0..<40 where pipe == nil { try? await Task.sleep(for: .milliseconds(500)) } }
        }
        guard let p = pipe else { return nil }
        let limit = max(45, duration * 1.5)
        nonisolated(unsafe) let pp = p
        return await withCheckedContinuation { (c: CheckedContinuation<[BTWord]?, Never>) in
            let once = ResumeOnce(c)
            let t = Task { once.resume(try? await Self.transcribe(pp, samples)) }
            Task { try? await Task.sleep(for: .seconds(limit)); t.cancel(); once.resume(nil) }   // too slow: use Apple's
        }
    }

    func words(samples: [Float]) async throws -> [BTWord] {
        guard !samples.isEmpty else { return [] }
        let p = try await load()
        return try await Self.transcribe(p, samples)
    }

    private static func transcribe(_ p: WhisperKit, _ samples: [Float]) async throws -> [BTWord] {
        guard !samples.isEmpty else { return [] }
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

/// Resumes a continuation only once (whichever finishes first: Whisper or the time limit).
private final class ResumeOnce: @unchecked Sendable {
    private var c: CheckedContinuation<[BTWord]?, Never>?
    private let lock = NSLock()
    init(_ c: CheckedContinuation<[BTWord]?, Never>) { self.c = c }
    func resume(_ v: [BTWord]?) {
        lock.lock(); let k = c; c = nil; lock.unlock()
        k?.resume(returning: v)
    }
}
