import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The timeline (artifact: renderTimeline): ruler on top, lanes stacked at the bottom in the order
/// Text · Overlays · Captions · Sounds · Video. A lane only shows once something is on it.
struct TimelineView: View {
    @ObservedObject var m: EditorModel
    var zoom: Double = 1
    var compact = false
    var hoverPreview = false
    /// Pinch to zoom (phone pinch, Mac trackpad pinch): changes this zoom (1 = whole video fits).
    var setZoom: ((Double) -> Void)? = nil
    @State private var pinchBase: Double?

    private let rulerH: CGFloat = 24
    private let ovH: CGFloat = 28, capH: CGFloat = 24, sndH: CGFloat = 26
    private var vidH: CGFloat { compact ? 58 : 64 }
    private var labelW: CGFloat { compact ? 74 : 84 }
    private let gap: CGFloat = 4

    /// Packs overlapping items into rows (artifact: ovLanes).
    static func rows<T>(_ items: [T], start: (T) -> Double, end: (T) -> Double) -> [[T]] {
        var ends: [Double] = [], out: [[T]] = []
        for o in items.sorted(by: { start($0) < start($1) }) {
            if let i = ends.firstIndex(where: { $0 <= start(o) + 0.001 }) { ends[i] = end(o); out[i].append(o) }
            else { ends.append(end(o)); out.append([o]) }
        }
        return out.isEmpty ? [[]] : out
    }

    // phone (Cut AI-style): the playhead stays in the middle and the timeline slides under it
    @State private var scrollPos = ScrollPosition(edge: .leading)
    @State private var userScrolling = false

    var body: some View {
        GeometryReader { geo in
            if compact { phoneContent(width: geo.size.width, height: geo.size.height) }
            else { content(width: geo.size.width, height: geo.size.height) }
        }
    }

    private func phoneContent(width: CGFloat, height: CGFloat) -> some View {
        let total = CGFloat(max(m.total, 0.1))
        let pps: CGFloat = max(20, (width - 48) / total * CGFloat(zoom))   // zoom 1 = whole video about one screen wide
        let inset = width / 2
        let contentW = total * pps
        let textRows = m.p.texts.isEmpty ? [] : Self.rows(m.p.texts, start: { $0.start }, end: { $0.end })
        let pics: [PicItem] = m.p.images.map { PicItem(id: $0.id, start: $0.start, end: $0.end, sticker: nil) } + m.p.stickers.map { PicItem(id: $0.id, start: $0.start, end: $0.end, sticker: $0.spec.name) }
        let picRows = pics.isEmpty ? [] : Self.rows(pics, start: { $0.start }, end: { $0.end })
        return ZStack(alignment: .topLeading) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    phoneLeading(inset, textRows: textRows.count, picRows: picRows.count)
                    VStack(alignment: .leading, spacing: gap) {
                        TimelineRuler(total: total, pps: pps, width: contentW, height: rulerH)
                        videoLane(pps: pps)
                        ForEach(Array(textRows.enumerated()), id: \.offset) { _, row in textLane(row, pps: pps) }
                        ForEach(Array(picRows.enumerated()), id: \.offset) { _, row in imageLane(row, pps: pps) }
                        if m.p.captions.enabled { captionLane(pps: pps) }
                        if !m.p.sounds.isEmpty { soundLane(pps: pps) }
                        Spacer(minLength: 0)
                    }
                    .frame(width: contentW, alignment: .leading)
                    Color.clear.frame(width: inset)
                }
                .frame(height: height)
                .contentShape(Rectangle())
                .onTapGesture { if TimelineGate.ok { m.selectNone() } }
            }
            .scrollPosition($scrollPos)
            .onScrollPhaseChange { _, phase in userScrolling = phase != .idle }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, x in
                // you're sliding the timeline: the video follows
                if userScrolling && pinchBase == nil { m.seek(Double(min(contentW, max(0, x)) / pps)) }
            }
            .onChange(of: m.time) { if !userScrolling && pinchBase == nil { scrollPos.scrollTo(x: CGFloat(m.time) * pps) } }
            .onChange(of: zoom) { scrollPos.scrollTo(x: CGFloat(m.time) * pps) }
            .onAppear { scrollPos.scrollTo(x: CGFloat(m.time) * pps) }
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.01)
                    .onChanged { g in
                        guard let setZoom else { return }
                        TimelineGate.pinching()
                        if pinchBase == nil { pinchBase = zoom }
                        setZoom(min(24, max(1, (pinchBase ?? zoom) * g.magnification)))
                    }
                    .onEnded { _ in TimelineGate.pinching(); pinchBase = nil }
            )
            // the playhead: fixed in the middle
            Rectangle().fill(Color.white).frame(width: 2, height: max(0, height - rulerH + 4))
                .offset(x: inset - 1, y: rulerH - 4)
                .allowsHitTesting(false)
            // time counter on the ruler row (Cut AI)
            HStack(spacing: 4) {
                Text(btTime(m.time)).foregroundStyle(.white)
                Text("/ \(btTime(m.total))").foregroundStyle(BT.muted)
            }
            .font(.system(size: 14, weight: .medium, design: .monospaced))
            .padding(.leading, 14).padding(.trailing, 10)
            .frame(height: rulerH)
            .background(LinearGradient(colors: [BT.panel, BT.panel, BT.panel.opacity(0)], startPoint: .leading, endPoint: .trailing))
            .allowsHitTesting(false)
        }
        .clipped()
    }

    /// The space before 0:00 on the phone: each lane's button sits next to where it starts (Cut AI).
    private func phoneLeading(_ inset: CGFloat, textRows: Int, picRows: Int) -> some View {
        func icon(_ name: String, _ h: CGFloat) -> some View {
            Image(systemName: name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color(hex: 0xC9C9D3))
                .frame(width: 34, height: min(h, 30))
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x1F1F27)))
                .frame(height: h)
        }
        return VStack(alignment: .trailing, spacing: gap) {
            Color.clear.frame(height: rulerH)
            Button { m.edit { $0.review.muteAll.toggle() } } label: {
                VStack(spacing: 3) {
                    MuteIcon(muted: m.p.review.muteAll).frame(width: 18, height: 18)
                    Text(m.p.review.muteAll ? "Unmute" : "Mute clip\naudio").font(BT.font(10)).multilineTextAlignment(.center)
                }
                .foregroundStyle(m.p.review.muteAll ? BT.accent : Color(hex: 0xD6D6DE))
                .frame(height: vidH)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(m.p.review.muteAll ? "Unmute video" : "Mute video")
            ForEach(0..<textRows, id: \.self) { _ in icon("textformat", ovH) }
            ForEach(0..<picRows, id: \.self) { _ in icon("photo", ovH) }
            if m.p.captions.enabled { icon("captions.bubble", capH) }
            if !m.p.sounds.isEmpty { icon("music.note", sndH) }
            Spacer(minLength: 0)
        }
        .padding(.trailing, 12)
        .frame(width: inset, alignment: .trailing)
    }

    private func content(width: CGFloat, height: CGFloat) -> some View {
        let total = CGFloat(max(m.total, 0.1))
        let avail: CGFloat = width - labelW - 40
        let pps: CGFloat = max(20, avail / total * CGFloat(zoom))
        let contentW: CGFloat = max(avail, total * pps)
        let textRows = m.p.texts.isEmpty ? [] : Self.rows(m.p.texts, start: { $0.start }, end: { $0.end })
        let pics: [PicItem] = m.p.images.map { PicItem(id: $0.id, start: $0.start, end: $0.end, sticker: nil) } + m.p.stickers.map { PicItem(id: $0.id, start: $0.start, end: $0.end, sticker: $0.spec.name) }
        let picRows = pics.isEmpty ? [] : Self.rows(pics, start: { $0.start }, end: { $0.end })
        return HStack(alignment: .top, spacing: 0) {
            labels(textRows: textRows.count, picRows: picRows.count)
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: true) {
                    lanes(total: total, pps: pps, contentW: contentW, textRows: textRows, picRows: picRows)
                }
                .simultaneousGesture(
                    MagnifyGesture(minimumScaleDelta: 0.01)
                        .onChanged { g in
                            guard let setZoom else { return }
                            TimelineGate.pinching()
                            let base = pinchBase ?? zoom
                            if pinchBase == nil { pinchBase = zoom }
                            setZoom(min(24, max(1, base * g.magnification)))
                            reader.scrollTo("playhead", anchor: .center)      // keep the playhead in view while you zoom
                        }
                        .onEnded { _ in TimelineGate.pinching(); pinchBase = nil; reader.scrollTo("playhead", anchor: .center) }
                )
            }
        }
        .frame(height: height, alignment: .top)
    }

    private func label(_ t: String, _ h: CGFloat) -> some View {
        Text(t).font(BT.font(11)).foregroundStyle(BT.muted).frame(height: h, alignment: .center).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func labels(textRows: Int, picRows: Int) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            Color.clear.frame(height: rulerH)
            if compact { videoLabel }     // phone: video on top, everything else under it
            else { Spacer(minLength: 0) }
            ForEach(0..<textRows, id: \.self) { i in label(i == 0 ? "Text" : "", ovH) }
            ForEach(0..<picRows, id: \.self) { i in label(i == 0 ? "Overlays" : "", ovH) }
            if m.p.captions.enabled { label("Captions", capH) }
            if !m.p.sounds.isEmpty { label("Sounds", sndH) }
            if compact { Spacer(minLength: 0) } else { videoLabel }
        }
        .padding(.leading, compact ? 8 : 16).padding(.bottom, 10)
        .frame(width: labelW, alignment: .leading)
        .lineLimit(1)
    }

    private var videoLabel: some View {
            HStack(spacing: 6) {
                Text("Video")
                Button { m.edit { $0.review.muteAll.toggle() } } label: {
                    MuteIcon(muted: m.p.review.muteAll).frame(width: 12, height: 12)
                        .foregroundStyle(m.p.review.muteAll ? BT.onAccent : Color(hex: 0xC9C9D3))
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6).fill(m.p.review.muteAll ? BT.accent : Color(hex: 0x1B1B21)))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(m.p.review.muteAll ? BT.accent : Color(hex: 0x2E2E38)))
                }
                .buttonStyle(.plain)
                .help(m.p.review.muteAll ? "Video sound is off. Click to turn it back on" : "Mute the whole video (all clips)")
                .accessibilityLabel(m.p.review.muteAll ? "Unmute video" : "Mute video")
            }
            .font(BT.font(11)).foregroundStyle(BT.muted).frame(height: vidH)
    }

    private func lanes(total: CGFloat, pps: CGFloat, contentW: CGFloat, textRows: [[BTTextOverlay]], picRows: [[PicItem]]) -> some View {
        let playX: CGFloat = CGFloat(m.time) * pps
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: gap) {
                TimelineRuler(total: total, pps: pps, width: contentW, height: rulerH)
                if compact { videoLane(pps: pps) } else { Spacer(minLength: 0) }
                ForEach(Array(textRows.enumerated()), id: \.offset) { _, row in textLane(row, pps: pps) }
                ForEach(Array(picRows.enumerated()), id: \.offset) { _, row in imageLane(row, pps: pps) }
                if m.p.captions.enabled { captionLane(pps: pps) }
                if !m.p.sounds.isEmpty { soundLane(pps: pps) }
                if compact { Spacer(minLength: 0) } else { videoLane(pps: pps) }
            }
            .padding(.bottom, 10)
            // hover preview line: thin and see-through, follows the mouse (artifact: #hoverhead)
            if hoverPreview, let pk = m.peekTime {
                Rectangle().fill(Color.white.opacity(0.45)).frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .offset(x: CGFloat(pk) * pps)
                    .allowsHitTesting(false)
            }
            Rectangle().fill(Color.white).frame(width: 2)
                .frame(maxHeight: .infinity)
                .offset(x: playX)
                .allowsHitTesting(false)
            Triangle().fill(Color.white).frame(width: 10, height: 7).offset(x: playX - 4)
                .allowsHitTesting(false)
            Color.clear.frame(width: 1, height: 1).offset(x: playX).id("playhead")
        }
        .frame(width: contentW + 40, alignment: .leading)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { if TimelineGate.ok { m.selectNone() } }
        .simultaneousGesture(scrub(pps: pps))
        .onContinuousHover { phase in
            guard hoverPreview else { return }
            switch phase {
            case .active(let pt): m.peek(Double(max(0, pt.x) / pps))
            case .ended: m.peek(nil)
            }
        }
    }

    private func scrub(pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { g in
            guard pinchBase == nil, TimelineGate.ok else { return }       // two fingers = zoom, not seek
            m.peekTime = nil
            m.seek(Double(max(0, g.location.x) / pps))
        }
    }

    private func textLane(_ row: [BTTextOverlay], pps: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(row) { t in
                OverlayBlock(label: t.text.components(separatedBy: "\n").first ?? "", start: t.start, end: t.end, pps: pps, height: ovH,
                             fill: Color(hex: 0x5C2F40), selected: m.selectedText == t.id,
                             retime: { a, b in m.updateText(t.id) { $0.start = max(0, $0.start + a); $0.end = max($0.start + 0.1, $0.end + b) } },
                             snapEdge: { left in m.updateText(t.id) { m.snapEdge(&$0.start, &$0.end, left: left) } }) {
                    m.selectNone(); m.selectedText = t.id
                }
            }
        }
        .frame(height: ovH, alignment: .leading)
    }

    struct PicItem: Identifiable { let id: UUID; let start: Double; let end: Double; let sticker: String? }

    private func imageLane(_ row: [PicItem], pps: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(row) { i in
                if i.sticker != nil {
                    OverlayBlock(label: i.sticker ?? "", start: i.start, end: i.end, pps: pps, height: ovH,
                                 fill: Color(hex: 0xB4610F), selected: m.selectedSticker == i.id, textColor: Color(hex: 0xFFF3E0),
                                 retime: { a, b in m.updateSticker(i.id) { $0.start = max(0, $0.start + a); $0.end = max($0.start + 0.1, $0.end + b) } },
                                 snapEdge: { left in m.updateSticker(i.id) { m.snapEdge(&$0.start, &$0.end, left: left) } }) {
                        m.selectNone(); m.selectedSticker = i.id
                    }
                } else {
                    OverlayBlock(label: "Image", start: i.start, end: i.end, pps: pps, height: ovH,
                                 fill: Color(hex: 0x3B2F5C), selected: m.selectedImage == i.id,
                                 retime: { a, b in m.updateImage(i.id) { $0.start = max(0, $0.start + a); $0.end = max($0.start + 0.1, $0.end + b) } },
                                 snapEdge: { left in m.updateImage(i.id) { m.snapEdge(&$0.start, &$0.end, left: left) } }) {
                        m.selectNone(); m.selectedImage = i.id
                    }
                }
            }
        }
        .frame(height: ovH, alignment: .leading)
    }

    private func soundLane(pps: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(m.p.sounds) { snd in
                OverlayBlock(label: snd.name, start: snd.at, end: snd.at + snd.duration, pps: pps, height: sndH,
                             fill: Color(hex: 0x3A2A12), selected: m.selectedSound == snd.id, textColor: Color(hex: 0xFFE2B8),
                             border: Color(hex: 0x6B4A1C), selColor: Color(hex: 0xFFC27A), handles: false,
                             retime: { a, _ in m.updateSound(snd.id) { $0.at = max(0, $0.at + a) } }) {
                    m.selectNone(); m.selectedSound = snd.id
                }
            }
        }
        .frame(height: sndH, alignment: .leading)
    }

    private func captionLane(pps: CGFloat) -> some View {
        let chunks = m.captionChunks()
        return ZStack(alignment: .leading) {
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, c in
                Text(c.text).font(BT.font(10)).foregroundStyle(Color(hex: 0xB9CDF5)).lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(width: max(3, CGFloat(c.end - c.start) * pps - 1), height: capH - 4, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x24324D)))
                    .clipped()
                    .offset(x: CGFloat(c.start) * pps)
            }
        }
        .frame(height: capH, alignment: .leading)
    }

    private func videoLane(pps: CGFloat) -> some View {
        let st = m.starts()
        let segs = Array(m.shown.enumerated())
        return ZStack(alignment: .leading) {
            ForEach(segs, id: \.element.id) { pair in
                SegmentBlock(s: pair.element, label: label(for: pair.element, pair.offset), start: CGFloat(st[pair.element.id] ?? 0),
                             pps: pps, height: vidH, selected: m.selectedSeg == pair.element.id || m.pickedSegs.contains(pair.element.id),
                             wave: wave(for: pair.element), allMuted: m.p.review.muteAll,
                             fx: m.p.effects.filter { $0.segmentID == pair.element.id }.map(\.kind.name),
                             trim: { a, b in m.trim(pair.element.id, startBy: a, endBy: b) },
                             mute: { m.selectedSeg = pair.element.id; m.toggleMute() }) {
                    let id = pair.element.id
                    #if os(macOS)
                    let multi = !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
                    #else
                    let multi = false
                    #endif
                    if multi {   // Shift/⌘-click: pick several clips
                        var set = m.pickedSegs
                        if let cur = m.selectedSeg { set.insert(cur) }
                        if set.contains(id) { set.remove(id) } else { set.insert(id) }
                        let keepSel = set
                        m.selectNone(); m.pickedSegs = keepSel
                        if keepSel.count > 1 { Toast.shared.show("\(keepSel.count) clips picked · Save to my clips keeps them together") }
                    } else {
                        m.selectNone(); m.selectedSeg = id
                    }
                }
            }
        }
        .frame(height: vidH, alignment: .leading)
    }

    /// The clip's slice of the waveform (peaks, 50/s).
    private func wave(for s: BTSegment) -> [Float] {
        guard s.source == nil, !m.p.waveform.isEmpty else { return [] }
        let a = max(0, Int(s.start * 50)), b = min(m.p.waveform.count, Int(s.end * 50))
        return a < b ? Array(m.p.waveform[a..<b]) : []
    }

    /// What the clip says (talking heads) or its section/slot name (text posts, demo).
    private func label(for s: BTSegment, _ i: Int) -> String {
        if let t = s.text, !t.isEmpty { return t }
        if s.source == nil, !m.p.words.isEmpty {
            let w = m.p.words.filter { !$0.auto && $0.mid >= s.start && $0.mid < s.end }.map(\.w).joined(separator: " ")
            if !w.isEmpty { return w }
        }
        if m.p.kind == .textPost, m.p.texts.indices.contains(i) { return m.p.texts[i].text }
        return ""
    }
}

/// While you pinch the timeline (and a moment after), taps and drags on clips, text and sounds are ignored,
/// so zooming never selects, moves or opens anything.
enum TimelineGate {
    static var pinchUntil = Date.distantPast
    static var ok: Bool { Date() > pinchUntil }
    static func pinching() { pinchUntil = Date().addingTimeInterval(0.45) }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.closeSubpath() } }
}

/// The artifact's speaker icon (muteIcon).
struct MuteIcon: View {
    let muted: Bool
    var body: some View {
        SVGShape(muted ? "M4 9h3l4-4v14l-4-4H4z M16 9l5 6 M21 9l-5 6" : "M4 9h3l4-4v14l-4-4H4z M15.5 8.5a5 5 0 0 1 0 7 M18.5 5.5a9 9 0 0 1 0 13")
            .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

struct TimelineRuler: View {
    let total: CGFloat
    let pps: CGFloat
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        // artifact: the first of 0.5 · 1 · 2 · 5 · 10 · 15 · 30 · 60 s that is ≥ 70px apart
        let step: CGFloat = [0.5, 1, 2, 5, 10, 15, 30, 60].first { $0 * pps >= 70 } ?? 120
        let marks: [CGFloat] = Array(stride(from: 0, through: total, by: step))
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(BT.border).frame(height: 1).offset(y: height - 1)
            ForEach(marks, id: \.self) { t in
                HStack(alignment: .top, spacing: 0) {
                    Rectangle().fill(Color(hex: 0x2E2E36)).frame(width: 1, height: height)
                    Text(Self.label(Double(t), fine: step < 1)).font(BT.font(10)).foregroundStyle(BT.dim).monospacedDigit()
                        .padding(.leading, 4).padding(.top, 1)
                }
                .offset(x: t * pps)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    static func label(_ t: Double, fine: Bool) -> String {
        fine ? String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) : btTime(t)
    }
}

/// A text / picture / sound on its lane: drag it to move, drag its ends to change timing.
struct OverlayBlock: View {
    let label: String
    let start: Double
    let end: Double
    let pps: CGFloat
    let height: CGFloat
    let fill: Color
    let selected: Bool
    var textColor: Color = BT.text
    var border: Color? = nil
    var selColor: Color = .white
    var handles = true
    var retime: (Double, Double) -> Void = { _, _ in }
    /// double-click an end: snap it to the edge of the clip it sits on (true = the start)
    var snapEdge: ((Bool) -> Void)? = nil
    let tap: () -> Void
    @State private var dl: CGFloat = 0
    @State private var dr: CGFloat = 0
    @State private var dm: CGFloat = 0

    var body: some View {
        let w = max(6, CGFloat(end - start) * pps)
        Text(label).font(BT.font(11)).foregroundStyle(textColor).lineLimit(1)
            .padding(.horizontal, 10)
            .frame(width: max(6, w - dl + dr), height: height, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay { if let border { RoundedRectangle(cornerRadius: 6).strokeBorder(border, lineWidth: 1) } }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? selColor : Color.clear, lineWidth: 2))
            .clipShape(Rectangle().offset(x: -3, y: -3).size(width: 9999, height: height + 6))
            .overlay(alignment: .leading) { if handles { edge(left: true) { dl = $0 } done: { retime(Double($0 / pps), 0); dl = 0 } } }
            .overlay(alignment: .trailing) { if handles { edge(left: false) { dr = $0 } done: { retime(0, Double($0 / pps)); dr = 0 } } }
            .offset(x: CGFloat(start) * pps + dl + dm)
            .onTapGesture { if TimelineGate.ok { tap() } }
            .gesture(DragGesture(minimumDistance: 3).onChanged { g in dm = TimelineGate.ok ? g.translation.width : 0 }.onEnded { g in
                defer { dm = 0 }
                guard TimelineGate.ok else { return }        // part of a pinch: don't move anything
                let d = Double(g.translation.width / pps); tap(); retime(d, d)
            })
    }

    private func edge(left: Bool, _ moving: @escaping (CGFloat) -> Void, done: @escaping (CGFloat) -> Void) -> some View {
        Rectangle().fill(Color.white.opacity(0.001)).frame(width: 8)
            .onTapGesture(count: 2) { if TimelineGate.ok { tap(); snapEdge?(left) } }
            .help(left ? "Drag to change when it starts · double-click to snap to the clip's start" : "Drag to change when it ends · double-click to snap to the clip's end")
            .gesture(DragGesture(minimumDistance: 1).onChanged { moving(TimelineGate.ok ? $0.translation.width : 0) }.onEnded { g in
                if TimelineGate.ok { done(g.translation.width) } else { moving(0); done(0) }
            })
            #if os(macOS)
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            #endif
    }
}

/// A kept clip on the video lane (artifact: .seg.keep): pink 2px border, pink 9px edge handles,
/// what you said, a blue waveform along the bottom, speed / effect tags and how long it plays.
struct SegmentBlock: View {
    let s: BTSegment
    let label: String
    let start: CGFloat
    let pps: CGFloat
    let height: CGFloat
    let selected: Bool
    var wave: [Float] = []
    var allMuted = false
    var fx: [String] = []
    var trim: (Double, Double) -> Void = { _, _ in }
    var mute: () -> Void = {}
    let tap: () -> Void
    @State private var dragA: CGFloat = 0
    @State private var dragB: CGFloat = 0
    @State private var hover = false

    private var length: Double { s.keep ? s.playDuration : s.duration }
    private var dur: String { length < 60 ? String(format: "%.1fs", length) : String(format: "%d:%02d", Int(length) / 60, Int(length.rounded()) % 60) }

    var body: some View {
        let w: CGFloat = max(4, CGFloat(length) * pps - 2)
        let ww = max(4, w - dragA + dragB)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(s.keep ? Color(hex: 0x2B2B33) : Color(hex: 0x1F1F25))
            if !wave.isEmpty {
                BottomWave(values: wave).fill(Color(red: 76 / 255, green: 141 / 255, blue: 1, opacity: 0.95))
                    .frame(height: height * 0.55).frame(maxHeight: .infinity, alignment: .bottom)
                    .opacity(s.muted || allMuted ? 0.25 : 0.9)
                    .allowsHitTesting(false)
            }
            Text(label).font(BT.font(11)).lineLimit(1).shadow(color: .black, radius: 1, y: 1)
                .padding(.leading, 14).padding(.trailing, 36).padding(.top, 6)
            if s.keep && s.speed != 1 {
                tag(EditorModel.speedLabel(s.speed)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.leading, 12).padding(.bottom, 4)
            }
            if CGFloat(length) * pps >= 46 {
                tag(dur).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, 12).padding(.bottom, 4)
            }
            if !fx.isEmpty {
                Text(Array(Set(fx)).sorted().joined(separator: " + ")).font(BT.font(9, .bold)).foregroundStyle(BT.onAccent)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(BT.accent))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.trailing, s.muted || hover ? 36 : 12).padding(.top, 3)
            }
            if s.muted || hover {
                Button(action: mute) {
                    MuteIcon(muted: s.muted).frame(width: 11, height: 11)
                        .foregroundStyle(s.muted ? BT.onAccent : Color.white)
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(s.muted ? BT.accent : Color.black.opacity(0.55)))
                }
                .buttonStyle(.plain)
                .help(s.muted ? "This clip is muted. Click to unmute" : "Mute this clip")
                .frame(maxWidth: .infinity, alignment: .topTrailing).padding(.trailing, 12).padding(.top, 3)
            }
        }
        .frame(width: ww, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            if s.keep { RoundedRectangle(cornerRadius: 6).strokeBorder(BT.accent, lineWidth: 2) }
            else { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(hex: 0x4A4A55), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
        }
        .overlay(alignment: .leading) { if s.keep { handle(left: true) { dragA = $0 } done: { trim(Double($0 / pps) * s.speed, 0); dragA = 0 } } }
        .overlay(alignment: .trailing) { if s.keep { handle(left: false) { dragB = $0 } done: { trim(0, Double($0 / pps) * s.speed); dragB = 0 } } }
        .padding(1)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? Color.white : Color.clear, lineWidth: 2))
        .offset(x: start * pps + dragA)
        .onHover { hover = $0 }
        .onTapGesture { if TimelineGate.ok { tap() } }
    }

    private func tag(_ t: String) -> some View {
        Text(t).font(BT.font(10, .bold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x111114).opacity(0.85)))
    }

    /// The pink grab bar on a clip's edge: drag to bring back or trim footage.
    func handle(left: Bool, _ moving: @escaping (CGFloat) -> Void, done: @escaping (CGFloat) -> Void) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: left ? 4 : 0, bottomLeadingRadius: left ? 4 : 0, bottomTrailingRadius: left ? 0 : 4, topTrailingRadius: left ? 0 : 4)
            .fill(BT.accent).frame(width: 9)
            .gesture(DragGesture(minimumDistance: 1).onChanged { moving(TimelineGate.ok ? $0.translation.width : 0) }.onEnded { g in
                if TimelineGate.ok { done(g.translation.width) } else { moving(0); done(0) }
            })
            #if os(macOS)
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            #endif
    }
}

/// Waveform bars standing on the bottom edge (the artifact's .cwave).
struct BottomWave: Shape {
    let values: [Float]
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard !values.isEmpty, r.width > 0 else { return p }
        let cols = max(1, Int(r.width))
        let step = Double(values.count) / Double(cols)
        for x in 0..<cols {
            let lo = Int(Double(x) * step), hi = max(lo + 1, min(values.count, Int(Double(x + 1) * step) + 1))
            let v = CGFloat(values[min(lo, values.count - 1)..<min(hi, values.count)].max() ?? 0)
            let h = max(1, v * r.height)
            p.addRect(CGRect(x: r.minX + CGFloat(x), y: r.maxY - h, width: 1, height: h))
        }
        return p
    }
}

/// Waveform bars, mirrored around the middle.
struct WaveShape: Shape {
    let values: [Float]
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard !values.isEmpty else { return p }
        let bars = max(1, Int(r.width / 3))
        let step = Double(values.count) / Double(bars)
        for b in 0..<bars {
            let lo = Int(Double(b) * step), hi = max(lo + 1, min(values.count, Int(Double(b + 1) * step)))
            let v = CGFloat(values[lo..<hi].max() ?? 0)
            let h = max(1, v * r.height)
            p.addRect(CGRect(x: r.minX + CGFloat(b) * 3, y: r.midY - h / 2, width: 2, height: h))
        }
        return p
    }
}
