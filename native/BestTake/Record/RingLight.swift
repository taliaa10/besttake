#if os(iOS)
import SwiftUI
import UIKit

/// Ring light (like Snapchat / Instagram's front flash): a glowing band all around the screen edge
/// that lights your face while you film. It's only on the screen, never in the video.
/// Brightness = how thick and strong the ring is (the phone's screen goes to full brightness while it's on).
/// Tone = warm (candle) ↔ white ↔ cool (daylight).
final class RingLightModel: ObservableObject {
    @AppStorage("ringLightOn") var on = false { willSet { objectWillChange.send() } }
    @AppStorage("ringLightLevel") var level = 0.8 { willSet { objectWillChange.send() } }   // 0…1
    @AppStorage("ringLightTone") var tone = 0.5 { willSet { objectWillChange.send() } }     // 0 warm … 1 cool

    private var savedBrightness: CGFloat?

    /// The ring's color for the current tone.
    var color: Color {
        let warm = (r: 1.0, g: 0.76, b: 0.50), white = (r: 1.0, g: 1.0, b: 1.0), cool = (r: 0.76, g: 0.87, b: 1.0)
        let t = tone
        let a = t < 0.5 ? warm : white, b = t < 0.5 ? white : cool
        let k = t < 0.5 ? t / 0.5 : (t - 0.5) / 0.5
        return Color(red: a.r + (b.r - a.r) * k, green: a.g + (b.g - a.g) * k, blue: a.b + (b.b - a.b) * k)
    }

    /// Full screen brightness while the ring is on; back to what it was when it's off or you leave.
    func applyScreen(active: Bool) {
        if active && on {
            if savedBrightness == nil { savedBrightness = UIScreen.main.brightness }
            UIScreen.main.brightness = 1
        } else if let b = savedBrightness {
            UIScreen.main.brightness = b
            savedBrightness = nil
        }
    }
}

/// The ring light look from TikTok / Snapchat: the whole screen turns into a soft light panel and the
/// camera shows through a big rounded window in the middle whose edges fade softly into the light.
/// Brightness makes the light border wider and stronger.
struct RingLightOverlay: View {
    @ObservedObject var ring: RingLightModel
    var body: some View {
        if ring.on {
            GeometryReader { g in
                let safe = Self.safeInsets
                let W = g.size.width, H = g.size.height
                let side = 14 + ring.level * 26                 // light border on the sides: 14…40 pt
                let feather = 22 + ring.level * 34              // how soft the window's edge is
                let top = safe.top + 18 + ring.level * 26        // below the Dynamic Island
                let bottom = safe.bottom + 26 + ring.level * 30
                let hole = CGRect(x: side, y: top, width: W - side * 2, height: H - top - bottom)
                ring.color
                    .opacity(0.88 + ring.level * 0.12)
                    .mask {
                        ZStack {
                            Rectangle()
                            RoundedRectangle(cornerRadius: 64, style: .continuous)
                                .frame(width: hole.width, height: hole.height)
                                .position(x: hole.midX, y: hole.midY)
                                .blur(radius: feather)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                    }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private static var safeInsets: UIEdgeInsets {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets) ?? .zero
    }
}

/// Brightness and tone sliders that pop up above the record button.
struct RingLightPanel: View {
    @ObservedObject var ring: RingLightModel
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ring light").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(ring.on ? "Turn off" : "Turn on") { withAnimation(.easeOut(duration: 0.2)) { ring.on.toggle() } }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(FT.pink)
                Button { done() } label: {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain).accessibilityLabel("Done")
            }
            row(icon: "sun.min", iconEnd: "sun.max.fill", label: "Brightness") {
                Slider(value: $ring.level, in: 0...1).tint(.white)
            }
            row(icon: "flame", iconEnd: "snowflake", label: "Tone") {
                Slider(value: $ring.tone, in: 0...1)
                    .tint(.clear)
                    .background(
                        Capsule().fill(LinearGradient(colors: [Color(red: 1, green: 0.76, blue: 0.5), .white, Color(red: 0.76, green: 0.87, blue: 1)],
                                                      startPoint: .leading, endPoint: .trailing))
                            .frame(height: 5)
                    )
            }
            HStack(spacing: 8) {
                preset("Warm", 0.12); preset("Natural", 0.5); preset("Cool", 0.88)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black.opacity(0.62)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.14)))
    }

    private func row<C: View>(icon: String, iconEnd: String, label: String, @ViewBuilder _ slider: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12, weight: .semibold)).opacity(0.75)
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14)).opacity(0.8)
                slider()
                Image(systemName: iconEnd).font(.system(size: 14)).opacity(0.8)
            }
        }
    }

    private func preset(_ name: String, _ t: Double) -> some View {
        let on = abs(ring.tone - t) < 0.08
        return Button { withAnimation { ring.tone = t; ring.on = true } } label: {
            Text(name).font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(on ? Color.white.opacity(0.28) : Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}
#endif
