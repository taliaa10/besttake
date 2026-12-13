import Foundation
import AVFoundation
import QuartzCore
import SwiftUI

/// Everything the editor does to one project. Changes save to iCloud right away.
final class EditorModel: ObservableObject {
    @Published var p: BTProject
    @Published var time: Double = 0            // playhead, in output (cut) time
    @Published var playing = false
    @Published var skipCuts = true
    @Published var selectedSeg: UUID?
    @Published var selectedText: UUID?
    @Published var exporting = false
    @Published var exportProgress: Double = 0
    @Published var exportedURL: URL?

    let player = AVPlayer()
    private let library: Library
    private var undoStack: [BTProject] = []
    private var redoStack: [BTProject] = []
    private var observer: Any?
    private var rebuildWork: DispatchWorkItem?
    private var sourceInfo: (size: CGSize, transform: CGAffineTransform)?

    init(project: BTProject, library: Library = .shared) {
        self.p = project
        self.library = library
        if p.segments.isEmpty, p.sourceDuration > 0 { p.segments = [BTSegment(start: 0, end: p.sourceDuration)] }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            guard let self else { return }
            let s = CMTimeGetSeconds(t)
            if s.isFinite { self.time = s }
            self.playing = self.player.rate != 0
        }
        rebuild()
    }

    deinit { if let observer { player.removeTimeObserver(observer) } }

    var sourceURL: URL { library.videoURL(p) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Segments shown on the timeline / played (all of them when Skip cuts is off).
    var shown: [BTSegment] { skipCuts ? p.segments.filter(\.keep) : p.segments }
    var total: Double { shown.reduce(0) { $0 + ($1.keep ? $1.playDuration : $1.duration) } }

    /// Output start time of each shown segment.
    func starts() -> [UUID: Double] {
        var t = 0.0, out: [UUID: Double] = [:]
        for s in shown { out[s.id] = t; t += s.keep ? s.playDuration : s.duration }
        return out
    }

    /// The segment under the playhead, or the one you clicked.
    var target: BTSegment? {
        if let id = selectedSeg, let s = p.segments.first(where: { $0.id == id }) { return s }
        let st = starts()
        return shown.first { s in
            let a = st[s.id] ?? 0
            return time >= a && time < a + (s.keep ? s.playDuration : s.duration)
        } ?? shown.last
    }

    // MARK: History

    private func change(_ f: (inout BTProject) -> Void) {
        undoStack.append(p)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        f(&p)
        commit()
    }

    func undo() { guard let last = undoStack.popLast() else { return }; redoStack.append(p); p = last; commit() }
    func redo() { guard let next = redoStack.popLast() else { return }; undoStack.append(p); p = next; commit() }

    private func commit() {
        library.save(p)
        objectWillChange.send()
        rebuild()
    }

    func saveQuietly() { library.save(p) }

    // MARK: Clip tools (Split · Cut / restore · Flip · Mute · Speed)

    func split() {
        guard let s = target, let i = p.segments.firstIndex(where: { $0.id == s.id }) else { return }
        let start = starts()[s.id] ?? 0
        let into = (time - start) * (s.keep ? s.speed : 1)
        guard into > 0.1, into < s.duration - 0.1 else { Toast.shared.show("Move the playhead into a clip to split it"); return }
        change { p in
            var a = s, b = s
            a.end = s.start + into
            b.id = UUID(); b.start = s.start + into
            p.segments.replaceSubrange(i...i, with: [a, b])
        }
        selectedSeg = nil
    }

    func toggleCut() {
        guard let s = target, let i = p.segments.firstIndex(where: { $0.id == s.id }) else { return }
        change { $0.segments[i].keep.toggle() }
        Toast.shared.show(p.segments[i].keep ? "Clip restored" : "Clip cut")
        selectedSeg = nil
    }

    func flip() {
        guard let s = target, let i = p.segments.firstIndex(where: { $0.id == s.id }) else { return }
        change { $0.segments[i].flipped.toggle() }
    }

    func toggleMute() {
        guard let s = target, let i = p.segments.firstIndex(where: { $0.id == s.id }) else { Toast.shared.show("Click a clip first"); return }
        change { $0.segments[i].muted.toggle() }
    }

    func setSpeed(_ v: Double) {
        guard let s = target, let i = p.segments.firstIndex(where: { $0.id == s.id }) else { return }
        change { $0.segments[i].speed = v }
    }

    func applySpeedToAll() {
        guard let v = target?.speed else { return }
        change { p in for i in p.segments.indices { p.segments[i].speed = v } }
        Toast.shared.show("All clips at \(Self.speedLabel(v))")
    }

    static func speedLabel(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))x" : String(format: "%gx", v) }

    // MARK: Text

    func addText() {
        let t = BTTextOverlay(text: "Text", start: time, end: min(total, time + 3))
        change { $0.texts.append(t) }
        selectedText = t.id
        selectedSeg = nil
    }

    func updateText(_ id: UUID, _ f: (inout BTTextOverlay) -> Void) {
        guard let i = p.texts.firstIndex(where: { $0.id == id }) else { return }
        change { f(&$0.texts[i]) }
    }

    func deleteText(_ id: UUID) {
        change { $0.texts.removeAll { $0.id == id } }
        selectedText = nil
    }

    // MARK: Frame / details

    func setFill(_ fill: Bool) { change { $0.fill = fill } }
    func edit(_ f: (inout BTProject) -> Void) { change(f) }
    func editDetails(_ f: (inout BTReview) -> Void) { f(&p.review); library.save(p) }

    // MARK: Playback

    func togglePlay() {
        if player.rate != 0 { player.pause() } else {
            if time >= total - 0.05 { seek(0) }
            player.play()
        }
    }

    func seek(_ t: Double) {
        time = max(0, min(total, t))
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setSkipCuts(_ on: Bool) { skipCuts = on; rebuild() }

    /// Rebuilds what the player shows after every change (debounced).
    func rebuild() {
        rebuildWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.buildNow() }
        rebuildWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    private func buildNow() {
        let keepTime = time
        Task {
            guard let (comp, video, audioMix) = try? await makeComposition(forExport: false) else { return }
            await MainActor.run {
                let item = AVPlayerItem(asset: comp)
                item.videoComposition = video
                item.audioMix = audioMix
                item.audioTimePitchAlgorithm = .spectral
                self.player.replaceCurrentItem(with: item)
                self.seek(min(keepTime, self.total))
            }
        }
    }

    private func loadSourceInfo(_ asset: AVURLAsset) async throws -> (CGSize, CGAffineTransform) {
        if let s = sourceInfo { return (s.size, s.transform) }
        guard let v = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let size = try await v.load(.naturalSize)
        let tf = try await v.load(.preferredTransform)
        sourceInfo = (size, tf)
        return (size, tf)
    }

    /// The cut, sped-up, flipped, 9:16 version of the project.
    func makeComposition(forExport: Bool) async throws -> (AVMutableComposition, AVMutableVideoComposition, AVMutableAudioMix) {
        let asset = AVURLAsset(url: sourceURL)
        let (natural, pref) = try await loadSourceInfo(asset)
        let comp = AVMutableComposition()
        guard let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let srcV = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let srcA = try await asset.loadTracks(withMediaType: .audio).first
        let at = srcA != nil ? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) : nil

        let height = CGFloat(forExport ? library.settings.exportHeight : 1280)
        let render = CGSize(width: (height * 9 / 16).rounded(), height: height)
        let shownRect = CGRect(origin: .zero, size: natural).applying(pref)
        let srcW = abs(shownRect.width), srcH = abs(shownRect.height)
        let scale = p.fill ? max(render.width / srcW, render.height / srcH) : min(render.width / srcW, render.height / srcH)

        var instructions: [AVMutableVideoCompositionInstruction] = []
        var mixParams: [AVMutableAudioMixInputParameters] = []
        let audioParams = at.map { AVMutableAudioMixInputParameters(track: $0) }
        var cursor = CMTime.zero
        let segs = forExport ? p.segments.filter(\.keep) : shown
        for s in segs {
            let srcRange = CMTimeRange(start: CMTime(seconds: s.start, preferredTimescale: 600), end: CMTime(seconds: s.end, preferredTimescale: 600))
            try vt.insertTimeRange(srcRange, of: srcV, at: cursor)
            if let at, let srcA { try at.insertTimeRange(srcRange, of: srcA, at: cursor) }
            let speed = s.keep ? s.speed : 1
            // exact durations, so the pieces butt up with no gap (a gap makes the preview go black)
            let outDur = speed == 1 ? srcRange.duration : CMTimeMultiplyByFloat64(srcRange.duration, multiplier: 1 / speed)
            if speed != 1 {
                let r = CMTimeRange(start: cursor, duration: srcRange.duration)
                vt.scaleTimeRange(r, toDuration: outDur)
                at?.scaleTimeRange(r, toDuration: outDur)
            }
            let outRange = CMTimeRange(start: cursor, duration: outDur)
            if let audioParams {
                let silent = s.muted || p.review.muteAll || (!s.keep && !forExport)
                audioParams.setVolume(silent ? 0 : 1, at: cursor)
            }
            // place the picture: preferred transform → (flip) → scale → center
            var tf = pref.concatenating(CGAffineTransform(translationX: -shownRect.minX, y: -shownRect.minY))
            if s.flipped { tf = tf.concatenating(CGAffineTransform(scaleX: -1, y: 1)).concatenating(CGAffineTransform(translationX: srcW, y: 0)) }
            tf = tf.concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: (render.width - srcW * scale) / 2, y: (render.height - srcH * scale) / 2))
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = outRange
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vt)
            layer.setTransform(tf, at: cursor)
            if !s.keep && !forExport { layer.setOpacity(0.35, at: cursor) }
            ins.layerInstructions = [layer]
            instructions.append(ins)
            cursor = cursor + outDur
        }
        // the last instruction must reach the very end of the composition
        if let last = instructions.last {
            let end = comp.duration
            last.timeRange = CMTimeRange(start: last.timeRange.start, end: max(end, last.timeRange.end))
        }
        if let audioParams { mixParams.append(audioParams) }
        let video = AVMutableVideoComposition()
        video.renderSize = render
        video.frameDuration = CMTime(value: 1, timescale: Int32(forExport ? library.settings.exportFPS : 30))
        video.instructions = instructions
        let mix = AVMutableAudioMix()
        mix.inputParameters = mixParams
        return (comp, video, mix)
    }

    // MARK: Approve · Export

    @discardableResult
    func approve() -> Bool {
        guard library.product(for: p) != nil else { Toast.shared.show("Pick a product in Post details first"); return false }
        editDetails { $0.approved = true; $0.approvedAt = Date() }
        objectWillChange.send()
        return true
    }

    /// The next video waiting for review (oldest first), for "Approve & next".
    var nextReview: BTProject? {
        library.projects.filter { $0.id != p.id && $0.stage == .review }.sorted { $0.created < $1.created }.first
    }

    func export() {
        guard !exporting else { return }
        exporting = true
        exportProgress = 0
        exportedURL = nil
        player.pause()
        Task {
            do {
                let (comp, video, mix) = try await makeComposition(forExport: true)
                addTextLayers(to: video)
                let brand = library.product(for: p)?.brand ?? "No product"
                let dir = library.exportsDir.appendingPathComponent(brand, isDirectory: true).appendingPathComponent("Approved", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let safe = p.name.replacingOccurrences(of: "/", with: "-")
                let out = dir.appendingPathComponent("\(safe).mp4")
                try? FileManager.default.removeItem(at: out)
                guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.featureUnsupported) }
                ex.outputURL = out
                ex.outputFileType = .mp4
                ex.videoComposition = video
                ex.audioMix = mix
                ex.audioTimePitchAlgorithm = .spectral
                let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                    DispatchQueue.main.async { self?.exportProgress = Double(ex.progress) }
                }
                await ex.export()
                timer.invalidate()
                guard ex.status == .completed else { throw ex.error ?? CocoaError(.fileWriteUnknown) }
                await MainActor.run {
                    self.exportedURL = out
                    self.exportProgress = 1
                    self.exporting = false
                }
            } catch {
                await MainActor.run {
                    self.exporting = false
                    Toast.shared.show("Export failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Burns the text overlays into the exported video.
    private func addTextLayers(to video: AVMutableVideoComposition) {
        guard !p.texts.isEmpty else { return }
        let size = video.renderSize
        let parent = CALayer(), videoLayer = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        videoLayer.frame = parent.frame
        parent.addSublayer(videoLayer)
        #if os(macOS)
        parent.isGeometryFlipped = true
        #endif
        let unit = size.width / 390
        for t in p.texts {
            let fontSize = 17 * t.size * unit
            let layer = CATextLayer()
            layer.string = t.text
            layer.font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
            layer.fontSize = fontSize
            layer.alignmentMode = .center
            layer.isWrapped = true
            layer.foregroundColor = CGColor.fromHex(t.textColor)
            layer.backgroundColor = CGColor.fromHex(t.boxColor)
            layer.cornerRadius = 4 * unit
            let w = size.width * 0.8
            let h = fontSize * 1.5 * CGFloat(max(1, Int(ceil(Double(t.text.count) * Double(fontSize) * 0.55 / Double(w)))))
            #if os(macOS)
            let y = size.height * t.y - h / 2
            #else
            let y = size.height * (1 - t.y) - h / 2
            #endif
            layer.frame = CGRect(x: size.width * t.x - w / 2, y: y, width: w, height: h)
            layer.contentsScale = 2
            layer.opacity = 0
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 1; show.toValue = 1
            show.beginTime = max(AVCoreAnimationBeginTimeAtZero, t.start)
            show.duration = max(0.05, t.end - t.start)
            show.isRemovedOnCompletion = false
            layer.add(show, forKey: "show")
            parent.addSublayer(layer)
        }
        video.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)
    }
}

extension CGColor {
    static func fromHex(_ s: String) -> CGColor {
        let h = UInt32(s.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFFFFF
        return CGColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hexString s: String) {
        self.init(hex: UInt32(s.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFFFFF)
    }
}
