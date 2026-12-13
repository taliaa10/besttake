import SwiftUI

/// The timeline: ruler, Text lane, Video lane, playhead (artifact: .tl-wrap).
struct TimelineView: View {
    @ObservedObject var m: EditorModel
    var zoom: Double = 1
    var compact = false

    var body: some View {
        let total = max(m.total, 0.1)
        GeometryReader { geo in
            let labelW: CGFloat = compact ? 56 : 70
            let avail = geo.size.width - labelW - 16
            let pps = max(20, avail / total * zoom)          // points per second
            let contentW = max(avail, total * pps)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Color.clear.frame(height: compact ? 22 : 30)
                    if !m.p.texts.isEmpty { laneLabel("Text", h: 28) }
                    HStack(spacing: 4) {
                        Text("Video")
                        Button { m.edit { $0.review.muteAll.toggle() } } label: {
                            Image(systemName: m.p.review.muteAll ? "speaker.slash" : "speaker.wave.1").font(.system(size: 10))
                                .frame(width: 20, height: 20)
                                .background(RoundedRectangle(cornerRadius: 5).fill(BT.surface))
                        }
                        .buttonStyle(.plain).accessibilityLabel("Mute all clip sound")
                    }
                    .font(BT.font(11)).foregroundStyle(BT.muted).frame(height: compact ? 52 : 64)
                }
                .padding(.leading, compact ? 10 : 16)
                .frame(width: labelW, alignment: .leading)

                ScrollView(.horizontal, showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            ruler(total: total, pps: pps, width: contentW)
                            if !m.p.texts.isEmpty { textLane(pps: pps) }
                            videoLane(pps: pps)
                        }
                        Rectangle().fill(Color.white).frame(width: 2)
                            .frame(maxHeight: .infinity)
                            .offset(x: m.time * pps)
                            .allowsHitTesting(false)
                    }
                    .frame(width: contentW + 8, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                        if g.startLocation.y < (compact ? 22 : 30) || abs(g.translation.width) > 4 { m.seek(g.location.x / pps) }
                    })
                }
            }
        }
    }

    private func laneLabel(_ t: String, h: CGFloat) -> some View {
        Text(t).font(BT.font(11)).foregroundStyle(BT.muted).frame(height: h)
    }

    private func ruler(total: Double, pps: Double, width: Double) -> some View {
        let step: Double = pps > 140 ? 0.5 : (pps > 60 ? 1 : 5)
        let marks = Array(stride(from: 0.0, through: total, by: step))
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(BT.border).frame(height: 1).offset(y: compact ? 21 : 29)
            ForEach(marks, id: \.self) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(step < 1 ? String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) : btTime(t))
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(BT.dim)
                    Rectangle().fill(BT.border2).frame(width: 1, height: 6)
                }
                .offset(x: t * pps + 2)
            }
        }
        .frame(width: width, height: compact ? 22 : 30, alignment: .topLeading)
    }

    private func textLane(pps: Double) -> some View {
        ZStack(alignment: .leading) {
            ForEach(m.p.texts) { t in
                Text(t.text).font(BT.font(11)).lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(width: max(24, (t.end - t.start) * pps - 2), height: 28, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x5C2A3C)))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(m.selectedText == t.id ? BT.accent : .clear, lineWidth: 2))
                    .offset(x: t.start * pps)
                    .onTapGesture { m.selectedText = t.id; m.selectedSeg = nil; m.seek(t.start) }
            }
        }
        .frame(height: 28, alignment: .leading)
    }

    private func videoLane(pps: Double) -> some View {
        let st = m.starts()
        return ZStack(alignment: .leading) {
            ForEach(Array(m.shown.enumerated()), id: \.element.id) { i, s in
                let w = (s.keep ? s.playDuration : s.duration) * pps
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6).fill(s.keep ? BT.surface2 : BT.surface)
                    HStack(spacing: 4) {
                        Text(m.p.kind == .textPost ? (m.p.texts.indices.contains(i) ? m.p.texts[i].text : "Clip \(i + 1)") : "Clip \(i + 1)").lineLimit(1)
                        if s.muted { Image(systemName: "speaker.slash") }
                        if s.flipped { Image(systemName: "arrow.left.and.right") }
                    }
                    .font(BT.font(11)).padding(6)
                    Text(String(format: "%.1fs", s.keep ? s.playDuration : s.duration) + (s.speed != 1 && s.keep ? " · \(EditorModel.speedLabel(s.speed))" : ""))
                        .font(BT.font(10, .semibold))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.6)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(5)
                }
                .frame(width: max(8, w - 2), height: compact ? 52 : 64)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(s.keep ? BT.accent : BT.border2, style: StrokeStyle(lineWidth: (m.selectedSeg == s.id) ? 3 : 2, dash: s.keep ? [] : [4, 3])))
                .opacity(s.keep ? 1 : 0.5)
                .offset(x: (st[s.id] ?? 0) * pps)
                .onTapGesture { m.selectedSeg = s.id; m.selectedText = nil; m.seek((st[s.id] ?? 0) + 0.01) }
            }
        }
        .frame(height: compact ? 52 : 64, alignment: .leading)
    }
}
