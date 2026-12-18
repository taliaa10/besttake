import SwiftUI

#if os(iOS)
import UIKit

/// iPhone look: Light (frosted glass over a pastel wash), Dark (dark glass over a pink/blue/purple glow) or System.
enum BTAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { self == .system ? "System" : self == .light ? "Light" : "Dark" }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
    static let key = "btAppearance"
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    /// On iPhone, the app's grays flip for light mode: dark surfaces turn into white frosted glass,
    /// dark lines into soft plum lines, and light text grays into dark text. Real colors (pink, green…) stay.
    init(hex: UInt32, opacity: Double = 1) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255, g = CGFloat((hex >> 8) & 0xFF) / 255, b = CGFloat(hex & 0xFF) / 255
        let dark = UIColor(red: r, green: g, blue: b, alpha: opacity)
        let neutral = max(r, g, b) - min(r, g, b) < 0.1
        guard neutral else { self.init(uiColor: dark); return }
        let L = (r + g + b) / 3, op = CGFloat(opacity)
        let light: UIColor
        if L < 0.13 { light = UIColor(white: 1, alpha: 0.86 * op) }                                       // surfaces
        else if L < 0.30 { light = UIColor(red: 0.18, green: 0.10, blue: 0.22, alpha: (0.07 + (L - 0.13) * 0.6) * op) } // lines, chips
        else {
            let l = L < 0.55 ? 0.95 - L * 0.9 : 1.05 - L                                                  // text grays
            light = UIColor(red: min(1, l + 0.02), green: max(0, l - 0.02), blue: min(1, l + 0.04), alpha: op)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }

    /// One color for dark mode, one for light mode.
    static func bt(_ dark: UIColor, _ light: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }
}

/// BestTake's colors (CSS px = pt, 1:1). iPhone: Liquid Glass (dark = mockup B, light = mockup C).
enum BT {
    private static let plum = UIColor(red: 0.18, green: 0.10, blue: 0.22, alpha: 1)
    static let accent = Color.bt(UIColor(hex: 0xFF6F96), UIColor(hex: 0xE5487D))
    static let onAccent = Color.bt(UIColor(hex: 0x111114), .white)
    /// Screens are see-through so the glow behind the app shows (BTBackdrop).
    static let bg = Color.clear
    static let panel = Color.bt(UIColor(white: 1, alpha: 0.04), UIColor(white: 1, alpha: 0.45))
    static let surface = Color.bt(UIColor(white: 1, alpha: 0.07), UIColor(white: 1, alpha: 0.6))
    static let surface2 = Color.bt(UIColor(white: 1, alpha: 0.12), plum.withAlphaComponent(0.07))
    static let border = Color.bt(UIColor(white: 1, alpha: 0.11), plum.withAlphaComponent(0.09))
    static let border2 = Color.bt(UIColor(white: 1, alpha: 0.17), plum.withAlphaComponent(0.14))
    static let text = Color.bt(UIColor(hex: 0xECECF1), UIColor(hex: 0x1B1720))
    static let muted = Color.bt(UIColor(hex: 0x9C9CA8), UIColor(hex: 0x6B6272))
    static let dim = Color.bt(UIColor(hex: 0x6E6E7A), UIColor(hex: 0x8E8696))
    static let blue = Color.bt(UIColor(hex: 0x4C8DFF), UIColor(hex: 0x2F6BE0))
    static let green = Color.bt(UIColor(hex: 0x3DDC84), UIColor(hex: 0x14955A))
    static let amber = Color.bt(UIColor(hex: 0xFFC27A), UIColor(hex: 0xB86A00))
    static let danger = Color.bt(UIColor(hex: 0xFF8C8C), UIColor(hex: 0xD23B3B))
    static let tabsBg = surface
    static let tabsBorder = border
    static let tabOn = surface2
    static let dropBg = surface
    static let dropBorder = border2
    static let chipBg = surface2
    /// Solid background for sheets and pop-ups (glass would show what's under them).
    static let sheet = Color.bt(UIColor(hex: 0x17171B), UIColor(hex: 0xFBF8FB))
    /// The cards inside an iPhone form (Contacts style): a bit darker than the sheet in dark, white in light.
    static let formCard = Color.bt(UIColor(white: 0, alpha: 0.28), UIColor(white: 1, alpha: 0.85))

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

#else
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
    static let sheet = Color(hex: 0x17171B)
    static let formCard = Color(hex: 0x1C1C21)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}
#endif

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

/// Follows the Appearance setting (iPhone: System / Light / Dark). The Mac stays dark.
struct BTSchemeModifier: ViewModifier {
    #if os(iOS)
    @AppStorage(BTAppearance.key) private var appearance = BTAppearance.system.rawValue
    func body(content: Content) -> some View {
        content.preferredColorScheme((BTAppearance(rawValue: appearance) ?? .system).scheme)
    }
    #else
    func body(content: Content) -> some View { content.preferredColorScheme(.dark) }
    #endif
}

extension View {
    func btScheme() -> some View { modifier(BTSchemeModifier()) }
}

/// What sits behind every iPhone screen so the glass has something to show.
/// Dark: a pink, blue and purple glow on near-black (mockup B). Light: a blush, sky and lilac wash (mockup C).
struct BTBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        #if os(iOS)
        let light = scheme == .light
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                (light ? Color(red: 0.965, green: 0.949, blue: 0.973) : Color(red: 0.055, green: 0.055, blue: 0.071))
                glow(light ? Color(red: 1, green: 0.59, blue: 0.73).opacity(0.55) : Color(red: 1, green: 0.44, blue: 0.59).opacity(0.38),
                     at: CGPoint(x: w * 0.15, y: h * 0.08), r: w * 0.85)
                glow(light ? Color(red: 0.63, green: 0.75, blue: 1).opacity(0.55) : Color(red: 0.30, green: 0.55, blue: 1).opacity(0.32),
                     at: CGPoint(x: w * 0.95, y: h * 0.38), r: w * 0.8)
                glow(light ? Color(red: 0.82, green: 0.71, blue: 1).opacity(0.55) : Color(red: 0.66, green: 0.55, blue: 1).opacity(0.30),
                     at: CGPoint(x: w * 0.3, y: h * 0.95), r: w * 0.9)
            }
        }
        .ignoresSafeArea()
        #else
        BT.bg.ignoresSafeArea()
        #endif
    }
    private func glow(_ c: Color, at p: CGPoint, r: CGFloat) -> some View {
        RadialGradient(colors: [c, c.opacity(0)], center: .center, startRadius: 0, endRadius: r)
            .frame(width: r * 2, height: r * 2)
            .position(p)
    }
}

/// A round Liquid Glass button background (iOS 26 glass; older systems get a frosted circle).
struct BTGlassCircle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle())
        } else {
            content.background(Circle().fill(.ultraThinMaterial)).contentShape(Circle())
        }
        #else
        content.background(Circle().fill(BT.surface)).overlay(Circle().stroke(BT.border2)).contentShape(Circle())
        #endif
    }
}

/// The iPhone header floats over the screen with nothing behind it: content scrolls up underneath,
/// fading under a soft edge blur (iOS 26 safeAreaBar), like Photos and Phone.
struct TopGlassBar<Bar: View>: ViewModifier {
    @ViewBuilder var bar: () -> Bar
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            content.safeAreaBar(edge: .top, spacing: 0) { bar() }
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) { bar() }
        }
        #else
        content.safeAreaInset(edge: .top, spacing: 0) { bar() }
        #endif
    }
}

extension View {
    func btGlassCircle() -> some View { modifier(BTGlassCircle()) }
}

// MARK: iPhone form pieces (Contacts / Settings style)

/// A rounded group of rows, like the cards in the iPhone Contacts editor.
struct BTFormGroup<C: View>: View {
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BT.formCard))
    }
}

/// The thin line between rows inside a group.
struct BTFormDivider: View {
    var body: some View { Rectangle().fill(BT.border).frame(height: 0.5) }
}

/// Small grey help text under a group, plus an amber note when something's missing.
struct BTFormNote: View {
    let text: String?
    let warn: String?
    init(_ text: String?, warn: String?) { self.text = text; self.warn = warn }
    var body: some View {
        if text != nil || warn != nil {
            VStack(alignment: .leading, spacing: 3) {
                if let warn { Text("⚠ " + warn).foregroundStyle(BT.amber) }
                if let text { Text(text).foregroundStyle(BT.muted) }
            }
            .font(BT.font(12.5))
            .padding(.horizontal, 16).padding(.bottom, 10)
        } else {
            Color.clear.frame(height: 6)
        }
    }
}

extension View {
    /// One iPhone form row: 17pt text, 52 tall.
    func btFormRow() -> some View {
        self.textFieldStyle(.plain).font(BT.font(17)).foregroundStyle(BT.text).frame(minHeight: 52)
    }
}

/// A soft pink capsule button for actions inside a form ("Write from transcript", "From Trakr").
struct BTPillButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BT.font(14, .semibold)).foregroundStyle(BT.accent).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 34)
            .background(Capsule().fill(BT.accent.opacity(0.14)))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

/// Picks the pill look or the normal button look.
struct BTAnyButtonStyle: ButtonStyle {
    var pill = false
    var small = false
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if pill { BTPillButton().makeBody(configuration: configuration) }
        else { BTButtonStyle(small: small).makeBody(configuration: configuration) }
    }
}
