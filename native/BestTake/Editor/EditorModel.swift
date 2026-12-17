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
    @Published var peekTime: Double?          // hover preview: the moment under the mouse (the playhead stays put)
    var shownTime: Double { peekTime ?? time } // what the preview shows: text, pictures and stickers follow it
    @Published var playing = false
    @Published var skipCuts = true
    @Published var selectedSeg: UUID?
    @Published var pickedSegs: Set<UUID> = []   // Shift/⌘-click on the timeline: several clips (Save to my clips, etc.)
    @Published var savingClip = false
    @Published var saveClipProgress: Double = 0
    @Published var selectedText: UUID?
    @Published var selectedImage: UUID?
    @Published var selectedSound: UUID?
    @Published var selectedSticker: UUID?
    @Published var exporting = false
    @Published var exportProgress: Double = 0
    @Published var exportedURL: URL?
    @Published var exportError: String?
    @Published var exportLabel = "Getting ready…"
    private var session: AVAssetExportSession?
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
    private var sourceFPS: Int32 = 30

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
        let url = library.videoURL(p)
        Task { [weak self] in
            if let t = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first, let r = try? await t.load(.nominalFrameRate), r > 1 {
                await MainActor.run { self?.sourceFPS = Int32(min(60, max(24, r.rounded()))) }
            }
        }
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
    /// The clip playing at the playhead (ignores what's selected): the transcript follows it.
    var playingSeg: UUID? {
        let st = starts()
        return shown.first { s in let a = st[s.id] ?? 0; return time >= a && time < a + length(s) }?.id
    }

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
        change { $0.segments[i].keep.toggle(); if !$0.segments[i].keep { $0.segments[i].reason = "manual" } else if $0.segments[i].reason == nil { $0.segments[i].reason = "manual" } }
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
        let t = BTTextOverlay(text: "Tap the orange cart", start: time, end: min(max(total, time + 0.5), time + 3), y: 0.3, size: 64, textColor: "#111114", boxColor: "#FFFFFF", style: "box")
        change { $0.texts.append(t) }
        selectNone(); selectedText = t.id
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
        selectNone(); selectedImage = img.id
    }

    func updateImage(_ id: UUID, _ f: (inout BTImageOverlay) -> Void) {
        guard let i = p.images.firstIndex(where: { $0.id == id }) else { return }
        change { f(&$0.images[i]) }
    }

    func deleteImage(_ id: UUID) { change { $0.images.removeAll { $0.id == id } }; selectedImage = nil }
    func imageURL(_ i: BTImageOverlay) -> URL { library.folder(p).appendingPathComponent(i.file) }

    // MARK: Keyboard moves (artifact: SHORTCUTS)

    func stepFrame(_ dir: Double, big: Bool = false) { seek(min(total, max(0, time + dir * (big ? 1 : 1.0 / 30)))) }

    /// Previous / next edit point: cuts, text, stickers, sounds, effects.
    func jumpEdit(_ dir: Int) {
        var pts = Set<Double>([0, total])
        let st = starts()
        for s in shown { if let a = st[s.id] { pts.insert(a); pts.insert(a + length(s)) } }
        for t in p.texts { pts.insert(t.start); pts.insert(t.end) }
        for t in p.stickers { pts.insert(t.start); pts.insert(t.end) }
        for t in p.images { pts.insert(t.start); pts.insert(t.end) }
        for snd in p.sounds { pts.insert(snd.at) }
        for e in p.effects { if let a = st[e.segmentID] { pts.insert(a) } }
        let sorted = pts.sorted()
        if dir > 0, let n = sorted.first(where: { $0 > time + 0.01 }) { seek(n) }
        if dir < 0, let n = sorted.last(where: { $0 < time - 0.01 }) { seek(n) }
    }

    /// Q / W: split at the playhead and cut everything to the left / right.
    /// Q / W: split the clip under the playhead and cut the part to its left / right: only that clip,
    /// never the clips beside it (artifact: trimAtPlayhead).
    func splitAndCut(left: Bool) {
        let t = time, st = starts()
        guard let s = shown.first(where: { g in let a = st[g.id] ?? 0; return t >= a - 0.001 && t < a + length(g) - 0.001 }) ?? shown.last(where: { g in abs((st[g.id] ?? 0) + length(g) - t) < 0.002 }),
              let i = p.segments.firstIndex(where: { $0.id == s.id }), s.keep else { Toast.shared.show("Move the playhead onto a clip"); return }
        let a = st[s.id] ?? 0, b = a + length(s)
        let nearStart = t <= a + 0.05, nearEnd = t >= b - 0.05
        if left && nearStart { Toast.shared.show("Nothing to the left in this clip"); return }
        if !left && nearEnd { Toast.shared.show("Nothing to the right in this clip"); return }
        player.pause()
        if (left && nearEnd) || (!left && nearStart) {   // the whole clip is on that side
            change { $0.segments[i].keep = false; $0.segments[i].reason = "manual" }
            selectNone(); return
        }
        let srcT = s.start + (t - a) * s.speed
        let newID = UUID()
        change { p in
            var l = p.segments[i], r = l
            r.id = newID
            l.end = srcT; r.start = srcT
            if left { l.keep = false; l.reason = "manual" } else { r.keep = false; r.reason = "manual" }
            p.segments[i] = l
            p.segments.insert(r, at: i + 1)
            for e in p.effects where e.segmentID == s.id { var c = e; c.id = UUID(); c.segmentID = newID; p.effects.append(c) }
        }
        selectNone()
        seek(left ? a + 0.001 : t)
    }

    /// [ / ]: one speed step slower / faster.
    func speedStep(_ dir: Int) {
        let list = ClipInspector.speeds, cur = target?.speed ?? 1
        let i = list.firstIndex { abs($0 - cur) < 0.001 } ?? list.firstIndex { $0 > cur } ?? 2
        setSpeed(list[max(0, min(list.count - 1, i + dir))])
    }

    // MARK: Stickers

    func addSticker(_ kind: String) {
        let sp = BTSticker.spec(kind)
        let st = BTSticker(kind: kind, color: sp.color, x: 0.5, y: 0.5, w: sp.w, start: time, end: min(max(total, time + 0.5), time + 3))
        change { $0.stickers.append(st) }
        selectNone(); selectedSticker = st.id
    }

    func updateSticker(_ id: UUID, _ f: (inout BTSticker) -> Void) {
        guard let i = p.stickers.firstIndex(where: { $0.id == id }) else { return }
        change { f(&$0.stickers[i]) }
    }

    func deleteSticker(_ id: UUID) { change { $0.stickers.removeAll { $0.id == id } }; selectedSticker = nil }

    func selectNone() { pickedSegs = []; selectedSeg = nil; selectedText = nil; selectedImage = nil; selectedSound = nil; selectedSticker = nil }

    // MARK: Sounds

    func addSound(_ s: BTSoundItem) {
        let placed = BTPlacedSound(soundID: s.id, name: s.name, at: time, duration: s.duration)
        change { $0.sounds.append(placed) }
        selectNone(); selectedSound = placed.id
    }

    func updateSound(_ id: UUID, _ f: (inout BTPlacedSound) -> Void) {
        guard let i = p.sounds.firstIndex(where: { $0.id == id }) else { return }
        change { f(&$0.sounds[i]) }
    }

    func deleteSound(_ id: UUID) { change { $0.sounds.removeAll { $0.id == id } }; selectedSound = nil }

    func preview(_ s: BTSoundItem) {
        guard let u = library.soundURL(s) else { return }
        #if os(iOS)
        BTAudio.playback()
        #endif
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

    /// Asks first: a re-cut starts again from the full video (your text, sounds and pictures stay; Undo brings your clips back).
    func askRecut() {
        guard !recutting else { return }
        Modals.shared.ask = Modals.Ask(title: "Re-cut from the full video? The AI cuts it again from scratch, so your clip changes (cuts, restores, trims) are replaced. Your text, sounds and pictures stay, and Undo brings your clips back.", yes: "Re-cut") { [weak self] _ in self?.recut() }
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

    func setFill(_ fill: Bool) { change { $0.fill = fill; $0.frameChosen = true } }

    // MARK: Playback

    func togglePlay() {
        #if os(iOS)
        BTAudio.playback()
        #endif
        if player.rate != 0 { player.pause() } else {
            if time >= total - 0.05 { seek(0) }
            player.play()
        }
    }

    func seek(_ t: Double) {
        time = max(0, min(total, t))
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Hover preview: show a moment without moving the playhead (nil = back to the playhead).
    func peek(_ t: Double?) {
        guard !playing else { if peekTime != nil { peekTime = nil }; return }
        peekTime = t.map { max(0, min(total, $0)) }
        let v = peekTime ?? time
        player.seek(to: CMTime(seconds: v, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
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
    func makeComposition(forExport: Bool, only: Set<UUID>? = nil, noSounds: Bool = false) async throws -> (AVMutableComposition, AVMutableVideoComposition, AVMutableAudioMix) {
        let comp = AVMutableComposition()
        guard let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.featureUnsupported) }

        let height = CGFloat(forExport ? library.settings.exportHeight : 1280)
        let render = CGSize(width: (height * 9 / 16).rounded(), height: height)
        var instructions: [AVMutableVideoCompositionInstruction] = []
        let voice = AVMutableAudioMixInputParameters(track: at)
        var assets: [String: AVURLAsset] = [:]
        var cursor = CMTime.zero
        let segs = forExport ? p.segments.filter { $0.keep && (only == nil || only!.contains($0.id)) } : shown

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
        for snd in (noSounds ? [] : p.sounds) {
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
        video.frameDuration = CMTime(value: 1, timescale: forExport ? (library.settings.exportFPS == 0 ? sourceFPS : Int32(library.settings.exportFPS)) : 30)
        video.instructions = instructions
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        return (comp, video, mix)
    }

    // MARK: Snap an overlay's end to its clip (double-click an end on the timeline)

    /// Text, pictures and stickers sit in timeline time, and the clips' edges come from their order on the
    /// timeline (wherever you moved them), so this always lands on the clip you see it on.
    /// Already on that edge? It goes on to the next clip's edge (artifact: ovSnapEdge).
    func snapEdge(_ start: inout Double, _ end: inout Double, left: Bool) {
        let st = starts()
        let edges = shown.filter(\.keep).map { s -> (Double, Double) in let a = st[s.id] ?? 0; return (a, a + length(s)) }.sorted { $0.0 < $1.0 }
        guard !edges.isEmpty else { return }
        if left {
            guard var k = edges.lastIndex(where: { start + 0.01 >= $0.0 && start + 0.01 < $0.1 })
                    ?? edges.lastIndex(where: { $0.1 <= start + 0.01 }) else { return }
            if abs(edges[k].0 - start) < 0.02 && k > 0 { k -= 1 }
            start = max(0, min(edges[k].0, end - 0.2))
        } else {
            guard var k = edges.firstIndex(where: { end - 0.01 >= $0.0 && end - 0.01 < $0.1 }) ?? edges.firstIndex(where: { $0.0 >= end - 0.01 }) else { return }
            if abs(edges[k].1 - end) < 0.02 && k + 1 < edges.count { k += 1 }
            end = max(edges[k].1, start + 0.2)
        }
    }

    // MARK: Duplicate (⌘D)

    /// Copies of what's selected go right after the originals (artifact: duplicateSelected).
    /// Text, pictures, stickers and sounds: same length, starting where the original ends.
    /// Clips: the copy plays right after (its speed, flip, mute and quick actions come along; text doesn't),
    /// and everything after it moves over to make room.
    func duplicateSelected() {
        let end = total
        func after(_ s: Double, _ e: Double) -> (Double, Double) {
            let len = max(0.1, e - s), a = min(e, max(0, end - 0.1))
            return (a, min(max(end, a + 0.1), a + len))
        }
        if let id = selectedText, let o = p.texts.first(where: { $0.id == id }) {
            var c = o; c.id = UUID(); (c.start, c.end) = after(o.start, o.end)
            change { $0.texts.append(c) }; selectNone(); selectedText = c.id
            Toast.shared.show("Text duplicated · the copy is right after it"); return
        }
        if let id = selectedImage, let o = p.images.first(where: { $0.id == id }) {
            var c = o; c.id = UUID(); (c.start, c.end) = after(o.start, o.end)
            change { $0.images.append(c) }; selectNone(); selectedImage = c.id
            Toast.shared.show("Picture duplicated"); return
        }
        if let id = selectedSticker, let o = p.stickers.first(where: { $0.id == id }) {
            var c = o; c.id = UUID(); (c.start, c.end) = after(o.start, o.end)
            change { $0.stickers.append(c) }; selectNone(); selectedSticker = c.id
            Toast.shared.show("Sticker duplicated"); return
        }
        if let id = selectedSound, let o = p.sounds.first(where: { $0.id == id }) {
            var c = o; c.id = UUID(); c.at = min(o.at + o.duration, max(0, end - 0.1))
            change { $0.sounds.append(c) }; selectNone(); selectedSound = c.id
            Toast.shared.show("Sound duplicated"); return
        }
        // clips: the picked ones (Shift/⌘-click), else the selected one, else the one under the playhead
        let ids = pickedSegs.isEmpty ? (target.map { [$0.id] } ?? []) : Array(pickedSegs)
        let order = p.segments.map(\.id)
        let chosen = ids.compactMap { id in p.segments.first { $0.id == id && $0.keep } }.sorted { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
        guard let last = chosen.last, let li = p.segments.firstIndex(where: { $0.id == last.id }) else { Toast.shared.show("Select something on the timeline first"); return }
        let st = starts()
        let insertAt = (st[last.id] ?? 0) + length(last)                     // output time where the copies go
        let added = chosen.reduce(0.0) { $0 + $1.playDuration }
        var copies: [BTSegment] = [], fx: [BTEffect] = []
        for s in chosen {
            var c = s; c.id = UUID(); copies.append(c)
            for e in p.effects where e.segmentID == s.id { var ce = e; ce.id = UUID(); ce.segmentID = c.id; fx.append(ce) }
        }
        change { p in
            p.segments.insert(contentsOf: copies, at: li + 1)
            p.effects.append(contentsOf: fx)
            // text, pictures, stickers and sounds after the copies move over with the video
            for i in p.texts.indices where p.texts[i].start >= insertAt - 0.001 { p.texts[i].start += added; p.texts[i].end += added }
            for i in p.images.indices where p.images[i].start >= insertAt - 0.001 { p.images[i].start += added; p.images[i].end += added }
            for i in p.stickers.indices where p.stickers[i].start >= insertAt - 0.001 { p.stickers[i].start += added; p.stickers[i].end += added }
            for i in p.sounds.indices where p.sounds[i].at >= insertAt - 0.001 { p.sounds[i].at += added }
        }
        selectNone()
        if copies.count == 1 { selectedSeg = copies[0].id } else { pickedSegs = Set(copies.map(\.id)) }
        Toast.shared.show(copies.count == 1 ? "Clip duplicated · the copy is right after it" : "\(copies.count) clips duplicated")
    }

    // MARK: Save to my clips

    /// The clips "Save to my clips" starts with: the ones you picked (Shift/⌘-click), else the selected one, else all kept clips.
    var clipsToSave: Set<UUID> {
        let kept = Set(p.segments.filter(\.keep).map(\.id))
        let picked = pickedSegs.union(selectedSeg.map { [$0] } ?? []).intersection(kept)
        return picked.isEmpty ? kept : picked
    }

    /// Renders those clips exactly as edited (speed, quick actions, flip, cuts, mute), with no text, captions,
    /// stickers or added sounds, into ONE new clip in the text-post library (artifact: Save to my clips).
    func saveToClips(_ ids: Set<UUID>, name: String, section: UUID?, product: String?, done: @escaping (Bool) -> Void) {
        guard !savingClip, !ids.isEmpty else { return }
        savingClip = true; saveClipProgress = 0
        player.pause()
        Task {
            do {
                let built = try await makeComposition(forExport: true, only: ids, noSounds: true)
                let fileName = UUID().uuidString + ".mp4"
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
                try? FileManager.default.removeItem(at: tmp)
                guard let ex = AVAssetExportSession(asset: built.0, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.featureUnsupported) }
                ex.outputURL = tmp; ex.outputFileType = .mp4
                ex.videoComposition = built.1; ex.audioMix = built.2; ex.audioTimePitchAlgorithm = .spectral
                let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                    DispatchQueue.main.async { self?.saveClipProgress = Double(ex.progress) }
                }
                await ex.export()
                timer.invalidate()
                guard ex.status == .completed else { throw ex.error ?? CocoaError(.fileWriteUnknown) }
                let dest = library.clipsDir.appendingPathComponent(fileName)
                try FileManager.default.moveItem(at: tmp, to: dest)
                let clip = BTLibraryClip(file: fileName, sectionID: section, productKey: product, duration: Library.duration(of: dest), name: String(name.prefix(40)))
                await MainActor.run {
                    library.textLib.clips.append(clip)
                    savingClip = false; pickedSegs = []
                    let sec = section.flatMap { s in library.textLib.sections.first { $0.id == s }?.name } ?? "Unsorted"
                    Toast.shared.show("Saved “\(clip.name ?? "clip")” to \(sec). Pick it in Build a post like any clip.")
                    done(true)
                }
            } catch {
                await MainActor.run {
                    savingClip = false
                    Toast.shared.show("Couldn't save the clip: \(error.localizedDescription)")
                    done(false)
                }
            }
        }
    }

    // MARK: Approve · Export

    @discardableResult
    func approve() -> Bool {
        guard library.product(for: p) != nil else { Toast.shared.show("Pick a product in Post details first"); return false }
        editDetails { $0.approved = true; $0.approvedAt = Date() }
        Learning.learn(from: p, into: &library.settings.learn)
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
        exportError = nil
        exportLabel = "Getting ready…"
        player.pause()
        Task {
            do {
                let out = try await render { f in DispatchQueue.main.async { self.exportProgress = f; self.exportLabel = f < 0.95 ? "Rendering your 9:16 video… \(Int(f * 100))%" : "Saving to your folder…" } }
                await MainActor.run {
                    self.exportedURL = out
                    self.exportProgress = 1
                    self.exporting = false
                }
            } catch {
                await MainActor.run {
                    let cancelled = (error as? CocoaError)?.code == .userCancelled || self.session?.status == .cancelled
                    self.exporting = false
                    if !cancelled { self.exportError = error.localizedDescription }
                }
            }
        }
    }

    func cancelExport() { session?.cancelExport(); exporting = false }

    /// Renders the 9:16 MP4 into <Content folder>/<Brand>/Approved, with the note the TikTok
    /// draft uploader reads next to it (artifact: exportAllApproved's note).
    func render(progress: @escaping (Double) -> Void) async throws -> URL {
        let built = try await makeComposition(forExport: true)
        addOverlayLayers(to: built.1)
        let pr = library.product(for: p)
        let brand = pr?.brand ?? "No product"
        let content = ExportFolder.resolve()
        let scoped = content?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { content?.stopAccessingSecurityScopedResource() } }
        let dir = (content ?? library.exportsDir).appendingPathComponent(brand, isDirectory: true).appendingPathComponent("Approved", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = p.name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let base = "\(safe.isEmpty ? "video" : safe) - \(String(p.id.uuidString.suffix(5)).lowercased())"
        let out = dir.appendingPathComponent(base + ".mp4")
        try? FileManager.default.removeItem(at: out)
        guard let ex = AVAssetExportSession(asset: built.0, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.featureUnsupported) }
        ex.outputURL = out
        ex.outputFileType = .mp4
        ex.videoComposition = built.1
        ex.audioMix = built.2
        ex.audioTimePitchAlgorithm = .spectral
        await MainActor.run { self.session = ex }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in progress(Double(ex.progress) * 0.95) }
        await ex.export()
        timer.invalidate()
        guard ex.status == .completed else { throw ex.error ?? CocoaError(.fileWriteUnknown) }
        // the note for the uploader
        let exportID = UUID().uuidString
        let iso = ISO8601DateFormatter()
        var note: [String: Any] = [
            "v": 1, "exportId": exportID, "video": base + ".mp4", "project": p.id.uuidString, "name": p.name, "brand": brand,
            "caption": TikTokViewOverlay.fullCaption(p, pr).replacingOccurrences(of: "Your caption shows here", with: ""),
            "captionSource": p.review.caption.isEmpty ? "tags-only" : "you",
            "approvedAt": iso.string(from: p.review.approvedAt ?? Date()), "exportedAt": iso.string(from: Date()),
        ]
        if let pr { note["product"] = ["id": pr.id, "name": pr.name, "shop": pr.shop, "linkName": String((p.review.linkName.isEmpty ? (pr.linkName.isEmpty ? pr.name : pr.linkName) : p.review.linkName).prefix(30))] }
        note["sound"] = p.review.soundNote.isEmpty ? NSNull() : ["name": p.review.soundNote]
        if let data = try? JSONSerialization.data(withJSONObject: note, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent(base + ".json"))
        }
        await MainActor.run {
            self.editDetails {
                $0.exported = $0.approved; $0.exportID = exportID; $0.exportDir = dir.path; $0.exportBase = base
                $0.exportedAt = Date(); $0.upload = "waiting"; $0.archived = false
            }
        }
        progress(1)
        return out
    }

    /// Burns text, pictures and captions into the exported video.
    private func addOverlayLayers(to video: AVMutableVideoComposition) {
        let chunks = p.captions.enabled ? captionChunks() : []
        guard !p.texts.isEmpty || !p.images.isEmpty || !p.stickers.isEmpty || !chunks.isEmpty else { return }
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
        // texts and captions: drawn by the same renderer as the preview, one full-frame image each
        let W = Int(size.width), H = Int(size.height)
        func flat(_ it: TextDraw.Item, _ a: Double, _ b: Double) {
            guard let img = TextDraw.image(it, W: W, H: H) else { return }
            let l = CALayer()
            l.contents = img
            l.frame = CGRect(origin: .zero, size: size)
            #if os(macOS)
            l.isGeometryFlipped = false
            #endif
            showOnly(l, a, b)
            parent.addSublayer(l)
        }
        for t in p.texts { flat(TextDraw.item(t), t.start, t.end) }
        // stickers: one small layer each, its frames swapped in time with the video (frames that look alike are shared)
        let fps = 30.0
        for st in p.stickers {
            let box = StickerDraw.box(st, W: size.width, H: size.height).insetBy(dx: -size.width * 0.12, dy: -size.width * 0.12)
            let bw = Int(box.width.rounded(.up)), bh = Int(box.height.rounded(.up))
            var cache: [String: CGImage] = [:]
            var frames: [CGImage] = []
            let n = max(1, Int(((st.end - st.start) * fps).rounded()))
            for k in 0..<n {
                let ph = StickerDraw.phase(st, st.start + Double(k) / fps, fps: fps)
                if let img = cache[ph.key] { frames.append(img); continue }
                guard let c = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                c.translateBy(x: 0, y: CGFloat(bh)); c.scaleBy(x: 1, y: -1)
                c.translateBy(x: -box.minX, y: -box.minY)
                StickerDraw.draw(c, st, W: size.width, H: size.height, a: ph.a)
                if let img = c.makeImage() { cache[ph.key] = img; frames.append(img) }
            }
            guard let first = frames.first else { continue }
            let l = CALayer()
            l.contents = first
            #if os(macOS)
            l.frame = box
            #else
            l.frame = CGRect(x: box.minX, y: size.height - box.maxY, width: box.width, height: box.height)
            #endif
            if frames.count > 1 {
                let anim = CAKeyframeAnimation(keyPath: "contents")
                anim.values = frames
                anim.calculationMode = .discrete
                anim.beginTime = max(AVCoreAnimationBeginTimeAtZero, st.start)
                anim.duration = Double(frames.count) / fps
                anim.isRemovedOnCompletion = false
                anim.fillMode = .forwards
                l.add(anim, forKey: "frames")
            }
            showOnly(l, st.start, st.end)
            parent.addSublayer(l)
        }
        for c in chunks { flat(TextDraw.caption(c.text, p.captions), c.start, c.end) }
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
