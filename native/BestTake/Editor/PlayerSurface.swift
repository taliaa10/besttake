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

    var body: some View {
        GeometryReader { geo in
            let h = min(geo.size.height, geo.size.width * 16 / 9) * zoom
            let w = h * 9 / 16
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black)
                PlayerSurface(player: m.player)
                ForEach(m.p.texts.filter { m.time >= $0.start && m.time <= $0.end }) { t in
                    Text(t.text)
                        .font(.system(size: 17 * t.size * w / 390, weight: .bold))
                        .foregroundStyle(Color(hexString: t.textColor))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6 * w / 390).padding(.vertical, 2 * w / 390)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color(hexString: t.boxColor)))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(m.selectedText == t.id ? BT.accent : .clear, lineWidth: 2))
                        .frame(maxWidth: w * 0.8)
                        .position(x: w * t.x, y: h * t.y)
                        .onTapGesture { m.selectedText = t.id; m.selectedSeg = nil }
                        .gesture(DragGesture().onEnded { g in
                            m.updateText(t.id) { $0.x = min(0.95, max(0.05, t.x + g.translation.width / w)); $0.y = min(0.95, max(0.05, t.y + g.translation.height / h)) }
                        })
                }
                if tiktokView { TikTokViewOverlay(m: m, w: w) }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Preview-only TikTok For You layout, so nothing important hides under TikTok's buttons (artifact: ttview.js).
struct TikTokViewOverlay: View {
    @ObservedObject var m: EditorModel
    let w: CGFloat
    var body: some View {
        let u = w / 390
        let product = Library.shared.product(for: m.p)
        ZStack {
            VStack {
                HStack(spacing: 18 * u) {
                    Text("Following").opacity(0.7); Text("For You").bold()
                }
                .font(.system(size: 15 * u)).padding(.top, 44 * u)
                Spacer()
            }
            HStack {
                Spacer()
                VStack(spacing: 22 * u) {
                    Circle().fill(.white.opacity(0.85)).frame(width: 44 * u, height: 44 * u)
                    ForEach(["heart.fill", "ellipsis.bubble.fill", "bookmark.fill", "arrowshape.turn.up.right.fill"], id: \.self) {
                        Image(systemName: $0).font(.system(size: 26 * u))
                    }
                }
                .padding(.trailing, 10 * u).padding(.top, 140 * u)
            }
            VStack(alignment: .leading, spacing: 6 * u) {
                Spacer()
                if let product {
                    HStack(spacing: 4 * u) {
                        Image(systemName: "cart.fill")
                        Text(m.p.review.linkName.isEmpty ? (product.linkName.isEmpty ? product.name : product.linkName) : m.p.review.linkName).lineLimit(1)
                    }
                    .font(.system(size: 12 * u, weight: .semibold))
                    .padding(.horizontal, 8 * u).padding(.vertical, 5 * u)
                    .background(RoundedRectangle(cornerRadius: 4 * u).fill(Color.black.opacity(0.45)))
                }
                Text("@ms.lia_love").font(.system(size: 15 * u, weight: .bold))
                Text(m.p.review.caption.isEmpty ? "Your caption shows here" : m.p.review.caption).font(.system(size: 13 * u)).lineLimit(2)
            }
            .padding(.leading, 12 * u).padding(.trailing, 80 * u).padding(.bottom, 60 * u)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 2)
        .allowsHitTesting(false)
    }
}
