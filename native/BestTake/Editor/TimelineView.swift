import SwiftUI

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
                videoLane(pps: pps)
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

    private func videoLane(pps: CGFloat) -> some View {
        let st = m.starts()
        let segs = Array(m.shown.enumerated())
        return ZStack(alignment: .leading) {
            ForEach(segs, id: \.element.id) { pair in
                SegmentBlock(s: pair.element, label: label(for: pair.offset), start: CGFloat(st[pair.element.id] ?? 0),
                             pps: pps, height: laneH, selected: m.selectedSeg == pair.element.id) {
                    m.selectedSeg = pair.element.id; m.selectedText = nil
                }
            }
        }
        .frame(height: laneH, alignment: .leading)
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
    let tap: () -> Void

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
        .frame(width: w, height: height)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(border, style: StrokeStyle(lineWidth: selected ? 3 : 2, dash: dash)))
        .opacity(s.keep ? 1 : 0.5)
        .offset(x: start * pps)
        .onTapGesture(perform: tap)
    }
}
