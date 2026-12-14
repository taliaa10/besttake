import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Controls drawn exactly like the artifact's form controls (style.css), so the native
// panels look the same: checkbox, select, slider, pill tabs, collapsible section header.

/// input[type=checkbox] with accent-color: 16×16, rounded 3, pink fill + white check when on.
struct BTCheck: View {
    let label: String
    @Binding var isOn: Bool
    var small = false
    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: small ? 6 : 9) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(isOn ? BT.accent : Color(hex: 0x3B3B45))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(isOn ? BT.accent : Color(hex: 0x5A5A66), lineWidth: 1))
                    .overlay { if isOn { Image(systemName: "checkmark").font(.system(size: small ? 9 : 10, weight: .heavy)).foregroundStyle(.white) } }
                    .frame(width: small ? 14 : 16, height: small ? 14 : 16)
                Text(label).font(BT.font(small ? 12 : 13)).foregroundStyle(BT.text)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// <select>: dark box, 1px border, value text, ▾ on the right. Opens a menu of options.
struct BTSelect<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var height: CGFloat = 34
    var warn = false
    var placeholder: String?
    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                Button { selection = o.0 } label: { if o.0 == selection { Label(o.1, systemImage: "checkmark") } else { Text(o.1) } }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.0 == selection }?.1 ?? placeholder ?? "")
                    .font(BT.font(height >= 38 ? 14 : 13))
                    .foregroundStyle(options.contains { $0.0 == selection } ? BT.text : BT.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("▾").font(BT.font(10)).foregroundStyle(BT.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x16161B)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(warn ? BT.amber.opacity(0.75) : BT.border2, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

/// .slider: label left, value right (muted), pink range input under it.
struct BTSliderRow: View {
    let label: String
    let value: String
    @Binding var v: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(label).font(BT.font(13)); Spacer(); Text(value).font(BT.font(13)).foregroundStyle(BT.muted) }
            BTRange(v: $v, range: range, step: step)
        }
    }
}

/// input[type=range] with accent-color: pink filled track to the knob, grey after, pink knob.
struct BTRange: View {
    @Binding var v: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var body: some View {
        GeometryReader { g in
            let span = range.upperBound - range.lowerBound
            let f = span > 0 ? CGFloat((min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / span) : 0
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: 0x5A5A66)).frame(height: 4).overlay(Capsule().stroke(Color(hex: 0x2A2A33), lineWidth: 0.5))
                Capsule().fill(BT.accent).frame(width: max(4, f * w), height: 4)
                Circle().fill(BT.accent).frame(width: 16, height: 16).offset(x: f * (w - 16))
            }
            .frame(height: 18)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                var x = Double(min(max(0, d.location.x - 8), w - 16) / max(1, w - 16)) * span + range.lowerBound
                if let step { x = (x / step).rounded() * step }
                v = min(max(x, range.lowerBound), range.upperBound)
            })
        }
        .frame(height: 18)
    }
}

/// <details><summary class="eyebrow">: chevron + EYEBROW + state text, toggles open.
struct BTCollapse<Content: View>: View {
    let title: String
    var state: String? = nil
    var stateColor: Color = BT.dim
    @State var open = true
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(BT.muted)
                        .rotationEffect(.degrees(open ? 0 : -90))
                    Eyebrow(title)
                    if let state { Text(state).font(BT.font(12, .medium)).foregroundStyle(stateColor) }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content() }
        }
    }
}

/// .sndtabs: pill buttons, the active one filled pink.
struct BTPillTabs: View {
    let tabs: [String]
    @Binding var selected: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { i, t in
                Button(t) { selected = i }
                    .buttonStyle(.plain)
                    .font(BT.font(11.5, selected == i ? .semibold : .regular))
                    .foregroundStyle(selected == i ? BT.onAccent : BT.text)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(selected == i ? BT.accent : Color.clear))
                    .overlay(Capsule().stroke(selected == i ? BT.accent : BT.border2, lineWidth: 1))
            }
        }
    }
}

/// A color well like <input type="color">: a small swatch that opens the system color picker.
struct BTColorWell: View {
    let label: String
    @Binding var hex: String
    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(BT.font(13))
            ColorPicker("", selection: Binding(get: { Color(hexString: hex) }, set: { hex = $0.hexString }), supportsOpacity: false)
                .labelsHidden().frame(width: 34, height: 22)
        }
    }
}

/// A number box (Fade in / Fade out).
struct BTNumberField: View {
    @Binding var value: Double
    var body: some View {
        TextField("", value: $value, format: .number.precision(.fractionLength(0...2)))
            .textFieldStyle(.plain).font(BT.font(13))
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x16161B)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(BT.border2))
    }
}

extension Color {
    /// "#RRGGBB" for this color (sRGB).
    var hexString: String {
        #if os(macOS)
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        let (r, g, b) = (c.redComponent, c.greenComponent, c.blueComponent)
        #else
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}
