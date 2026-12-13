#if os(iOS)
import SwiftUI
import QuartzCore

/// Scroll position and play / pause for the teleprompter.
/// Pausing the prompter never stops a recording.
final class PrompterModel: NSObject, ObservableObject {
    @Published var offset: CGFloat = 0
    @Published var isPlaying = false
    var speed: Double = 1.2
    var fontSize: Double = 34
    var contentHeight: CGFloat = 0

    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    var maxOffset: CGFloat { max(0, contentHeight - 40) }

    func play() {
        guard !isPlaying else { return }
        if offset >= maxOffset - 1 { offset = 0 }
        isPlaying = true
        lastTimestamp = 0
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    func pause() {
        isPlaying = false
        link?.invalidate()
        link = nil
    }

    func toggle() { isPlaying ? pause() : play() }

    func restart() { offset = 0 }

    @objc private func step(_ l: CADisplayLink) {
        if lastTimestamp == 0 {
            lastTimestamp = l.timestamp
            return
        }
        let dt = l.timestamp - lastTimestamp
        lastTimestamp = l.timestamp
        // 1.0x ≈ a comfortable talking pace (about 150 words a minute at default size).
        offset += CGFloat(dt * speed * fontSize * 0.7)
        if offset >= maxOffset {
            offset = maxOffset
            pause()
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// The dark card at the top of the camera screen, right under the front lens.
/// Sizes match the web app: 30% of the screen tall, 20pt corners, reading line at 30%.
struct PrompterCard: View {
    @ObservedObject var prompter: PrompterModel
    @EnvironmentObject var store: AppStore
    let script: Script?
    var height: CGFloat
    @State private var dragStart: CGFloat?

    private let barHeight: CGFloat = 48
    private let cardColor = Color(red: 10 / 255, green: 7 / 255, blue: 9 / 255)

    var body: some View {
        let textArea = max(80, height - barHeight)
        let readLine = height * 0.30
        let fontSize = store.settings.prompterFontSize

        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Text(script?.body ?? "Tap Scripts to paste or pick a script.")
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(.white)
                    .lineSpacing(fontSize * 0.15)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .background(
                        GeometryReader { g in
                            Color.clear.preference(key: ContentHeightKey.self, value: g.size.height)
                        }
                    )
                    .offset(y: readLine - fontSize * 0.6 - prompter.offset)

                // Fades at the top and bottom, like the web app.
                LinearGradient(stops: [
                    .init(color: cardColor.opacity(0.95), location: 0),
                    .init(color: cardColor.opacity(0), location: 0.22),
                    .init(color: cardColor.opacity(0), location: 0.62),
                    .init(color: cardColor.opacity(0.95), location: 0.88)
                ], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)

                Circle()
                    .fill(FT.pink)
                    .frame(width: 6, height: 6)
                    .offset(x: 6, y: readLine - 3)
            }
            .frame(height: textArea, alignment: .top)
            .frame(maxWidth: .infinity)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { v in
                        if dragStart == nil { dragStart = prompter.offset }
                        let next = (dragStart ?? 0) - v.translation.height
                        prompter.offset = min(max(0, next), prompter.maxOffset)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .onPreferenceChange(ContentHeightKey.self) { prompter.contentHeight = $0 }

            controls
                .frame(height: barHeight)
                .background(cardColor.opacity(0.96))
        }
        .background(cardColor.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button { prompter.toggle() } label: {
                Image(systemName: prompter.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(FT.onPink)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(FT.pink))
            }
            Button { prompter.restart() } label: {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            Text(script?.title ?? "No script")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FT.dim)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 2) {
                Button { adjustSpeed(-0.1) } label: {
                    Text("−").font(.system(size: 17, weight: .semibold)).frame(width: 34, height: 32)
                }
                Text(String(format: "%.1fx", store.settings.prompterSpeed))
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .frame(minWidth: 36)
                Button { adjustSpeed(0.1) } label: {
                    Text("+").font(.system(size: 17, weight: .semibold)).frame(width: 34, height: 32)
                }
            }
            .foregroundStyle(.white)
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.1)))

            HStack(spacing: 2) {
                Button { adjustSize(-3) } label: {
                    Text("A").font(.system(size: 13, weight: .semibold)).frame(width: 34, height: 32)
                }
                Button { adjustSize(3) } label: {
                    Text("A").font(.system(size: 19, weight: .semibold)).frame(width: 34, height: 32)
                }
            }
            .foregroundStyle(.white)
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
    }

    private func adjustSpeed(_ delta: Double) {
        let next = ((store.settings.prompterSpeed + delta) * 10).rounded() / 10
        store.settings.prompterSpeed = min(3.0, max(0.3, next))
    }

    private func adjustSize(_ delta: Double) {
        store.settings.prompterFontSize = min(56, max(20, store.settings.prompterFontSize + delta))
    }
}

#endif
