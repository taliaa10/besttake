import SwiftUI
import CoreText

/// TikTok Sans (TikTok Inc., SIL Open Font License), the same font the artifact draws text with:
/// Medium (500) for text on the video and captions, tracking -1%, line height 1.16.
enum BTFonts {
    static let medium = "TikTokSans-Medium"
    static let bold = "TikTokSans-Bold"
    static let regular = "TikTokSans-Regular"
    static let semibold = "TikTokSans-SemiBold"

    /// Registers the bundled fonts for this app (both platforms). Call once at launch.
    static func register() {
        for name in [medium, bold, regular, semibold] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    /// The text-on-video font at a given size.
    static func video(_ size: CGFloat, bold: Bool = false) -> Font { .custom(bold ? self.bold : medium, fixedSize: size) }

    /// CSS font-weight → the nearest bundled weight (500 or 700).
    static func video(_ size: CGFloat, weight: Int) -> Font { .custom(weight >= 600 ? bold : medium, fixedSize: size) }

    /// TikTok's own screen (names, captions, counts): Regular 400 · Medium 500 · SemiBold 600 · Bold 700.
    static func ui(_ size: CGFloat, weight: Int = 400) -> Font {
        .custom(weight >= 700 ? bold : weight >= 600 ? semibold : weight >= 500 ? medium : regular, fixedSize: size)
    }

    static func ctFont(_ size: CGFloat) -> CTFont { CTFontCreateWithName(medium as CFString, size, nil) }
}

/// Text drawn the TikTok way: TikTok Sans Medium, tight tracking; `outline` = black outline like captions.
struct TikTokText: View {
    let text: String
    let size: CGFloat
    var color: Color = .white
    var outline = false

    var body: some View {
        let base = Text(text).font(BTFonts.video(size)).tracking(-0.01 * size).lineSpacing(size * 0.16 - size * 0.2)
            .multilineTextAlignment(.center)
        ZStack {
            if outline {
                let r = size * 0.08
                ForEach(0..<8, id: \.self) { k in
                    let a = Double(k) * .pi / 4
                    base.foregroundStyle(Color.black).offset(x: r * CGFloat(cos(a)), y: r * CGFloat(sin(a)))
                }
            }
            base.foregroundStyle(color)
        }
    }
}
