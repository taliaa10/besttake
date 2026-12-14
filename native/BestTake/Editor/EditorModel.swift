import Foundation
import AVFoundation
import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Everything the editor does to one project. Changes save to iCloud right away.
final class EditorModel: ObservableObject {
    @Published var p: BTProject
    @Published var time: Double = 0            // playhead, in output (cut) time
    @Published var playing = false
    @Published var skipCuts = true
    @Published var selectedSeg: UUID?
    @Published var selectedText: UUID?
    @Published var selectedImage: UUID?
    @Published var selectedSound: UUID?
    @Published var exporting = false
    @Published var exportProgress: Double = 0
    @Published var exportedURL: URL?
    @Published var recutting = false
    @Published var recutProgress: Double = 0

    let player = AVPlayer()
    let library: Library
    private var undoStack: [BTProject] = []
    private var redoStack: [BTProject] = []
    private var observer: Any?
    private var rebuildWork: DispatchWorkItem?
    private var infoCache: [String: (size: CGSize, transform: CGAffineTransform)] = [:]
    private var previewPlayer: AVAudioPlayer?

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

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func url(for s: BTSegment) -> URL {
        if let src = s.source { return library.clipsDir.appendingPathComponent(src) }
        return library.videoURL(p)
    }

    /// Segments shown on the timeline / played (all of them when Skip cuts is off).
    var shown: [BTSegment] { skipCuts ? p.segments.filter(\.keep) : p.segments }
    func length(_ s: BTSegment) -> Double { s.keep ? s.playDuration : s.duration }
    var total: Double { shown.reduce(0) { $0 + length($1) } }

    /// Output start time of each shown segment.
    func starts() -> [UUID: Double] {
        var t = 0.0, out: [UUID: Double] = [:]
        for s in shown { out[s.id] = t; t += length(s) }
        return out
    }

    /// Source time (in the project's own video) → output time, or nil if that moment is cut.
    func outTime(_ src: Double) -> Double? {
        var t = 0.0
        for s in shown {
            if s.source == nil, src >= s.start, src < s.end { return t + (src - s.start) / (s.keep ? s.speed : 1) }
            t += length(s)
        }
        return nil
    }

    /// The segment under the playhead, or the one you clicked.
    var target: BTSegment? {
        if let id = selectedSeg, let s = p.segments.first(where: { $0.id == id }) { return s }
        let st = starts()
        return shown.first { s in let a = st[s.id] ?? 0; return time >= a && time < a + length(s) } ?? shown.last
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
    func edit(_ f: (inout BTProject) -> Void) { change(f) }
    func editDetails(_ f: (inout BTReview) -> Void) { f(&p.review); library.save(p) }

    // MARK: Clip tools (Split · Cut / restore · Flip · Mute · Speed · Trim)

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

    /// Drag a clip's edge on the timeline: moves its start or end (in its own video's time).
    func trim(_ id: UUID, startBy: Double = 0, endBy: Double = 0) {
        guard let i = p.segments.firstIndex(where: { $0.id == id }) else { return }
        let src = p.segments[i].source
        let maxEnd = src == nil ? p.sourceDuration : Library.duration(of: library.clipsDir.appendingPathComponent(src!))
        change { p in
            var s = p.segments[i]
            s.start = min(max(0, s.start + startBy), s.end - 0.1)
            s.end = max(min(maxEnd, s.end + endBy), s.start + 0.1)
            p.segments[i] = s
        }
    }

    /// Moves a clip earlier or later in the timeline.
    func move(_ id: UUID, by steps: Int) {
        guard let i = p.segments.firstIndex(where: { $0.id == id }) else { return }
        let j = max(0, min(p.segments.count - 1, i + steps))
        guard j != i else { return }
        change { p in let s = p.segments.remove(at: i); p.segments.insert(s, at: j) }
    }

    static func speedLabel(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))x" : String(format: "%gx", v) }

    // MARK: Clips from the Text posts library

    func addClip(_ c: BTLibraryClip) {
        let seg = BTSegment(start: 0, end: max(0.2, c.duration), source: c.file)
        let after = target.flatMap { t in p.segments.firstIndex { $0.id == t.id } }
        change { p in if let after { p.segments.insert(seg, at: after + 1) } else { p.segments.append(seg) } }
        Toast.shared.show("Clip added")
    }

    func replaceClip(_ c: BTLibraryClip) {
        guard let s = target, let i = p.segments.firstIndex(where: { $0.id == s.id }) else { Toast.shared.show("Click a clip first"); return }
        change { p in p.segments[i].source = c.file; p.segments[i].start = 0; p.segments[i].end = max(0.2, c.duration) }
        Toast.shared.show("Clip replaced")
    }

    // MARK: Text

    func addText() {
        let t = BTTextOverlay(text: "Text", start: time, end: min(max(total, time + 0.5), time + 3))
        change { $0.texts.append(t) }
        selectedText = t.id; selectedSeg = nil; selectedImage = nil; selectedSound = nil
    }

    func updateText(_ id: UUID, _ f: (inout BTTextOverlay) -> Void) {
        guard let i = p.texts.firstIndex(where: { $0.id == id }) else { return }
        change { f(&$0.texts[i]) }
    }

    func deleteText(_ id: UUID) { change { $0.texts.removeAll { $0.id == id } }; selectedText = nil }

    // MARK: Pictures

    func addImage(_ url: URL) {
        guard let file = library.importImage(url, into: p) else { Toast.shared.show("Couldn't add that picture"); return }
        let img = BTImageOverlay(file: file, start: time, end: min(max(total, time + 0.5), time + 3))
        change { $0.images.append(img) }
        selectedImage = img.id; selectedText = nil; selectedSeg = nil; selectedSound = nil
    }

    func updateImage(_ id: UUID, _ f: (inout BTImageOverlay) -> Void) {
        guard let i = p.images.firstIndex(where: { $0.id == id }) else { return }
        change { f(&$0.images[i]) }
    }

    func deleteImage(_ id: UUID) { change { $0.images.removeAll { $0.id == id } }; selectedImage = nil }
    func imageURL(_ i: BTImageOverlay) -> URL { library.folder(p).appendingPathComponent(i.file) }

    // MARK: Sounds

    func addSound(_ s: BTSoundItem) {
        let placed = BTPlacedSound(soundID: s.id, name: s.name, at: time, duration: s.duration)
        change { $0.sounds.append(placed) }
        selectedSound = placed.id; selectedText = nil; selectedImage = nil; selectedSeg = nil
    }

    func updateSound(_ id: UUID, _ f: (inout BTPlacedSound) -> Void) {
        guard let i = p.sounds.firstIndex(where: { $0.id == id }) else { return }
        change { f(&$0.sounds[i]) }
    }

    func deleteSound(_ id: UUID) { change { $0.sounds.removeAll { $0.id == id } }; selectedSound = nil }

    func preview(_ s: BTSoundItem) {
        guard let u = library.soundURL(s) else { return }
        previewPlayer = try? AVAudioPlayer(contentsOf: u)
        previewPlayer?.play()
    }

    // MARK: Quick actions (punch in · quick zoom · slow push)

    static let quickSizes: [(String, Double)] = [("Small", 1.08), ("Medium", 1.15), ("Large", 1.25)]

    func quick(_ kind: BTEffect.Kind, scale: Double, zoomOut: Bool = false) {
        guard let s = target else { Toast.shared.show("Pick a clip"); return }
        let into = max(0, time - (starts()[s.id] ?? 0)) * (s.keep ? s.speed : 1)
        change { p in
            p.effects.removeAll { $0.segmentID == s.id && $0.kind == kind }
            p.effects.append(BTEffect(kind: kind, segmentID: s.id, scale: scale, zoomOut: zoomOut, at: into))
        }
    }

    func resetQuick(_ kind: BTEffect.Kind) {
        guard let s = target else { return }
        change { $0.effects.removeAll { $0.segmentID == s.id && $0.kind == kind } }
    }

    // MARK: Captions + transcript

    /// Caption chunks in output time: N words at a time from what you said (kept words only).
    func captionChunks() -> [(text: String, start: Double, end: Double)] {
        let n = max(1, p.captions.words)
        var kept: [(String, Double, Double)] = []
        for w in p.words where !w.auto && !CutEngine.fillers.contains(CutEngine.norm(w.w)) {
            if let a = outTime(w.mid) { kept.append((w.w, a - (w.mid - w.start), a + (w.end - w.mid))) }
        }
        var out: [(text: String, start: Double, end: Double)] = []
        var i = 0
        while i < kept.count {
            let chunk = Array(kept[i..<min(kept.count, i + n)])
            var text = chunk.map(\.0).joined(separator: " ")
            if p.captions.upper { text = text.uppercased() }
            let end = i + n < kept.count ? kept[i + n].1 : chunk[chunk.count - 1].2 + 0.4
            out.append((text, chunk[0].1, max(chunk[0].1 + 0.1, end)))
            i += n
        }
        return out
    }

    func currentCaption() -> String? {
        guard p.captions.enabled else { return nil }
        return captionChunks().first { time >= $0.start && time < $0.end }?.text
    }

    /// Fix a misheard word (artifact: double-click a word in the transcript).
    func fixWord(at index: Int, to text: String) {
        guard p.words.indices.contains(index) else { return }
        change { $0.words[index].w = text }
    }

    /// Re-runs the AI cut on this video. Your text, sounds and pictures stay.
    func recut() {
        guard !recutting else { return }
        recutting = true; recutProgress = 0
        player.pause()
        let snapshot = p
        let lib = library
        Task {
            do {
                let done = try await CutPipeline.run(snapshot, library: lib) { f in DispatchQueue.main.async { self.recutProgress = f } }
                await MainActor.run {
                    self.change { $0.segments = done.segments; $0.baseline = done.baseline; $0.words = done.words; $0.waveform = done.waveform; $0.status = "ready" }
                    self.recutting = false
                    Toast.shared.show("AI cut done: \(btTime(snapshot.sourceDuration)) → \(btTime(self.p.cutDuration))")
                }
            } catch {
                await MainActor.run { self.recutting = false; Toast.shared.show(error.localizedDescription) }
            }
        }
    }

    func setFill(_ fill: Bool) { change { $0.fill = fill } }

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

    func rebuild() {
        rebuildWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.buildNow() }
        rebuildWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    private func buildNow() {
        let keepTime = time
        Task {
            guard let built = try? await makeComposition(forExport: false) else { return }
            await MainActor.run {
                let item = AVPlayerItem(asset: built.0)
                item.videoComposition = built.1
                item.audioMix = built.2
                item.audioTimePitchAlgorithm = .spectral
                self.player.replaceCurrentItem(with: item)
                self.seek(min(keepTime, self.total))
            }
        }
    }

    private func info(_ url: URL, _ track: AVAssetTrack) async throws -> (CGSize, CGAffineTransform) {
        if let c = infoCache[url.path] { return (c.size, c.transform) }
        let size = try await track.load(.naturalSize)
        let tf = try await track.load(.preferredTransform)
        infoCache[url.path] = (size, tf)
        return (size, tf)
    }

    /// Where a clip's picture goes on the 9:16 frame (preferred transform → flip → fill/fit → zoom → center).
    private static func placement(natural: CGSize, pref: CGAffineTransform, flipped: Bool, fill: Bool, render: CGSize, zoom: CGFloat) -> CGAffineTransform {
        let shownRect = CGRect(origin: .zero, size: natural).applying(pref)
        let srcW = abs(shownRect.width), srcH = abs(shownRect.height)
        let fit = fill ? max(render.width / srcW, render.height / srcH) : min(render.width / srcW, render.height / srcH)
        var base = pref.concatenating(CGAffineTransform(translationX: -shownRect.minX, y: -shownRect.minY))
        if flipped { base = base.concatenating(CGAffineTransform(scaleX: -1, y: 1)).concatenating(CGAffineTransform(translationX: srcW, y: 0)) }
        let k = fit * zoom
        return base.concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(translationX: (render.width - srcW * k) / 2, y: (render.height - srcH * k) / 2))
    }

    /// The cut, sped-up, flipped, zoomed, 9:16 version of the project, with your sounds mixed in.
    func makeComposition(forExport: Bool) async throws -> (AVMutableComposition, AVMutableVideoComposition, AVMutableAudioMix) {
        let comp = AVMutableComposition()
        guard let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.featureUnsupported) }

        let height = CGFloat(forExport ? library.settings.exportHeight : 1280)
        let render = CGSize(width: (height * 9 / 16).rounded(), height: height)
        var instructions: [AVMutableVideoCompositionInstruction] = []
        let voice = AVMutableAudioMixInputParameters(track: at)
        var assets: [String: AVURLAsset] = [:]
        var cursor = CMTime.zero
        let segs = forExport ? p.segments.filter(\.keep) : shown

        for s in segs {
            let u = url(for: s)
            let asset = assets[u.path] ?? AVURLAsset(url: u)
            assets[u.path] = asset
            guard let srcV = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let srcA = try await asset.loadTracks(withMediaType: .audio).first
            let (natural, pref) = try await info(u, srcV)
            let srcRange = CMTimeRange(start: CMTime(seconds: s.start, preferredTimescale: 600), end: CMTime(seconds: s.end, preferredTimescale: 600))
            try vt.insertTimeRange(srcRange, of: srcV, at: cursor)
            if let srcA { try at.insertTimeRange(srcRange, of: srcA, at: cursor) } else { at.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: srcRange.duration)) }
            let speed = s.keep ? s.speed : 1
            // exact durations, so the pieces butt up with no gap (a gap makes the preview go black)
            let outDur = speed == 1 ? srcRange.duration : CMTimeMultiplyByFloat64(srcRange.duration, multiplier: 1 / speed)
            if speed != 1 {
                let r = CMTimeRange(start: cursor, duration: srcRange.duration)
                vt.scaleTimeRange(r, toDuration: outDur)
                at.scaleTimeRange(r, toDuration: outDur)
            }
            let outRange = CMTimeRange(start: cursor, duration: outDur)
            let silent = s.muted || p.review.muteAll || (!s.keep && !forExport)
            voice.setVolume(silent ? 0 : 1, at: cursor)

            let fill = p.fill
            func placed(_ zoom: CGFloat) -> CGAffineTransform {
                EditorModel.placement(natural: natural, pref: pref, flipped: s.flipped, fill: fill, render: render, zoom: zoom)
            }
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vt)
            let fx = p.effects.filter { $0.segmentID == s.id }
            let punch = CGFloat(fx.first { $0.kind == .punch }?.scale ?? 1)
            if let push = fx.first(where: { $0.kind == .push }) {
                let a: CGFloat = push.zoomOut ? CGFloat(push.scale) : 1
                let b: CGFloat = push.zoomOut ? 1 : CGFloat(push.scale)
                layer.setTransformRamp(fromStart: placed(punch * a), toEnd: placed(punch * b), timeRange: outRange)
            } else if let z = fx.first(where: { $0.kind == .zoom }) {
                let snap = cursor + CMTime(seconds: z.at / speed, preferredTimescale: 600)
                let before: CGFloat = z.zoomOut ? CGFloat(z.scale) : 1
                let after: CGFloat = z.zoomOut ? 1 : CGFloat(z.scale)
                layer.setTransform(placed(punch * before), at: cursor)
                if snap < cursor + outDur { layer.setTransform(placed(punch * after), at: snap) }
            } else {
                layer.setTransform(placed(punch), at: cursor)
            }
            if !s.keep && !forExport { layer.setOpacity(0.35, at: cursor) }
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = outRange
            ins.layerInstructions = [layer]
            instructions.append(ins)
            cursor = cursor + outDur
        }
        if let last = instructions.last {
            last.timeRange = CMTimeRange(start: last.timeRange.start, end: max(comp.duration, last.timeRange.end))
        }

        // sounds: their own tracks, with volume, fades, and "lower my voice under it"
        var params = [voice]
        for snd in p.sounds {
            guard let item = library.soundItem(snd.soundID), let su = library.soundURL(item) else { continue }
            let sa = AVURLAsset(url: su)
            guard let src = try await sa.loadTracks(withMediaType: .audio).first,
                  let st = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let full = try await sa.load(.duration)
            let room = CMTime(seconds: max(0.05, cursor.seconds - snd.at), preferredTimescale: 600)
            let dur = min(full, room)
            guard dur.seconds > 0.02 else { continue }
            let start = CMTime(seconds: snd.at, preferredTimescale: 600)
            try st.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: src, at: start)
            let sp = AVMutableAudioMixInputParameters(track: st)
            let vol = Float(snd.volume)
            if snd.fadeIn > 0 {
                sp.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: start, duration: CMTime(seconds: snd.fadeIn, preferredTimescale: 600)))
            } else { sp.setVolume(vol, at: start) }
            if snd.fadeOut > 0 {
                let fs = start + dur - CMTime(seconds: min(snd.fadeOut, dur.seconds), preferredTimescale: 600)
                sp.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: fs, end: start + dur))
            }
            params.append(sp)
            if snd.duck {
                voice.setVolume(0.35, at: start)
                voice.setVolume(1, at: start + dur)
            }
        }

        let video = AVMutableVideoComposition()
        video.renderSize = render
        video.frameDuration = CMTime(value: 1, timescale: Int32(forExport ? library.settings.exportFPS : 30))
        video.instructions = instructions
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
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
                let built = try await makeComposition(forExport: true)
                addOverlayLayers(to: built.1)
                let brand = library.product(for: p)?.brand ?? "No product"
                let content = ExportFolder.resolve()
                let scoped = content?.startAccessingSecurityScopedResource() ?? false
                defer { if scoped { content?.stopAccessingSecurityScopedResource() } }
                let dir = (content ?? library.exportsDir).appendingPathComponent(brand, isDirectory: true).appendingPathComponent("Approved", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let out = dir.appendingPathComponent("\(p.name.replacingOccurrences(of: "/", with: "-")).mp4")
                try? FileManager.default.removeItem(at: out)
                guard let ex = AVAssetExportSession(asset: built.0, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.featureUnsupported) }
                ex.outputURL = out
                ex.outputFileType = .mp4
                ex.videoComposition = built.1
                ex.audioMix = built.2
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
                    self.editDetails { $0.exported = self.p.review.approved }
                }
            } catch {
                await MainActor.run {
                    self.exporting = false
                    Toast.shared.show("Export failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Burns text, pictures and captions into the exported video.
    private func addOverlayLayers(to video: AVMutableVideoComposition) {
        let chunks = p.captions.enabled ? captionChunks() : []
        guard !p.texts.isEmpty || !p.images.isEmpty || !chunks.isEmpty else { return }
        let size = video.renderSize
        let parent = CALayer(), videoLayer = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        videoLayer.frame = parent.frame
        parent.addSublayer(videoLayer)
        #if os(macOS)
        parent.isGeometryFlipped = true
        #endif
        let unit = size.width / 390
        func yFor(_ y: Double) -> CGFloat {
            #if os(macOS)
            return size.height * CGFloat(y)
            #else
            return size.height * CGFloat(1 - y)
            #endif
        }
        func showOnly(_ l: CALayer, _ a: Double, _ b: Double) {
            l.opacity = 0
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 1; show.toValue = 1
            show.beginTime = max(AVCoreAnimationBeginTimeAtZero, a)
            show.duration = max(0.05, b - a)
            show.isRemovedOnCompletion = false
            l.add(show, forKey: "show")
        }
        func textLayer(_ text: String, fontSize: CGFloat, color: CGColor, box: CGColor?, maxW: CGFloat, outline: Bool = false) -> CATextLayer {
            // TikTok Sans Medium (500), tracking -1%, centered: the artifact's text drawing
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineHeightMultiple = 1.16
            var attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): BTFonts.ctFont(fontSize),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                NSAttributedString.Key(kCTKernAttributeName as String): -0.01 * fontSize,
                .paragraphStyle: para,
            ]
            if outline {   // black outline, 16% of the size (half sits under the fill)
                attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
                attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = -16.0
            }
            let l = CATextLayer()
            l.string = NSAttributedString(string: text, attributes: attrs)
            l.alignmentMode = .center
            l.isWrapped = true
            if let box { l.backgroundColor = box }
            l.cornerRadius = fontSize * 0.26
            l.contentsScale = 2
            let lines = max(1, Int(ceil(Double(text.count) * Double(fontSize) * 0.52 / Double(maxW))))
            l.bounds = CGRect(x: 0, y: 0, width: maxW, height: fontSize * 1.16 * CGFloat(lines) + fontSize * 0.3)
            return l
        }
        for i in p.images {
            #if os(macOS)
            let cg = NSImage(contentsOf: imageURL(i))?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #else
            let cg = UIImage(contentsOfFile: imageURL(i).path)?.cgImage
            #endif
            guard let cg else { continue }
            let l = CALayer()
            l.contents = cg
            let w = size.width * CGFloat(i.width), h = w * CGFloat(cg.height) / CGFloat(max(1, cg.width))
            l.bounds = CGRect(x: 0, y: 0, width: w, height: h)
            l.position = CGPoint(x: size.width * CGFloat(i.x), y: yFor(i.y))
            l.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(i.rotation * .pi / 180)))
            showOnly(l, i.start, i.end)
            parent.addSublayer(l)
        }
        for t in p.texts {
            let box: CGColor? = t.boxColor.count > 7 ? nil : CGColor.fromHex(t.boxColor)
            let l = textLayer(t.text, fontSize: CGFloat(17 * t.size) * unit, color: CGColor.fromHex(t.textColor), box: box, maxW: size.width * 0.8)
            l.position = CGPoint(x: size.width * CGFloat(t.x), y: yFor(t.y))
            l.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(t.rotation * .pi / 180)))
            showOnly(l, t.start, t.end)
            parent.addSublayer(l)
        }
        let capSize = CGFloat(p.captions.size) * size.width / 1080
        for c in chunks {
            let l = textLayer(c.text, fontSize: capSize, color: CGColor.fromHex(p.captions.color), box: nil, maxW: size.width * 0.86, outline: true)
            l.position = CGPoint(x: size.width / 2, y: yFor(p.captions.y))
            showOnly(l, c.start, c.end)
            parent.addSublayer(l)
        }
        video.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)
    }
}

extension CGColor {
    static func fromHex(_ s: String) -> CGColor {
        let h = UInt32(s.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6), radix: 16) ?? 0xFFFFFF
        return CGColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hexString s: String) {
        let clean = s.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if clean.count > 6 { self = .clear; return }
        self.init(hex: UInt32(clean, radix: 16) ?? 0xFFFFFF)
    }
}
