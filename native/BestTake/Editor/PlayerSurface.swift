import SwiftUI
import AVFoundation

/// The video, drawn by AVPlayerLayer (no system controls; BestTake has its own).
#if os(macOS)
import AppKit
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let l = AVPlayerLayer(player: player)
        l.videoGravity = .resizeAspect
        l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer = CALayer()
        v.layer?.addSublayer(l)
        l.frame = v.bounds
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        (v.layer?.sublayers?.first as? AVPlayerLayer)?.frame = v.bounds
    }
}
#else
import UIKit
final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .clear
        return v
    }
    func updateUIView(_ v: PlayerUIView, context: Context) {}
}
#endif

/// The 9:16 preview with text overlays and the optional TikTok view on top.
struct PreviewStage: View {
    @ObservedObject var m: EditorModel
    var tiktokView: Bool
    var zoom: Double = 1
    var fullScreen = false        // the whole 9:16 frame on the phone screen (black bars, never cropped)
    // click a text that's already selected (or double-click it): type right on the video
    @State private var editing: UUID?
    @State private var draft = ""
    @FocusState private var typing: Bool

    var body: some View {
        GeometryReader { geo in
            let h = min(geo.size.height, geo.size.width * 16 / 9) * (fullScreen ? 1 : zoom)   // always the whole 9:16 frame, never cropped
            let w = h * 9 / 16
            ZStack {
                RoundedRectangle(cornerRadius: fullScreen ? 0 : 10).fill(Color.black)
                PlayerSurface(player: m.player)
                    .contentShape(Rectangle())
                    .onTapGesture { if editing != nil { finishEditing() } else { m.selectNone(); m.togglePlay() } }   // click the video: play / pause (or finish typing)
                    // a text, picture or sticker is selected and on screen: drag anywhere on the video to move it
                    .gesture(DragGesture(minimumDistance: 3).onEnded { g in moveSelected(dx: g.translation.width / w, dy: g.translation.height / h) })
                ForEach(m.p.texts.filter { m.shownTime >= $0.start && m.shownTime <= $0.end }) { t in
                    let it = TextDraw.item(t)
                    let r = TextDraw.bounds(it, W: w, H: h)
                    TextItemView(item: it, w: w, h: h)
                    Color.white.opacity(0.001)
                        .frame(width: r.width + 8, height: r.height + 8)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(m.selectedText == t.id ? BT.accent : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                        .rotationEffect(.degrees(t.rotation))
                        .position(x: r.midX, y: r.midY)
                        .onTapGesture { if m.selectedText == t.id { startEditing(t) } else { finishEditing(); m.selectNone(); m.selectedText = t.id } }
                        .gesture(DragGesture().onEnded { g in
                            m.updateText(t.id) { $0.x = min(0.95, max(0.05, t.x + g.translation.width / w)); $0.y = min(0.95, max(0.05, t.y + g.translation.height / h)) }
                        })
                }
                ForEach(m.p.images.filter { m.shownTime >= $0.start && m.shownTime <= $0.end }) { i in
                    LocalImage(url: m.imageURL(i))
                        .frame(width: w * i.width)
                        .rotationEffect(.degrees(i.rotation))
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(m.selectedImage == i.id ? BT.accent : .clear, lineWidth: 2))
                        .position(x: w * i.x, y: h * i.y)
                        .onTapGesture { m.selectNone(); m.selectedImage = i.id }
                        .gesture(DragGesture().onEnded { g in
                            m.updateImage(i.id) { $0.x = min(0.98, max(0.02, i.x + g.translation.width / w)); $0.y = min(0.98, max(0.02, i.y + g.translation.height / h)) }
                        })
                }
                ForEach(m.p.stickers.filter { m.shownTime >= $0.start && m.shownTime <= $0.end }) { st in
                    let r = StickerDraw.box(st, W: w, H: h)
                    StickerView(s: st, time: m.shownTime, w: w, h: h)
                    Color.white.opacity(0.001)
                        .frame(width: r.width + 8, height: r.height + 8)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(m.selectedSticker == st.id ? BT.accent : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                        .rotationEffect(.degrees(st.rotation))
                        .position(x: r.midX, y: r.midY)
                        .onTapGesture { m.selectNone(); m.selectedSticker = st.id }
                        .gesture(DragGesture().onEnded { g in
                            m.updateSticker(st.id) { $0.x = min(0.98, max(0.02, st.x + g.translation.width / w)); $0.y = min(0.98, max(0.02, st.y + g.translation.height / h)) }
                        })
                }
                if let id = editing, let t = m.p.texts.first(where: { $0.id == id }) {
                    let r = TextDraw.bounds(TextDraw.item(t), W: w, H: h)
                    let lines = CGFloat(max(1, t.text.components(separatedBy: "\n").count))
                    TextField("", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(BT.font(min(60, max(11, r.height / lines * 0.78)), .bold))
                        .foregroundStyle(.white).multilineTextAlignment(.center)
                        .focused($typing)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .frame(width: min(w - 8, max(r.width + 20, 120)))
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.72)))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(BT.accent, lineWidth: 1.5))
                        .position(x: min(max(r.midX, 70), w - 70), y: r.midY)
                        .onKeyPress(keys: [.return]) { press in
                            if press.modifiers.contains(.shift) { return .ignored }   // Shift+Return = new line
                            finishEditing(); return .handled
                        }
                        .onKeyPress(.escape) { editing = nil; typing = false; return .handled }   // Esc = forget the typing
                        .onChange(of: typing) { _, now in if !now { finishEditing() } }
                }
                if let cap = m.currentCaption() {
                    TextItemView(item: TextDraw.caption(cap, m.p.captions), w: w, h: h)
                }
                if tiktokView && !fullScreen { TikTokViewOverlay(m: m, w: w, h: h) }
                if m.recutting {
                    VStack(spacing: 8) {
                        ProgressView(value: m.recutProgress).tint(BT.accent).frame(width: w * 0.6)
                        Text("AI cut… \(Int(m.recutProgress * 100))%").font(BT.font(12, .medium))
                    }
                    .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.75)))
                }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: fullScreen ? 0 : 10))
            .allowsHitTesting(!fullScreen)
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay {
                if tiktokView && fullScreen {
                    // the video is letterboxed: keep the bottom buttons above the bar under it
                    let vh = min(geo.size.height, geo.size.width * 16 / 9)
                    TikTokViewOverlay(m: m, w: geo.size.width, h: geo.size.height, bottomInset: max(0, (geo.size.height - vh) / 2))
                }
            }   // TikTok's buttons sit on the phone's screen edges
            .clipped()
        }
    }
}

extension PreviewStage {
    func startEditing(_ t: BTTextOverlay) {
        m.selectNone(); m.selectedText = t.id
        draft = t.text; editing = t.id
        DispatchQueue.main.async { typing = true }
    }
    /// Save what was typed (one undo step) and close the box.
    func finishEditing() {
        guard let id = editing else { return }
        editing = nil; typing = false
        let new = draft.trimmingCharacters(in: .newlines)
        if let t = m.p.texts.first(where: { $0.id == id }), t.text != new, !new.isEmpty { m.updateText(id) { $0.text = new } }
    }
    /// Move whichever text, picture or sticker is selected (if it's showing right now) by a fraction of the frame.
    func moveSelected(dx: Double, dy: Double) {
        let t = m.shownTime
        if let id = m.selectedText, let o = m.p.texts.first(where: { $0.id == id }), t >= o.start, t <= o.end {
            m.updateText(id) { $0.x = min(0.95, max(0.05, o.x + dx)); $0.y = min(0.95, max(0.05, o.y + dy)) }
        } else if let id = m.selectedImage, let o = m.p.images.first(where: { $0.id == id }), t >= o.start, t <= o.end {
            m.updateImage(id) { $0.x = min(0.98, max(0.02, o.x + dx)); $0.y = min(0.98, max(0.02, o.y + dy)) }
        } else if let id = m.selectedSticker, let o = m.p.stickers.first(where: { $0.id == id }), t >= o.start, t <= o.end {
            m.updateSticker(id) { $0.x = min(0.98, max(0.02, o.x + dx)); $0.y = min(0.98, max(0.02, o.y + dy)) }
        }
    }
}

/// Preview-only TikTok For You layout, so nothing important hides under TikTok's buttons
/// (artifact: ttview.js + .ttv styles; sizes are the same % of the frame).
struct TikTokViewOverlay: View {
    @ObservedObject var m: EditorModel
    let w: CGFloat
    let h: CGFloat
    /// Height of the black bar under the video (full screen). The bottom buttons sit above it, like TikTok.
    var bottomInset: CGFloat = 0
    var body: some View {
        let cw = w / 100, ch = (h - bottomInset) / 100            // cqw, cqh (of the video area)
        let lib = Library.shared
        let handle = lib.settings.handle.replacingOccurrences(of: "@", with: "").isEmpty ? "ms.lia_love" : lib.settings.handle.replacingOccurrences(of: "@", with: "")
        let prod = lib.product(for: m.p)
        let btn = String((m.p.review.linkName.isEmpty ? (prod.map { $0.linkName.isEmpty ? $0.name : $0.linkName } ?? "") : m.p.review.linkName).prefix(30))
        let cap = Self.fullCaption(m.p, prod)
        ZStack(alignment: .topLeading) {
            // status bar: 8:00 · signal · battery
            HStack(spacing: 1.6 * cw) {
                Text("8:00").font(BTFonts.ui(4.2 * cw, weight: 600)).frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .bottom, spacing: 0.5 * cw) {
                    ForEach(0..<4) { i in RoundedRectangle(cornerRadius: 0.2 * cw).frame(width: 0.7 * cw, height: CGFloat(i + 1) * 0.6 * cw + 0.4 * cw) }
                }
                HStack(spacing: 0.3 * cw) {
                    RoundedRectangle(cornerRadius: 0.9 * cw).stroke(Color.white, lineWidth: 0.35 * cw).frame(width: 5.6 * cw, height: 2.8 * cw)
                        .overlay(RoundedRectangle(cornerRadius: 0.5 * cw).fill(Color.white).padding(0.6 * cw))
                    RoundedRectangle(cornerRadius: 0.2 * cw).fill(Color.white.opacity(0.6)).frame(width: 0.4 * cw, height: 1 * cw)
                }
            }
            .padding(.leading, 9 * cw).padding(.trailing, 6 * cw)
            .frame(width: w).offset(y: 1.8 * ch)
            // LIVE · Following / For You · search
            HStack {
                ZStack {
                    SVGShape("M3 7h18v13H3z M8 3l4 4 4-4").stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    Text("LIVE").font(.system(size: 1.5 * cw, weight: .heavy)).offset(y: 0.75 * cw)
                }
                .frame(width: 6.4 * cw, height: 6.4 * cw)
                Spacer()
                HStack(spacing: 4.2 * cw) {
                    Text("Following").foregroundStyle(Color.white.opacity(0.7))
                    Text("For You").overlay(alignment: .bottom) { Capsule().fill(Color.white).frame(width: 4.4 * cw, height: 0.6 * cw).offset(y: 1.4 * cw) }
                }
                .font(BTFonts.ui(4.3 * cw, weight: 600))
                Spacer()
                SVGShape("M17.5 11a6.5 6.5 0 1 1-13 0a6.5 6.5 0 1 1 13 0z M16 16l4.5 4.5").stroke(Color.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .frame(width: 6.4 * cw, height: 6.4 * cw).opacity(0.95)
            }
            .padding(.horizontal, 4 * cw)
            .frame(width: w).offset(y: 7.4 * ch - 3.2 * cw)
            // right rail
            VStack(spacing: 3.6 * cw) {
                ZStack(alignment: .bottom) {
                    Circle().fill(Color(hex: 0xFF6F96)).overlay(Circle().stroke(Color.white, lineWidth: 0.5 * cw))
                        .overlay(Text(String(handle.first ?? "L").uppercased()).font(BTFonts.ui(5 * cw, weight: 700)))
                        .frame(width: 11.5 * cw, height: 11.5 * cw)
                    Circle().fill(Color(hex: 0xFE2C55)).frame(width: 5 * cw, height: 5 * cw)
                        .overlay(Text("+").font(BTFonts.ui(4 * cw, weight: 700)))
                        .offset(y: 2.6 * cw)
                }
                .padding(.bottom, 2.4 * cw)
                ForEach(Array(Self.icons.enumerated()), id: \.offset) { i, d in
                    VStack(spacing: 0.8 * cw) {
                        SVGShape(d).fill(Color.white, style: FillStyle(eoFill: true)).frame(width: 8.2 * cw, height: 8.2 * cw)
                        Text(Self.counts[i]).font(BTFonts.ui(3.1 * cw, weight: 600)).lineLimit(1).fixedSize()
                    }
                }
                Circle()
                    .fill(RadialGradient(stops: [.init(color: Color(hex: 0x444444), location: 0), .init(color: Color(hex: 0x444444), location: 0.22), .init(color: Color(hex: 0x111111), location: 0.24), .init(color: Color(hex: 0x111111), location: 0.6), .init(color: Color(hex: 0x333333), location: 0.62)], center: .center, startRadius: 0, endRadius: 3.4 * cw))
                    .overlay(Circle().stroke(Color(hex: 0x222222), lineWidth: 1.6 * cw))
                    .frame(width: 10 * cw, height: 10 * cw)
                    .padding(.top, 1 * cw)
            }
            .frame(width: 13 * cw)
            .frame(width: w, height: h, alignment: .bottomTrailing)
            .padding(.trailing, 2.2 * cw).padding(.bottom, 3 * ch + bottomInset)
            .frame(width: w, height: h, alignment: .bottomTrailing)
            // bottom info: product, handle, caption, sound
            VStack(alignment: .leading, spacing: 1.4 * cw) {
                if !btn.isEmpty {
                    HStack(spacing: 1.6 * cw) {
                        SVGShape("M3 4h2.4l2.2 10.2a1.5 1.5 0 0 0 1.5 1.2h8.3a1.5 1.5 0 0 0 1.4-1.1L20.5 8H6.3 M11 19.5a1.5 1.5 0 1 1-3 0a1.5 1.5 0 1 1 3 0z M18.5 19.5a1.5 1.5 0 1 1-3 0a1.5 1.5 0 1 1 3 0z").fill(Color.white)
                            .padding(0.8 * cw).frame(width: 5 * cw, height: 5 * cw)
                            .background(RoundedRectangle(cornerRadius: 1 * cw).fill(Color(hex: 0xFF6B2C)))
                        Text(btn).font(BTFonts.ui(3.6 * cw, weight: 600)).lineLimit(1)
                    }
                    .padding(.leading, 1.2 * cw).padding(.trailing, 3 * cw).padding(.vertical, 1.1 * cw)
                    .background(RoundedRectangle(cornerRadius: 1.2 * cw).fill(Color(white: 0.16).opacity(0.62)))
                    .padding(.bottom, 1 * cw)
                }
                (Text(handle).font(BTFonts.ui(3.9 * cw, weight: 600))
                 + Text(" · " + Self.postDate).font(BTFonts.ui(3.6 * cw)).foregroundColor(.white.opacity(0.6)))
                Text(cap).font(BTFonts.ui(3.6 * cw, weight: 400)).lineSpacing(0.25 * 3.6 * cw).lineLimit(2)
                HStack(spacing: 1.4 * cw) {
                    SVGShape("M9 18.5V6l11-2.5v12 M9 18.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0z M20 15.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0z M9 6l11-2.5v3L9 9z").fill(Color.white)
                        .frame(width: 3.6 * cw, height: 3.6 * cw)
                    Text("original sound - \(handle)").font(BTFonts.ui(3.4 * cw, weight: 400)).lineLimit(1)
                }
            }
            .padding(.leading, 3.4 * cw).padding(.trailing, 20 * cw).padding(.bottom, 2.6 * ch + bottomInset)
            .frame(width: w, height: h, alignment: .bottomLeading)
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
        .allowsHitTesting(false)
    }

    /// What TikTok shows under each rail icon on a new post.
    static let counts = ["0", "Add 1st", "0", "Share"]
    /// Today, the way TikTok writes it (12-13).
    static var postDate: String { let c = Calendar.current.dateComponents([.month, .day], from: Date()); return "\(c.month ?? 1)-\(c.day ?? 1)" }

    static let icons = [
        "M12 21s-7.5-4.6-9.6-9.2C.9 8.4 3 4.5 6.8 4.5c2.2 0 3.6 1.2 5.2 3 1.6-1.8 3-3 5.2-3 3.8 0 5.9 3.9 4.4 7.3C19.5 16.4 12 21 12 21z",
        "M12 3C6.5 3 2.5 6.6 2.5 11c0 2.4 1.2 4.5 3.1 6l-.8 3.6 4.1-2.1c1 .3 2 .4 3.1.4 5.5 0 9.5-3.6 9.5-8S17.5 3 12 3z M9.3 11a1.3 1.3 0 1 1-2.6 0a1.3 1.3 0 1 1 2.6 0z M13.3 11a1.3 1.3 0 1 1-2.6 0a1.3 1.3 0 1 1 2.6 0z M17.3 11a1.3 1.3 0 1 1-2.6 0a1.3 1.3 0 1 1 2.6 0z",
        "M6 2.5h12a1.5 1.5 0 0 1 1.5 1.5v17.5L12 17l-7.5 4.5V4A1.5 1.5 0 0 1 6 2.5z",
        "M13.5 4.5v4C6.5 9.5 3.5 14 3 20c2.2-3.3 5.4-4.8 10.5-4.8v4.3L21.5 12z",
    ]

    /// Caption + campaign hashtags + the product's tags, without repeats (artifact: fullCaption).
    static func fullCaption(_ p: BTProject, _ prod: BTProduct?) -> String {
        let cap = p.review.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        func tags(_ s: String) -> [String] { s.split(whereSeparator: { $0 == " " || $0 == "," || $0.isNewline }).map { $0.hasPrefix("#") ? String($0) : "#" + $0 }.filter { $0.count > 1 } }
        var have = Set(cap.split(separator: " ").filter { $0.hasPrefix("#") }.map { $0.lowercased() })
        var add: [String] = []
        for t in tags(p.review.hashtags) + tags(prod.flatMap { Library.shared.settings.brandTags[$0.brand] } ?? "") + tags(prod?.tags ?? "") where !have.contains(t.lowercased()) { have.insert(t.lowercased()); add.append(t) }
        let out = (cap + (add.isEmpty ? "" : (cap.isEmpty ? "" : " ") + add.joined(separator: " "))).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? "Your caption shows here" : out
    }
}

/// A 24×24 SVG path (the artifact's icons), scaled to fit. Supports M L H V C S Z (and arcs as lines).
struct SVGShape: Shape {
    let d: String
    init(_ d: String) { self.d = d }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s, oy = rect.midY - 12 * s
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + CGFloat(x) * s, y: oy + CGFloat(y) * s) }
        // tokenize
        var toks: [String] = []
        var cur = ""
        for ch in d {
            if ch.isLetter && ch != "e" { if !cur.isEmpty { toks.append(cur) }; toks.append(String(ch)); cur = "" }
            else if ch == " " || ch == "," { if !cur.isEmpty { toks.append(cur) }; cur = "" }
            else if ch == "-" { if !cur.isEmpty && cur.last != "e" { toks.append(cur); cur = "-" } else { cur.append(ch) } }
            else if ch == "." && cur.contains(".") { toks.append(cur); cur = "." }
            else { cur.append(ch) }
        }
        if !cur.isEmpty { toks.append(cur) }
        var i = 0, cmd = "M"
        var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0, lcx = 0.0, lcy = 0.0
        func num() -> Double { defer { i += 1 }; return Double(toks[i]) ?? 0 }
        while i < toks.count {
            if let c = toks[i].first, c.isLetter { cmd = String(c); i += 1; if cmd == "z" || cmd == "Z" { p.closeSubpath(); x = sx; y = sy; continue } }
            let rel = cmd == cmd.lowercased()
            switch cmd.uppercased() {
            case "M":
                let nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0)
                x = nx; y = ny; sx = x; sy = y; p.move(to: pt(x, y)); cmd = rel ? "l" : "L"
            case "L": x = num() + (rel ? x : 0); y = num() + (rel ? y : 0); p.addLine(to: pt(x, y))
            case "H": x = num() + (rel ? x : 0); p.addLine(to: pt(x, y))
            case "V": y = num() + (rel ? y : 0); p.addLine(to: pt(x, y))
            case "C":
                let x1 = num() + (rel ? x : 0), y1 = num() + (rel ? y : 0), x2 = num() + (rel ? x : 0), y2 = num() + (rel ? y : 0)
                let nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0)
                p.addCurve(to: pt(nx, ny), control1: pt(x1, y1), control2: pt(x2, y2)); lcx = x2; lcy = y2; x = nx; y = ny
                continue
            case "S":
                let x1 = 2 * x - lcx, y1 = 2 * y - lcy
                let x2 = num() + (rel ? x : 0), y2 = num() + (rel ? y : 0), nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0)
                p.addCurve(to: pt(nx, ny), control1: pt(x1, y1), control2: pt(x2, y2)); lcx = x2; lcy = y2; x = nx; y = ny
                continue
            case "A":
                let rx = num(); _ = num(); _ = num(); let large = num(), sweep = num()
                let nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0)
                p.addArc(from: (x, y), to: (nx, ny), r: rx, large: large != 0, sweep: sweep != 0, pt: pt)
                x = nx; y = ny
            default: i += 1
            }
            lcx = x; lcy = y
        }
        return p
    }
}

private extension Path {
    /// SVG elliptical arc (circular case), converted to center form.
    mutating func addArc(from a: (Double, Double), to b: (Double, Double), r: Double, large: Bool, sweep: Bool, pt: (Double, Double) -> CGPoint) {
        let dx = (b.0 - a.0) / 2, dy = (b.1 - a.1) / 2
        let d2 = dx * dx + dy * dy
        guard d2 > 0 else { return }
        let rr = max(r, sqrt(d2))
        let h = sqrt(max(0, rr * rr - d2)) * (large == sweep ? -1 : 1)
        let len = sqrt(d2)
        let cx = (a.0 + b.0) / 2 - h * dy / len, cy = (a.1 + b.1) / 2 + h * dx / len
        let a0 = atan2(a.1 - cy, a.0 - cx), a1 = atan2(b.1 - cy, b.0 - cx)
        var steps = a1 - a0
        if sweep && steps < 0 { steps += 2 * .pi }
        if !sweep && steps > 0 { steps -= 2 * .pi }
        let n = max(4, Int(abs(steps) / 0.2))
        for k in 1...n {
            let t = a0 + steps * Double(k) / Double(n)
            addLine(to: pt(cx + rr * cos(t), cy + rr * sin(t)))
        }
    }
}

/// A picture from a file on disk (both platforms).
struct LocalImage: View {
    let url: URL
    var body: some View {
        #if os(macOS)
        if let img = NSImage(contentsOf: url) { Image(nsImage: img).resizable().scaledToFit() } else { Color.clear }
        #else
        if let img = UIImage(contentsOfFile: url.path) { Image(uiImage: img).resizable().scaledToFit() } else { Color.clear }
        #endif
    }
}
