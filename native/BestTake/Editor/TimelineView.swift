import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The timeline: ruler, Text lane, Video lane, playhead (artifact: .tl-wrap).
struct TimelineView: View {
    @ObservedObject var m: EditorModel
    var zoom: Double = 1
    var compact = false

    private var rulerH: CGFloat { compact ? 22 : 30 }
    private var laneH: CGFloat { compact ? 52 : 64 }
    private var labelW: CGFloat { compact ? 56 : 70 }

    var body: some View {
        GeometryReader { geo in
            content(width: geo.size.width)
        }
    }

    private func content(width: CGFloat) -> some View {
        let total = CGFloat(max(m.total, 0.1))
        let avail: CGFloat = width - labelW - 16
        let pps: CGFloat = max(20, avail / total * CGFloat(zoom))
        let contentW: CGFloat = max(avail, total * pps)
        return HStack(alignment: .top, spacing: 0) {
            labels
            ScrollView(.horizontal, showsIndicators: true) {
                lanes(total: total, pps: pps, contentW: contentW)
            }
        }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: rulerH)
            if !m.p.texts.isEmpty {
                Text("Text").font(BT.font(11)).foregroundStyle(BT.muted).frame(height: 28)
            }
            if !m.p.images.isEmpty {
                Text("Overlays").font(BT.font(11)).foregroundStyle(BT.muted).frame(height: 28)
            }
            HStack(spacing: 4) {
                Text("Video")
                Button { m.edit { $0.review.muteAll.toggle() } } label: {
                    Image(systemName: m.p.review.muteAll ? "speaker.slash" : "speaker.wave.1").font(.system(size: 10))
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(BT.surface))
                }
                .buttonStyle(.plain).accessibilityLabel("Mute all clip sound")
            }
            .font(BT.font(11)).foregroundStyle(BT.muted).frame(height: laneH)
            if !m.p.sounds.isEmpty {
                Text("Sounds").font(BT.font(11)).foregroundStyle(BT.muted).frame(height: 26)
            }
            if m.p.captions.enabled {
                Text("Captions").font(BT.font(11)).foregroundStyle(BT.muted).frame(height: 24)
            }
        }
        .padding(.leading, compact ? 10 : 16)
        .frame(width: labelW, alignment: .leading)
    }

    private func lanes(total: CGFloat, pps: CGFloat, contentW: CGFloat) -> some View {
        let playX: CGFloat = CGFloat(m.time) * pps
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 4) {
                TimelineRuler(total: total, pps: pps, width: contentW, height: rulerH)
                if !m.p.texts.isEmpty { textLane(pps: pps) }
                if !m.p.images.isEmpty { imageLane(pps: pps) }
                videoLane(pps: pps)
                if !m.p.sounds.isEmpty { soundLane(pps: pps) }
                if m.p.captions.enabled { captionLane(pps: pps) }
            }
            Rectangle().fill(Color.white).frame(width: 2)
                .frame(maxHeight: .infinity)
                .offset(x: playX)
                .allowsHitTesting(false)
        }
        .frame(width: contentW + 8, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(scrub(pps: pps))
    }

    private func scrub(pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { g in
            m.seek(Double(max(0, g.location.x) / pps))
        }
    }

    private func textLane(pps: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(m.p.texts) { t in
                TextBlock(t: t, pps: pps, selected: m.selectedText == t.id) {
                    m.selectedText = t.id; m.selectedSeg = nil
                }
            }
        }
        .frame(height: 28, alignment: .leading)
    }

    private func imageLane(pps: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(m.p.images) { i in
                LaneBlock(label: "Picture", start: CGFloat(i.start), length: CGFloat(i.end - i.start), pps: pps, height: 28,
                          fill: Color(hex: 0x24365C), selected: m.selectedImage == i.id) {
                    m.selectedImage = i.id; m.selectedText = nil; m.selectedSeg = nil; m.selectedSound = nil
                }
            }
        }
        .frame(height: 28, alignment: .leading)
    }

    private func soundLane(pps: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(m.p.sounds) { snd in
                LaneBlock(label: snd.name, start: CGFloat(snd.at), length: CGFloat(snd.duration), pps: pps, height: 26,
                          fill: Color(hex: 0x1E4A36), selected: m.selectedSound == snd.id) {
                    m.selectedSound = snd.id; m.selectedText = nil; m.selectedImage = nil; m.selectedSeg = nil
                }
            }
        }
        .frame(height: 26, alignment: .leading)
    }

    private func captionLane(pps: CGFloat) -> some View {
        let chunks = m.captionChunks()
        return ZStack(alignment: .leading) {
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, c in
                RoundedRectangle(cornerRadius: 4).fill(BT.accent.opacity(0.2))
                    .frame(width: max(4, CGFloat(c.end - c.start) * pps - 2), height: 24)
                    .offset(x: CGFloat(c.start) * pps)
            }
        }
        .frame(height: 24, alignment: .leading)
    }

    private func videoLane(pps: CGFloat) -> some View {
        let st = m.starts()
        let segs = Array(m.shown.enumerated())
        return ZStack(alignment: .leading) {
            ForEach(segs, id: \.element.id) { pair in
                SegmentBlock(s: pair.element, label: label(for: pair.offset), start: CGFloat(st[pair.element.id] ?? 0),
                             pps: pps, height: laneH, selected: m.selectedSeg == pair.element.id,
                             wave: wave(for: pair.element),
                             trim: { a, b in m.trim(pair.element.id, startBy: a, endBy: b) }) {
                    m.selectedSeg = pair.element.id; m.selectedText = nil; m.selectedImage = nil; m.selectedSound = nil
                }
            }
        }
        .frame(height: laneH, alignment: .leading)
    }

    /// The clip's slice of the waveform (peaks, 50/s), about 2 bars per point.
    private func wave(for s: BTSegment) -> [Float] {
        guard s.source == nil, !m.p.waveform.isEmpty else { return [] }
        let a = max(0, Int(s.start * 50)), b = min(m.p.waveform.count, Int(s.end * 50))
        return a < b ? Array(m.p.waveform[a..<b]) : []
    }

    private func label(for i: Int) -> String {
        if m.p.kind == .textPost, m.p.texts.indices.contains(i) { return m.p.texts[i].text }
        return "Clip \(i + 1)"
    }
}

struct TimelineRuler: View {
    let total: CGFloat
    let pps: CGFloat
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let step: CGFloat = pps > 140 ? 0.5 : (pps > 60 ? 1 : 5)
        let marks: [CGFloat] = Array(stride(from: 0, through: total, by: step))
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(BT.border).frame(height: 1).offset(y: height - 1)
            ForEach(marks, id: \.self) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.label(Double(t), fine: step < 1))
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(BT.dim)
                    Rectangle().fill(BT.border2).frame(width: 1, height: 6)
                }
                .offset(x: t * pps + 2)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    static func label(_ t: Double, fine: Bool) -> String {
        fine ? String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) : btTime(t)
    }
}

struct TextBlock: View {
    let t: BTTextOverlay
    let pps: CGFloat
    let selected: Bool
    let tap: () -> Void

    var body: some View {
        let w: CGFloat = max(24, CGFloat(t.end - t.start) * pps - 2)
        Text(t.text).font(BT.font(11)).lineLimit(1)
            .padding(.horizontal, 8)
            .frame(width: w, height: 28, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x5C2A3C)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? BT.accent : Color.clear, lineWidth: 2))
            .offset(x: CGFloat(t.start) * pps)
            .onTapGesture(perform: tap)
    }
}

struct SegmentBlock: View {
    let s: BTSegment
    let label: String
    let start: CGFloat
    let pps: CGFloat
    let height: CGFloat
    let selected: Bool
    var wave: [Float] = []
    var trim: (Double, Double) -> Void = { _, _ in }
    let tap: () -> Void
    @State private var dragA: CGFloat = 0
    @State private var dragB: CGFloat = 0

    private var length: Double { s.keep ? s.playDuration : s.duration }
    private var badge: String {
        var b = String(format: "%.1fs", length)
        if s.keep && s.speed != 1 { b += " · " + EditorModel.speedLabel(s.speed) }
        return b
    }

    var body: some View {
        let w: CGFloat = max(8, CGFloat(length) * pps - 2)
        let border: Color = s.keep ? BT.accent : BT.border2
        let dash: [CGFloat] = s.keep ? [] : [4, 3]
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(s.keep ? BT.surface2 : BT.surface)
            if !wave.isEmpty { WaveShape(values: wave).fill(BT.muted.opacity(0.35)).padding(.vertical, 6).allowsHitTesting(false) }
            HStack(spacing: 4) {
                Text(label).lineLimit(1)
                if s.muted { Image(systemName: "speaker.slash") }
                if s.flipped { Image(systemName: "arrow.left.and.right") }
            }
            .font(BT.font(11)).padding(6)
            Text(badge)
                .font(BT.font(10, .semibold))
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.6)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(5)
        }
        .frame(width: max(8, w - dragA + dragB), height: height)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(border, style: StrokeStyle(lineWidth: selected ? 3 : 2, dash: dash)))
        .overlay(alignment: .leading) { handle { dragA = $0 } done: { trim(Double($0 / pps) * (s.keep ? s.speed : 1), 0); dragA = 0 } }
        .overlay(alignment: .trailing) { handle { dragB = $0 } done: { trim(0, Double($0 / pps) * (s.keep ? s.speed : 1)); dragB = 0 } }
        .opacity(s.keep ? 1 : 0.5)
        .offset(x: start * pps + dragA)
        .onTapGesture(perform: tap)
    }
}

extension SegmentBlock {
    /// A grab bar on a clip's edge: drag to trim.
    func handle(_ moving: @escaping (CGFloat) -> Void, done: @escaping (CGFloat) -> Void) -> some View {
        Rectangle().fill(Color.white.opacity(0.001)).frame(width: 10)
            .overlay(Capsule().fill(BT.accent).frame(width: 3, height: 18).opacity(selected ? 1 : 0))
            .gesture(DragGesture(minimumDistance: 2).onChanged { moving($0.translation.width) }.onEnded { done($0.translation.width) })
            #if os(macOS)
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            #endif
    }
}

/// A plain block on a lane (pictures, sounds).
struct LaneBlock: View {
    let label: String
    let start: CGFloat
    let length: CGFloat
    let pps: CGFloat
    let height: CGFloat
    let fill: Color
    let selected: Bool
    let tap: () -> Void
    var body: some View {
        Text(label).font(BT.font(11)).lineLimit(1)
            .padding(.horizontal, 8)
            .frame(width: max(24, length * pps - 2), height: height, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? BT.accent : Color.clear, lineWidth: 2))
            .offset(x: start * pps)
            .onTapGesture(perform: tap)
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
