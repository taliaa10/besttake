#if os(iOS)
import SwiftUI


// Colors and sizes copied from the FirstTake web app's stylesheet.
enum FT {
    // BestTake's colours (BT), so Record matches the rest of the app
    static let pink = Color(hex: 0xFF6F96)
    static let onPink = Color(hex: 0x111114)
    static let bg = Color(hex: 0x111114)
    static let sheet = Color(hex: 0x15151A)
    static let card = Color(hex: 0x1C1C21)
    static let border = Color(hex: 0x26262D)
    static let ink = Color(hex: 0xECECF1)
    static let dim = Color(hex: 0x9C9CA8)
    static let chip = Color.white.opacity(0.1)
    static let recordRed = Color(hex: 0xE53950)
}

/// The web app's pill button (.sbtn): 38 tall, 14pt bold.
struct PillButtonStyle: ButtonStyle {
    var filled = true
    var size: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BT.font(size, .semibold))
            .foregroundStyle(filled ? FT.onPink : FT.ink)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 9).fill(filled ? FT.pink : BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(filled ? Color.clear : BT.border2))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct CircleIconButton: View {
    let systemName: String
    var size: CGFloat = 44
    var tint: Color = FT.ink
    var background: Color = BT.surface
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(background))
                .overlay(Circle().stroke(BT.border2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// On / Off segmented control (.seg).
struct Seg<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let on = option.0 == selection
                Text(option.1)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? Color(hex: 0x111111) : FT.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(on ? Color.white : Color.clear))
                    .contentShape(Capsule())
                    .onTapGesture { selection = option.0 }
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }
}

/// Right-side camera rail button (.rb): 40pt circle, 10pt label.
struct RailButton: View {
    let icon: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.black.opacity(0.45)))
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .shadow(color: .black.opacity(0.6), radius: 1.5, y: 1)
            }
            .frame(width: 58)
            .foregroundStyle(active ? FT.pink : Color.white)
        }
        .buttonStyle(.plain)
    }
}

/// Photo mode shutter: a white ring with a white button, like the iPhone Camera.
struct ShutterButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.white, lineWidth: 4).frame(width: 78, height: 78)
                Circle().fill(Color.white).frame(width: 64, height: 64)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Take photo")
    }
}

struct RecordButton: View {
    let recording: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.white, lineWidth: 4).frame(width: 80, height: 80)
                RoundedRectangle(cornerRadius: recording ? 7 : 31)
                    .fill(FT.recordRed)
                    .frame(width: recording ? 28 : 62, height: recording ? 28 : 62)
            }
            .animation(.easeInOut(duration: 0.2), value: recording)
        }
        .buttonStyle(.plain)
    }
}

/// Toast-style message (white pill), like the web app.
struct BannerOverlay: ViewModifier {
    @EnvironmentObject var store: AppStore

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let message = store.banner {
                    Text(message)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x111111))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                        .padding(.top, 8)
                        .padding(.horizontal, 24)
                        .transition(.opacity)
                        .onTapGesture { store.banner = nil }
                        .task(id: message) {
                            try? await Task.sleep(nanoseconds: 3_500_000_000)
                            if store.banner == message { store.banner = nil }
                        }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: store.banner)
    }
}

extension View {
    func bannerOverlay() -> some View { modifier(BannerOverlay()) }

    /// The web app's card (.hcard / .item): card fill, 1pt line border.
    func ftCard(radius: CGFloat = 18, highlighted: Bool = false) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius).fill(FT.card))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(highlighted ? FT.pink : FT.border, lineWidth: 1))
    }
}

/// When this copy of the app was built in Xcode, e.g. "Dec 10, 2:47 AM".
/// Changes every time you press ▶, so you can tell the newest version is on your phone.
let appBuildStamp: String = {
    guard let url = Bundle.main.executableURL,
          let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
        return "unknown"
    }
    return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
}()

func formatDuration(_ seconds: Double) -> String {
    let t = max(0, Int(seconds.rounded(.down)))
    return String(format: "%02d:%02d", t / 60, t % 60)
}

#endif
