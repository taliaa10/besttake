import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// BestTake's colors and sizes, copied from the artifact's style.css (CSS px = pt, 1:1).
enum BT {
    static let accent = Color(hex: 0xFF6F96)
    static let onAccent = Color(hex: 0x111114)
    static let bg = Color(hex: 0x111114)
    static let panel = Color(hex: 0x15151A)
    static let surface = Color(hex: 0x1C1C21)
    static let surface2 = Color(hex: 0x2B2B33)
    static let border = Color(hex: 0x26262D)
    static let border2 = Color(hex: 0x34343C)
    static let text = Color(hex: 0xECECF1)
    static let muted = Color(hex: 0x9C9CA8)
    static let dim = Color(hex: 0x6E6E7A)
    static let blue = Color(hex: 0x4C8DFF)
    static let green = Color(hex: 0x3DDC84)
    static let amber = Color(hex: 0xFFC27A)
    static let danger = Color(hex: 0xFF8C8C)
    static let tabsBg = Color(hex: 0x1B1B21)
    static let tabsBorder = Color(hex: 0x2A2A33)
    static let tabOn = Color(hex: 0x2B2B35)
    static let dropBg = Color(hex: 0x16161B)
    static let dropBorder = Color(hex: 0x3A3A44)
    static let chipBg = Color(hex: 0x25252B)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

/// .btn: 34 tall, 13pt medium, radius 8, 1px border2. `.primary` = pink.
struct BTButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, danger }
    var kind: Kind = .normal
    var small = false
    var full = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BT.font(small ? 12 : 13, kind == .primary ? .semibold : .medium))
            .foregroundStyle(kind == .primary ? BT.onAccent : (kind == .danger ? BT.danger : BT.text))
            .lineLimit(1)
            .padding(.horizontal, small ? 10 : 13)
            .frame(height: small ? 28 : 34)
            .frame(maxWidth: full ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 8).fill(kind == .primary ? BT.accent : BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(kind == .primary ? BT.accent : (kind == .danger ? Color(hex: 0x5A2C33) : BT.border2), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

/// .tbtn2: the small icon buttons in the timeline toolbar (30×28, radius 7).
struct BTIconButton: View {
    let systemName: String
    let help: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(on ? BT.accent : BT.text)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// .eyebrow: 11pt semibold, letter-spaced, muted.
struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(BT.font(11, .semibold))
            .tracking(0.9)
            .foregroundStyle(BT.muted)
    }
}

/// A text field / select box: 34 tall, radius 8, surface + border2.
struct BTField: ViewModifier {
    var warn = false
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(BT.font(13))
            .foregroundStyle(BT.text)
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(warn ? BT.amber.opacity(0.7) : BT.border2, lineWidth: 1))
    }
}

extension View {
    func btField(warn: Bool = false) -> some View { modifier(BTField(warn: warn)) }
}

/// The app's logo: pink rounded square with scissors (same as the artifact).
struct BTLogo: View {
    var size: CGFloat = 28
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29)
            .fill(BT.accent)
            .frame(width: size, height: size)
            .overlay(Image(systemName: "scissors").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(BT.onAccent))
    }
}

/// .count chip next to section titles.
struct CountChip: View {
    enum Tone { case plain, pink, green, amber }
    let n: Int
    var tone: Tone = .plain
    var body: some View {
        let (bg, fg): (Color, Color) = {
            switch tone {
            case .plain: return (BT.surface2, Color(hex: 0xC9C9D3))
            case .pink: return (Color(hex: 0x3A1A26), Color(hex: 0xFF9DB7))
            case .green: return (Color(hex: 0x12352A), Color(hex: 0x7FE0B5))
            case .amber: return (Color(hex: 0x3A2A12), BT.amber)
            }
        }()
        Text("\(n)").font(BT.font(12, .semibold)).foregroundStyle(fg)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(bg))
    }
}

func btTime(_ s: Double, tenths: Bool = false) -> String {
    let s = max(0, s.isFinite ? s : 0)
    let m = Int(s) / 60
    let r = s - Double(m * 60)
    return tenths ? String(format: "%d:%04.1f", m, r) : String(format: "%d:%02d", m, Int(r))
}

/// A small toast at the bottom, like the artifact's toast().
final class Toast: ObservableObject {
    static let shared = Toast()
    @Published var text: String?
    private var work: DispatchWorkItem?
    func show(_ t: String) {
        DispatchQueue.main.async {
            self.text = t
            self.work?.cancel()
            let w = DispatchWorkItem { self.text = nil }
            self.work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: w)
        }
    }
}

struct ToastOverlay: ViewModifier {
    @ObservedObject var toast = Toast.shared
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let t = toast.text {
                Text(t).font(BT.font(13, .medium)).foregroundStyle(BT.text)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(BT.border2))
                    .padding(.bottom, 40)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: toast.text)
    }
}

extension View {
    func btToasts() -> some View { modifier(ToastOverlay()) }
}

#if os(iOS)
let isPhone = true
#else
let isPhone = false
#endif

#if os(iOS)
import AVFoundation
/// iPhone audio: play video sound like a video app, even with the ring/silent switch on silent.
/// (By default iOS treats an app's sound as "ambient", muted by the switch; the camera also leaves it in recording mode.)
enum BTAudio {
    static func playback() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback, options: [])
        try? s.setActive(true)
    }
}
#endif
