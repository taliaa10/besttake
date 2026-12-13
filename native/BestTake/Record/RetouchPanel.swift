#if os(iOS)
import SwiftUI

/// Presets on top, "Before" (hold to compare) + the active slider, then the 7 dials.
/// Sizes match the web app's retouch panel. The camera stays visible above it.
struct RetouchPanel: View {
    @EnvironmentObject var store: AppStore
    @Binding var selectedKey: RetouchKey
    @Binding var beforeHeld: Bool
    var close: () -> Void

    private let shade = Color(red: 10 / 255, green: 7 / 255, blue: 9 / 255)

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(RetouchPreset.allCases) { preset in
                            let on = store.preset == preset
                            Text(preset.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(on ? FT.onPink : FT.ink)
                                .padding(.horizontal, 16)
                                .frame(height: 36)
                                .background(Capsule().fill(on ? FT.pink : Color.black.opacity(0.35)))
                                .overlay(Capsule().strokeBorder(on ? FT.pink : FT.border, lineWidth: 1))
                                .onTapGesture { store.preset = preset }
                        }
                    }
                }
                Button(action: close) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(FT.onPink)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(FT.pink))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                Text("Before")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(FT.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(Capsule().fill(beforeHeld ? FT.pink.opacity(0.5) : FT.chip))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in if !beforeHeld { beforeHeld = true } }
                            .onEnded { _ in beforeHeld = false }
                    )
                Text(selectedKey.long)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(FT.ink)
                    .lineLimit(1)
                    .frame(width: 84, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { store.activeRetouch[selectedKey] },
                        set: { store.setRetouch(selectedKey, $0.rounded()) }
                    ),
                    in: 0...100
                )
                .tint(FT.pink)
                Text("\(Int(store.activeRetouch[selectedKey]))")
                    .font(.system(size: 16, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(FT.ink)
                    .frame(width: 28, alignment: .trailing)
            }

            HStack(spacing: 0) {
                ForEach(RetouchKey.allCases) { key in
                    let on = key == selectedKey
                    VStack(spacing: 4) {
                        Text("\(Int(store.activeRetouch[key]))")
                            .font(.system(size: 14, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(on ? FT.onPink : Color.white)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(on ? FT.pink : Color.black.opacity(0.45)))
                        Text(key.short)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(on ? FT.pink : Color.white)
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.7), radius: 1.5, y: 1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedKey = key }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 40)
        .padding(.bottom, 10)
        .background(
            LinearGradient(stops: [
                .init(color: shade.opacity(0), location: 0),
                .init(color: shade.opacity(0.7), location: 0.28),
                .init(color: shade.opacity(0.7), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
        )
    }
}

#endif
