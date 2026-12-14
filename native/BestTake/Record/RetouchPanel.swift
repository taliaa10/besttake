#if os(iOS)
import SwiftUI

/// Beauty panel laid out like TikTok's "Appearance" sheet: a slider floating on the video with its
/// value above the knob, then a dark rounded sheet (title, reset, presets, round icon buttons).
/// Tap anywhere above the sheet to close it. "Before" (hold) shows the camera without retouch.
struct RetouchPanel: View {
    @EnvironmentObject var store: AppStore
    @Binding var selectedKey: RetouchKey
    @Binding var beforeHeld: Bool
    var close: () -> Void

    private let sheetBG = Color(hex: 0x1E1D20)

    var body: some View {
        ZStack(alignment: .bottom) {
            // tap outside = close
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
                .accessibilityLabel("Close appearance").accessibilityAddTraits(.isButton)

            VStack(spacing: 0) {
                BeautySlider(value: Binding(get: { store.activeRetouch[selectedKey] }, set: { store.setRetouch(selectedKey, $0.rounded()) }))
                    .padding(.horizontal, 22).padding(.bottom, 18)
                sheet
            }
        }
    }

    private var sheet: some View {
        VStack(spacing: 14) {
            // header: Before (hold) · Appearance · reset
            ZStack {
                Text("Appearance").font(BT.font(17, .semibold)).foregroundStyle(.white)
                HStack {
                    Image(systemName: "square.split.2x1")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(beforeHeld ? FT.pink : .white)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { _ in if !beforeHeld { beforeHeld = true } }
                            .onEnded { _ in beforeHeld = false })
                        .accessibilityLabel("Hold to see before")
                    Spacer()
                    Button { store.preset = .natural } label: {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 19, weight: .semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel("Reset to Natural")
                }
            }
            .padding(.horizontal, 10)

            // presets (Off turns retouch off, like TikTok's On toggle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RetouchPreset.allCases) { p in
                        let on = store.preset == p
                        Button { store.preset = p } label: {
                            Text(p.name).font(BT.font(13, .semibold))
                                .foregroundStyle(on ? FT.onPink : .white)
                                .padding(.horizontal, 14).frame(height: 30)
                                .background(Capsule().fill(on ? FT.pink : Color.white.opacity(0.1)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            // round icon buttons
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(RetouchKey.allCases) { key in
                        let on = key == selectedKey
                        let changed = store.activeRetouch[key] > 0
                        Button { selectedKey = key } label: {
                            VStack(spacing: 7) {
                                Image(systemName: key.icon).font(.system(size: 22, weight: .medium))
                                    .foregroundStyle(.white)
                                    .frame(width: 60, height: 60)
                                    .background(Circle().fill(Color.white.opacity(0.12)))
                                    .overlay(Circle().inset(by: -4).stroke(on ? FT.pink : .clear, lineWidth: 2.5))
                                Text(key.short).font(BT.font(12.5, .medium))
                                    .foregroundStyle(on ? FT.pink : .white).lineLimit(1)
                                Circle().fill(on ? FT.pink : .white).frame(width: 5, height: 5).opacity(changed ? 1 : 0)
                            }
                            .frame(width: 70)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(key.long), \(Int(store.activeRetouch[key]))")
                    }
                }
                .padding(.horizontal, 14).padding(.top, 4)
            }
        }
        .padding(.top, 10).padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22).fill(sheetBG)
                .ignoresSafeArea(edges: .bottom)
        )
        .contentShape(Rectangle())
        .onTapGesture {}          // taps on the sheet don't close it
    }
}

/// TikTok's slider: thin track, white knob, the value floating above the knob.
struct BeautySlider: View {
    @Binding var value: Double
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, knob: CGFloat = 26
            let x = CGFloat(value / 100) * (w - knob)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.35)).frame(height: 3)
                Capsule().fill(FT.pink).frame(width: x + knob / 2, height: 3)
                Circle().fill(.white).frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .offset(x: x)
                Text("\(Int(value))").font(BT.font(16, .semibold)).monospacedDigit().foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                    .fixedSize()
                    .frame(width: 60)
                    .offset(x: x + knob / 2 - 30, y: -30)
            }
            .frame(height: knob)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                value = min(100, max(0, Double((v.location.x - knob / 2) / (w - knob)) * 100))
            })
        }
        .frame(height: 60)
        .accessibilityElement()
        .accessibilityValue("\(Int(value))")
        .accessibilityAdjustableAction { d in value = d == .increment ? min(100, value + 5) : max(0, value - 5) }
    }
}

extension RetouchKey {
    var icon: String {
        switch self {
        case .smooth: return "drop"
        case .brighten: return "sun.max"
        case .tone: return "circle.lefthalf.filled"
        case .warmth: return "thermometer.sun"
        case .glow: return "sparkles"
        case .hd: return "camera.aperture"
        case .clean: return "circle.dotted"
        }
    }
}

#endif
