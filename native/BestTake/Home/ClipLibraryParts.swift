import SwiftUI
import AVFoundation
#if os(macOS)
import AppKit
#endif

/// Shared state between the clip library and "Build a post" (artifact: picks / armed / selMode / chosen in textposts.js).
@MainActor final class TPBuild: ObservableObject {
    static let shared = TPBuild()

    // Build a post
    @Published var picks: [[UUID]] = []
    @Published var armed = -1                       // the + tapped on a step: the next clip clicked goes there
    var slots: [BTFramework.Slot] = []
    weak var library: Library?

    // Select mode
    @Published var selecting = false
    @Published var selected: Set<UUID> = []
    var lastPick: UUID?
    var visible: [UUID] = []                        // every clip you can see, in order (All, Shift-click ranges, preview ↑↓)

    // Previews
    @Published var preview: Int?                    // index into previewList when the big player is open
    var previewList: [UUID] = []
    var hoverID: UUID?

    #if os(macOS)
    private var monitor: Any?
    #endif

    init() {
        #if os(macOS)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return self.key(e) ? nil : e
        }
        #endif
    }

    func setSelecting(_ v: Bool) { selecting = v; if !v { selected = []; lastPick = nil } }

    func toggleChosen(_ id: UUID, range: Bool = false) {
        if range, let last = lastPick, let a = visible.firstIndex(of: last), let b = visible.firstIndex(of: id) {
            for x in visible[min(a, b)...max(a, b)] { selected.insert(x) }
            lastPick = id; return
        }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        lastPick = id
    }

    /// The section key a clip sits in ("unsorted" when none).
    func secKey(_ c: BTLibraryClip) -> String {
        guard let sid = c.sectionID, let s = library?.textLib.sections.first(where: { $0.id == sid }) else { return "unsorted" }
        return s.key
    }
    private func takes(_ s: BTFramework.Slot, _ c: BTLibraryClip) -> Bool {
        s.section == secKey(c) || (c.shot != nil && s.shot == c.shot)
    }
    /// Which step a click would add this clip to (artifact: slotFor).
    func slotFor(_ c: BTLibraryClip) -> Int? {
        if armed >= 0 && armed < slots.count { return armed }
        if let k = slots.indices.first(where: { takes(slots[$0], c) && picks.indices.contains($0) && picks[$0].isEmpty }) { return k }
        return slots.indices.first { takes(slots[$0], c) && picks.indices.contains($0) && !picks[$0].contains(c.id) }
    }

    /// Click a clip: it goes into its step in Build a post (artifact: addPick).
    func addPick(_ c: BTLibraryClip) {
        guard !slots.isEmpty else { return }
        if picks.count != slots.count { picks = slots.map { _ in [] } }
        if armed >= 0 && armed < slots.count {
            let k = armed; armed = -1
            if picks[k].contains(c.id) { Toast.shared.show("Already in that step") } else { picks[k].append(c.id) }
            return
        }
        guard let k = slotFor(c) else {
            let tap = isPhone ? "Tap" : "Click"
            if secKey(c) == "unsorted" { Toast.shared.show("Sort this clip into a section first (drag it, or use Move to)") }
            else if slots.contains(where: { takes($0, c) }) { Toast.shared.show("Already picked. \(tap) it in the builder to take it out.") }
            else { Toast.shared.show("Tap + on the step you want, then \(tap.lowercased()) this clip to add it there") }
            return
        }
        picks[k].append(c.id)
    }

    func openPreview(_ id: UUID) {
        previewList = visible.contains(id) ? visible : [id]
        preview = previewList.firstIndex(of: id) ?? 0
    }

    #if os(macOS)
    /// Space on a clip you're pointing at opens the big preview; the preview's own keys.
    private func key(_ e: NSEvent) -> Bool {
        if let tf = NSApp.keyWindow?.firstResponder, tf is NSTextView { return false }
        if preview != nil { return PreviewKeys.handle?(e) ?? false }
        if e.keyCode == 49, let h = hoverID, e.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            openPreview(h); return true
        }
        return false
    }
    #endif
}

#if os(macOS)
enum PreviewKeys { @MainActor static var handle: ((NSEvent) -> Bool)? }
#endif

/// Where each clip tile sits in the library (for drag-a-box selecting).
struct TileFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
}

// MARK: - One clip in the library (artifact: .tpclip)

struct ClipTile: View {
    @EnvironmentObject var library: Library
    @ObservedObject var tp = TPBuild.shared
    let clip: BTLibraryClip
    var shotMode = false
    var onTap: () -> Void

    @State private var hover = false
    @State private var playing = false

    private var picked: Bool { tp.picks.joined().contains(clip.id) }
    private var chosen: Bool { tp.selected.contains(clip.id) }
    private var name: String { clip.name ?? (clip.file as NSString).deletingPathExtension }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            thumb
            Text(name).font(BT.font(11)).foregroundStyle(Color(hex: 0xC9C9D3)).lineLimit(1).truncationMode(.tail)
                .padding(.top, 5).padding(.bottom, 3)
            TinySelect(options: [("", "No product")] + library.settings.products.map { ($0.key, $0.name) },
                       selection: Binding(get: { clip.productKey ?? "" }, set: { v in update { $0.productKey = v.isEmpty ? nil : v } }))
            Spacer().frame(height: 3)
            if shotMode {
                TinySelect(options: [("", "Shot type…")] + BTShot.all.map { ($0.id, $0.name) },
                           selection: Binding(get: { clip.shot ?? "" }, set: { v in update { $0.shot = v.isEmpty ? nil : v } }))
            } else {
                TinySelect(options: [("", "Move to…"), ("unsorted", "Unsorted")].filter { $0.0 != "unsorted" || clip.sectionID != nil }
                           + library.textLib.sections.filter { $0.id != clip.sectionID }.map { ($0.id.uuidString, $0.name) },
                           selection: Binding(get: { "" }, set: { v in
                               if v == "unsorted" { update { $0.sectionID = nil } } else if let u = UUID(uuidString: v) { update { $0.sectionID = u } }
                           }))
            }
        }
        .opacity(1)
        .background(GeometryReader { g in Color.clear.preference(key: TileFramesKey.self, value: [clip.id: g.frame(in: .named("tplib"))]) })
    }

    private var thumb: some View {
        Color(hex: 0x222229)
            .aspectRatio(96.0 / 150.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                ZStack {
                    VideoThumb(url: library.clipURL(clip))
                    if playing { HoverPlayer(url: library.clipURL(clip)) }
                }
            }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(borderColor, lineWidth: 2))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(clip.starred && !tp.selecting ? Color(hex: 0xFFC94D).opacity(0.45) : .clear, lineWidth: 1))
        .overlay(alignment: .bottomLeading) {
            Text(btTime(clip.duration)).font(BT.font(10)).foregroundStyle(.white)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.65))).padding(5)
        }
        .overlay(alignment: .topLeading) {
            if tp.selecting {
                ZStack {
                    Circle().fill(chosen ? BT.accent : Color.black.opacity(0.35))
                    Circle().strokeBorder(chosen ? BT.accent : .white, lineWidth: 2)
                    if chosen { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(BT.onAccent) }
                }
                .frame(width: 18, height: 18).padding(6).scaleEffect(chosen ? 1.08 : 1)
            } else if clip.starred || hover || isPhone {
                Button { update { $0.starred.toggle() } } label: {
                    Text("★").font(.system(size: 12)).foregroundStyle(clip.starred ? Color(hex: 0xFFC94D) : .white.opacity(isPhone && !clip.starred ? 0.55 : 1))
                        .frame(width: 22, height: 22).background(Circle().fill(Color.black.opacity(clip.starred ? 0.65 : 0.55)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).padding(4)
                .help(clip.starred ? "Starred: used first" : "Star it: used first in this section")
            }
        }
        .overlay(alignment: .topTrailing) {
            if hover && !tp.selecting {
                Button { remove() } label: {
                    Text("×").font(.system(size: 13)).foregroundStyle(.white).frame(width: 20, height: 20)
                        .background(Circle().fill(Color.black.opacity(0.6))).contentShape(Circle())
                }
                .buttonStyle(.plain).padding(4).accessibilityLabel("Remove clip")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if hover || isPhone {
                Button { tp.openPreview(clip.id) } label: {
                    Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(.white).frame(width: 26, height: 26)
                        .background(Circle().fill(Color.black.opacity(0.6))).contentShape(Circle())
                }
                .buttonStyle(.plain).padding(5)
                .help("Open the big preview (or point at a clip and press Space)")
            }
        }
        .scaleEffect(tp.selecting && chosen ? 0.96 : 1)
        .animation(.easeOut(duration: 0.15), value: chosen)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .onHover { h in
            hover = h
            if h {
                tp.hoverID = clip.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { if hover { playing = true } }   // not on a quick mouse pass
            } else {
                if tp.hoverID == clip.id { tp.hoverID = nil }
                playing = false
            }
        }
        .help("\(name) · click to add")
    }

    private var borderColor: Color {
        if tp.selecting && chosen { return BT.accent }
        if picked { return BT.accent }
        return hover ? Color(hex: 0x55556A) : .clear
    }

    private func update(_ change: (inout BTLibraryClip) -> Void) {
        if let i = library.textLib.clips.firstIndex(where: { $0.id == clip.id }) { change(&library.textLib.clips[i]) }
    }
    private func remove() {
        let id = clip.id
        Modals.shared.ask = Modals.Ask(title: "Remove “\(name)” from your clip library?", yes: "Remove") { _ in
            library.textLib.clips.removeAll { $0.id == id }
            TPBuild.shared.picks = TPBuild.shared.picks.map { $0.filter { $0 != id } }
        }
    }
}

/// The small selects under each clip (artifact: .tpprod).
struct TinySelect: View {
    let options: [(String, String)]
    @Binding var selection: String
    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                Button { selection = o.0 } label: { if o.0 == selection && !o.0.isEmpty { Label(o.1, systemImage: "checkmark") } else { Text(o.1) } }
            }
        } label: {
            HStack(spacing: 2) {
                Text(options.first { $0.0 == selection }?.1 ?? options.first?.1 ?? "").font(BT.font(10)).foregroundStyle(Color(hex: 0xA7A7B3)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold)).foregroundStyle(Color(hex: 0xA7A7B3))
            }
            .padding(.horizontal, 5).frame(height: 19)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x1B1B21)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x2A2A33)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

// MARK: - Hover: plays silently in the thumbnail, with a pink progress line

@MainActor final class LoopPlayer: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var obs: Any?
    @Published var progress: Double = 0
    @Published var time: Double = 0
    @Published var duration: Double = 0
    @Published var paused = false

    init(url: URL, muted: Bool) {
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = muted
        obs = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, let it = self.player.currentItem else { return }
                let d = it.duration.seconds
                if d.isFinite && d > 0 { self.duration = d }
                self.time = t.seconds
                self.progress = self.duration > 0 ? min(1, t.seconds / self.duration) : 0
            }
        }
        Task { if let d = try? await AVURLAsset(url: url).load(.duration).seconds, d.isFinite { self.duration = d } }
    }
    func play() { player.play(); paused = false }
    func pause() { player.pause(); paused = true }
    func toggle() { paused ? play() : pause() }
    func seek(_ t: Double) {
        let c = max(0, min(max(0, duration - 0.01), t))
        player.seek(to: CMTime(seconds: c, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        time = c; progress = duration > 0 ? c / duration : 0
    }
    func nudge(_ dt: Double) { pause(); seek(time + dt) }
    func stop() { player.pause(); if let obs { player.removeTimeObserver(obs) }; obs = nil; looper = nil; player.removeAllItems() }
}

struct HoverPlayer: View {
    let url: URL
    @StateObject private var lp: LoopPlayer
    init(url: URL) { self.url = url; _lp = StateObject(wrappedValue: LoopPlayer(url: url, muted: true)) }
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            FillPlayer(player: lp.player)
            GeometryReader { g in Rectangle().fill(BT.accent).frame(width: g.size.width * lp.progress, height: 3).frame(maxHeight: .infinity, alignment: .bottom) }
        }
        .onAppear { lp.play() }
        .onDisappear { lp.stop() }
        .allowsHitTesting(false)
    }
}

/// AVPlayerLayer that fills its box (object-fit: cover).
#if os(macOS)
struct FillPlayer: NSViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspectFill
    func makeNSView(context: Context) -> NSView {
        let v = NSView(); v.wantsLayer = true
        let l = AVPlayerLayer(player: player); l.videoGravity = gravity
        l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer = CALayer(); v.layer?.addSublayer(l); l.frame = v.bounds
        return v
    }
    func updateNSView(_ v: NSView, context: Context) { (v.layer?.sublayers?.first as? AVPlayerLayer)?.frame = v.bounds }
}
#else
struct FillPlayer: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspectFill
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView(); v.playerLayer.player = player; v.playerLayer.videoGravity = gravity; v.backgroundColor = .black
        return v
    }
    func updateUIView(_ v: PlayerUIView, context: Context) {}
}
#endif

// MARK: - ▶: the big player with sound (artifact: #tpPreview)

struct ClipPreviewCard: View {
    @EnvironmentObject var library: Library
    @ObservedObject var tp = TPBuild.shared
    let index: Int

    private var id: UUID { tp.previewList[index] }
    private var clip: BTLibraryClip? { library.textLib.clips.first { $0.id == id } }

    var body: some View {
        if let c = clip {
            PreviewBody(clip: c, index: index).id(c.id)
        }
    }
}

private struct PreviewBody: View {
    @EnvironmentObject var library: Library
    @ObservedObject var tp = TPBuild.shared
    let clip: BTLibraryClip
    let index: Int
    @StateObject private var lp: LoopPlayer
    @State private var rate: Float = 1
    @State private var muted = false
    @State private var scrubbing = false

    init(clip: BTLibraryClip, index: Int) {
        self.clip = clip; self.index = index
        _lp = StateObject(wrappedValue: LoopPlayer(url: TPBuild.shared.library?.clipURL(clip) ?? URL(fileURLWithPath: "/"), muted: false))
    }

    private var name: String { clip.name ?? (clip.file as NSString).deletingPathExtension }
    private var meta: String {
        let sec = clip.sectionID.flatMap { sid in library.textLib.sections.first { $0.id == sid }?.name } ?? "Unsorted"
        let prod = clip.productKey.flatMap { k in library.settings.products.first { $0.key == k }?.name }
        return ([sec, btTime(clip.duration)] + (prod.map { [$0] } ?? []) + ["\(index + 1) of \(tp.previewList.count)"]).joined(separator: " · ")
    }
    private var addLabel: String {
        if let k = tp.slotFor(clip), tp.slots.indices.contains(k) { return "Add to \(tp.slots[k].name)" }
        return "Add to post"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Text(name).font(BT.font(14, .bold)).fixedSize(horizontal: false, vertical: true)
                Text(meta).font(BT.font(12)).foregroundStyle(BT.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { close() } label: {
                    Text("×").font(.system(size: 15)).frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface)).overlay(RoundedRectangle(cornerRadius: 8).stroke(BT.border2))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close preview")
            }
            HStack(spacing: 10) {
                if !isPhone { navButton("chevron.left") { go(-1) }.help("Previous clip (↑)") }
                ZStack {
                    FillPlayer(player: lp.player)
                    if lp.paused {
                        Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white).padding(.leading, 4)
                            .frame(width: 64, height: 64).background(Circle().fill(Color.black.opacity(0.55)))
                    }
                }
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .frame(maxHeight: isPhone ? 440 : 570)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
                .onTapGesture { lp.toggle() }
                .gesture(isPhone ? DragGesture(minimumDistance: 30).onEnded { v in if abs(v.translation.width) > 60 { go(v.translation.width < 0 ? 1 : -1) } } : nil)
                if !isPhone { navButton("chevron.right") { go(1) }.help("Next clip (↓)") }
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Text(tfmt(lp.time)).font(BT.font(11).monospacedDigit()).foregroundStyle(Color(hex: 0xA7A7B3)).frame(minWidth: 44)
                    BTRange(v: Binding(get: { lp.duration > 0 ? lp.time / lp.duration : 0 }, set: { f in lp.pause(); lp.seek(f * lp.duration) }), range: 0...1)
                    Text(tfmt(lp.duration)).font(BT.font(11).monospacedDigit()).foregroundStyle(Color(hex: 0xA7A7B3)).frame(minWidth: 44)
                }
                HStack(spacing: 6) {
                    ctl("−1s") { lp.nudge(-1) }.help("Back 1 second (←)")
                    ctl("‹ frame") { lp.nudge(-1.0 / 30) }.help("Back 1 frame (,)")
                    ctl(lp.paused ? "▶" : "❚❚") { lp.toggle() }.help("Play / pause (Space)")
                    ctl("frame ›") { lp.nudge(1.0 / 30) }.help("Forward 1 frame (.)")
                    ctl("+1s") { lp.nudge(1) }.help("Forward 1 second (→)")
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        ForEach([Float(0.25), 0.5, 1, 2], id: \.self) { r in
                            ctl(r == 0.25 ? "0.25×" : r == 0.5 ? "0.5×" : r == 1 ? "1×" : "2×", on: rate == r, small: true) { setRate(r) }
                        }
                    }
                    ctl(muted ? "🔇" : "🔊") { muted.toggle(); lp.player.isMuted = muted }.help("Sound on / off (M)")
                }
            }
            HStack(spacing: 8) {
                if !isPhone {
                    Text("Space play · ← → 1 sec · , . 1 frame · ↑ ↓ other clips · Enter add").font(BT.font(12)).foregroundStyle(BT.muted)
                } else {
                    Text("Swipe for other clips").font(BT.font(12)).foregroundStyle(BT.muted)
                }
                Spacer()
                Button(addLabel) { add() }.buttonStyle(BTButtonStyle(kind: .primary))
            }
        }
        .padding(isPhone ? 12 : 16)
        .frame(width: isPhone ? nil : 520)
        .frame(maxWidth: isPhone ? .infinity : nil)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0x18181D)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(BT.border2))
        .padding(isPhone ? 10 : 0)
        .onAppear {
            lp.player.rate = 0; lp.play(); lp.player.rate = rate
            #if os(macOS)
            PreviewKeys.handle = { e in keys(e) }
            #endif
        }
        .onDisappear { lp.stop() }
    }

    private func navButton(_ sf: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: sf).font(.system(size: 14, weight: .semibold)).frame(width: 36, height: 36)
                .background(Circle().fill(Color(hex: 0x1B1B21))).overlay(Circle().stroke(Color(hex: 0x34343F))).contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
    private func ctl(_ t: String, on: Bool = false, small: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(BT.font(small ? 11 : 12, .medium)).foregroundStyle(on ? BT.onAccent : BT.text)
                .padding(.horizontal, small ? 7 : 9).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? BT.accent : BT.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? BT.accent : BT.border2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func setRate(_ r: Float) { rate = r; if !lp.paused { lp.player.rate = r } ; lp.player.defaultRate = r }
    private func tfmt(_ t: Double) -> String {
        let t = max(0, t.isFinite ? t : 0); let m = Int(t / 60); let s = t - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }
    private func go(_ d: Int) {
        let n = tp.previewList.count; guard n > 0 else { return }
        tp.preview = (index + d + n) % n
    }
    private func add() { tp.addPick(clip) }
    private func close() { lp.stop(); tp.preview = nil }

    #if os(macOS)
    private func keys(_ e: NSEvent) -> Bool {
        let shift = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 53: close()                                   // Esc
        case 124: lp.nudge(shift ? 5 : 1)                  // →
        case 123: lp.nudge(shift ? -5 : -1)                // ←
        case 125: go(1)                                    // ↓
        case 126: go(-1)                                   // ↑
        case 49: lp.toggle()                               // Space
        case 36, 76: add()                                 // Enter
        default:
            switch e.charactersIgnoringModifiers {
            case ".": lp.nudge(1.0 / 30)
            case ",": lp.nudge(-1.0 / 30)
            case "m", "M": muted.toggle(); lp.player.isMuted = muted
            default: return false
            }
        }
        return true
    }
    #endif
}

// MARK: - The floating bar while selecting (artifact: #tpBulk)

struct ClipBulkBar: View {
    @EnvironmentObject var library: Library
    @ObservedObject var tp = TPBuild.shared

    private var allFav: Bool { !tp.selected.isEmpty && library.textLib.clips.filter { tp.selected.contains($0.id) }.allSatisfy(\.starred) }

    var body: some View {
        let n = tp.selected.count
        let content = Group {
            VStack(alignment: .leading, spacing: 1) {
                Text(n > 0 ? "\(n) selected" : "Select clips").font(BT.font(12, .semibold)).foregroundStyle(.white)
                Text(n > 0 ? (isPhone ? "Then move, tag or delete them together" : "Drag any of them into a section to move them all")
                           : (isPhone ? "Tap clips to select them" : "Click, Shift-click, or drag a box over clips"))
                    .font(BT.font(10.5)).foregroundStyle(Color(hex: 0xA7A7B3)).lineLimit(1)
            }
            if !isPhone { Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 28) }
            Button("All") { tp.selected = Set(tp.visible) }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(Color(hex: 0xC9C9D3)).underline()
            Button("None") { tp.selected = [] }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(Color(hex: 0xC9C9D3)).underline()
        }
        let actions = Group {
            BTSelect(options: [("", "Move to…"), ("unsorted", "Unsorted")] + library.textLib.sections.map { ($0.id.uuidString, $0.name) },
                     selection: Binding(get: { "" }, set: { v in move(v) }), height: 30)
                .frame(width: isPhone ? nil : 150).disabled(n == 0).opacity(n == 0 ? 0.45 : 1)
            BTSelect(options: [("", "Set product…"), ("__none", "No product")] + library.settings.products.map { ($0.key, $0.name) },
                     selection: Binding(get: { "" }, set: { v in product(v) }), height: 30)
                .frame(width: isPhone ? nil : 220).disabled(n == 0).opacity(n == 0 ? 0.45 : 1)
            Button(allFav ? "☆ Unstar" : "★ Star") { star() }.buttonStyle(BTButtonStyle(small: true)).disabled(n == 0)
            Button("Delete") { delete() }.buttonStyle(BTButtonStyle(kind: .danger, small: true)).disabled(n == 0)
            Button("Done") { tp.setSelecting(false) }.buttonStyle(BTButtonStyle(kind: .primary, small: true))
        }
        return Group {
            if isPhone {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) { content }
                    HStack(spacing: 6) { actions }
                }
            } else {
                HStack(spacing: 10) { content; actions }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0x22222A)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(BT.accent.opacity(0.9)))
        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
        .padding(.horizontal, isPhone ? 12 : 0)
        .fixedSize(horizontal: !isPhone, vertical: true)
    }

    private func move(_ v: String) {
        guard !v.isEmpty else { return }
        let target: UUID? = v == "unsorted" ? nil : UUID(uuidString: v)
        var moved = 0
        for i in library.textLib.clips.indices where tp.selected.contains(library.textLib.clips[i].id) && library.textLib.clips[i].sectionID != target {
            library.textLib.clips[i].sectionID = target; moved += 1
        }
        tp.picks = tp.picks.map { $0.filter { !tp.selected.contains($0) } }
        let nm = target.flatMap { t in library.textLib.sections.first { $0.id == t }?.name } ?? "Unsorted"
        Toast.shared.show("Moved \(moved) clip\(moved == 1 ? "" : "s") to \(nm)")
        tp.selected = []
    }
    private func product(_ v: String) {
        guard !v.isEmpty else { return }
        for i in library.textLib.clips.indices where tp.selected.contains(library.textLib.clips[i].id) { library.textLib.clips[i].productKey = v == "__none" ? nil : v }
        Toast.shared.show("Updated \(tp.selected.count) clip\(tp.selected.count == 1 ? "" : "s")")
    }
    private func star() {
        let on = !allFav
        for i in library.textLib.clips.indices where tp.selected.contains(library.textLib.clips[i].id) { library.textLib.clips[i].starred = on }
        Toast.shared.show("\(on ? "Starred" : "Unstarred") \(tp.selected.count) clip\(tp.selected.count == 1 ? "" : "s")")
    }
    private func delete() {
        let ids = tp.selected, n = ids.count
        Modals.shared.ask = Modals.Ask(title: "Remove \(n) clip\(n == 1 ? "" : "s") from your clip library?", yes: "Remove") { _ in
            library.textLib.clips.removeAll { ids.contains($0.id) }
            TPBuild.shared.picks = TPBuild.shared.picks.map { $0.filter { !ids.contains($0) } }
            TPBuild.shared.selected = []
        }
    }
}
