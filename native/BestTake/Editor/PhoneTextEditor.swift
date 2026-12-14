#if os(iOS)
import SwiftUI

/// Text editing like TikTok's: black screen, the video on top with your text in a dashed box,
/// a text bar with the keyboard, and a row of tools under it (size · color · style · align · rotate).
/// Tap a tool to swap the keyboard for its options; tap the text bar to get the keyboard back.
struct PhoneTextEditor: View {
    @ObservedObject var m: EditorModel
    let id: UUID
    let close: () -> Void

    enum Tool: String, CaseIterable { case size, color, style, align, rotate }
    @State private var tool: Tool?
    @FocusState private var typing: Bool
    @State private var draft = ""

    static let palette: [String] = ["#FFFFFF", "#000000", "#FE2C55", "#FF8A00", "#FFD400", "#2ED573", "#25F4EE",
                                    "#3B82F6", "#8B5CF6", "#FF4FD8", "#8D6E63", "#9E9E9E"]

    private var t: BTTextOverlay? { m.p.texts.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            // top: delete · Done
            HStack {
                Button { m.deleteText(id); close() } label: {
                    Image(systemName: "trash").font(.system(size: 18)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(.white).accessibilityLabel("Delete text")
                Spacer()
                Button { finish() } label: {
                    Text("Done").font(BT.font(16, .semibold)).foregroundStyle(BT.onAccent)
                        .padding(.horizontal, 18).frame(height: 36).background(Capsule().fill(BT.accent))
                }
            }
            .padding(.horizontal, 12)

            // the video with the text on it (only this text gets the dashed box)
            PreviewStage(m: m, tiktokView: false)
                .allowsHitTesting(false)
                .overlay { dashed }
                .padding(.vertical, 8)
                .frame(maxHeight: .infinity)

            // text bar + keyboard toggle
            HStack(spacing: 10) {
                TextField("Enter text", text: $draft, axis: .vertical)
                    .font(.system(size: 17))
                    .lineLimit(1...4)
                    .focused($typing)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x2C2C2E)))
                    .onChange(of: draft) { m.updateText(id) { $0.text = draft } }
                    .onTapGesture { tool = nil; typing = true }
                Button { if typing { typing = false; tool = tool ?? .style } else { tool = nil; typing = true } } label: {
                    Image(systemName: typing ? "keyboard.chevron.compact.down" : "keyboard").font(.system(size: 20))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(.white).accessibilityLabel(typing ? "Hide keyboard" : "Show keyboard")
            }
            .padding(.horizontal, 14).padding(.top, 8)

            // tools
            HStack {
                toolButton(.size) { Image(systemName: "textformat.size").font(.system(size: 22, weight: .semibold)) }
                toolButton(.color) {
                    Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                        .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
                        .overlay(Circle().fill(Color(hexString: t?.textColor ?? "#FFFFFF")).padding(8))
                        .frame(width: 30, height: 30)
                }
                toolButton(.style, tap: cycleStyle) { Image(systemName: "a.square").font(.system(size: 24)) }
                toolButton(.align, tap: cycleAlign) {
                    Image(systemName: t?.align == "left" ? "text.alignleft" : t?.align == "right" ? "text.alignright" : "text.aligncenter").font(.system(size: 22))
                }
                toolButton(.rotate) { Image(systemName: "rotate.right").font(.system(size: 22)) }
            }
            .padding(.horizontal, 10).padding(.vertical, 10)

            if !typing, let tool { panel(tool).frame(height: 190).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: 0.2), value: tool)
        .animation(.easeOut(duration: 0.2), value: typing)
        .onAppear {
            draft = t?.text ?? ""
            if draft == "Tap the orange cart" && (t?.start ?? 0) >= 0 { /* new text: start fresh like TikTok */ }
            if let t, !(m.time >= t.start && m.time <= t.end) { m.seek(t.start + 0.01) }
            m.selectedText = id
            typing = true
        }
    }

    /// Only the text being edited gets TikTok's dashed outline.
    private var dashed: some View {
        GeometryReader { geo in
            if let t {
                let h = min(geo.size.height, geo.size.width * 16 / 9), w = h * 9 / 16
                let r = TextDraw.bounds(TextDraw.item(t), W: w, H: h)
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .frame(width: r.width + 16, height: r.height + 12)
                    .rotationEffect(.degrees(t.rotation))
                    .position(x: (geo.size.width - w) / 2 + r.midX, y: (geo.size.height - h) / 2 + r.midY)
            }
        }
        .allowsHitTesting(false)
    }

    private func toolButton<L: View>(_ which: Tool, tap: (() -> Void)? = nil, @ViewBuilder _ label: () -> L) -> some View {
        Button {
            typing = false
            if let tap { tap() }
            tool = which
        } label: {
            label().frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                .foregroundStyle(tool == which && !typing ? BT.accent : .white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(which.rawValue.capitalized)
    }

    @ViewBuilder private func panel(_ tool: Tool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch tool {
            case .size:
                Text("Size").font(BT.font(13, .semibold)).foregroundStyle(BT.muted)
                HStack(spacing: 14) {
                    Image(systemName: "textformat.size.smaller").foregroundStyle(BT.muted)
                    BTRange(v: Binding(get: { t?.px ?? 64 }, set: { v in m.updateText(id) { $0.size = v.rounded() } }), range: 16...240, step: 1)
                    Image(systemName: "textformat.size.larger").foregroundStyle(BT.muted)
                }
                Text("\(Int(t?.px ?? 64)) px").font(BT.font(13)).foregroundStyle(BT.muted)
            case .color:
                Text("Text color").font(BT.font(13, .semibold)).foregroundStyle(BT.muted)
                swatches(selected: t?.textColor ?? "#FFFFFF") { c in m.updateText(id) { $0.textColor = c } }
                if t?.style == "box" || t?.style == "soft" {
                    Text("Box color").font(BT.font(13, .semibold)).foregroundStyle(BT.muted)
                    swatches(selected: t?.boxColor ?? "#FFFFFF") { c in m.updateText(id) { $0.boxColor = c } }
                }
            case .style:
                Text("Style").font(BT.font(13, .semibold)).foregroundStyle(BT.muted)
                HStack(spacing: 10) {
                    ForEach(BTTextOverlay.presets, id: \.style) { p in
                        Button { apply(p) } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(LinearGradient(colors: [Color(hex: 0x6B5A8E), Color(hex: 0x3D3550)], startPoint: .top, endPoint: .bottom))
                                    .overlay(StyleChips.sample(p, size: 17))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(t?.style == p.style ? BT.accent : Color.clear, lineWidth: 2))
                                    .frame(height: 52)
                                Text(p.name).font(BT.font(11)).foregroundStyle(t?.style == p.style ? BT.accent : BT.muted).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .align:
                Text("Alignment").font(BT.font(13, .semibold)).foregroundStyle(BT.muted)
                HStack(spacing: 10) {
                    ForEach([("left", "text.alignleft", "Left"), ("center", "text.aligncenter", "Center"), ("right", "text.alignright", "Right")], id: \.0) { a, icon, name in
                        Button { m.updateText(id) { $0.align = a } } label: {
                            VStack(spacing: 6) { Image(systemName: icon).font(.system(size: 20)); Text(name).font(BT.font(12)) }
                                .frame(maxWidth: .infinity).frame(height: 64)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x2C2C2E)))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder((t?.align ?? "center") == a ? BT.accent : Color.clear, lineWidth: 2))
                                .foregroundStyle((t?.align ?? "center") == a ? BT.accent : .white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .rotate:
                RotationRow(value: t?.rotation ?? 0) { v in m.updateText(id) { $0.rotation = v } }
                Text("Drag the text on the video to move it. Drag its ends on the timeline to change when it shows.").font(BT.font(12)).foregroundStyle(BT.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18).padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18).fill(Color(hex: 0x1C1C1E)).ignoresSafeArea(edges: .bottom))
    }

    private func swatches(selected: String, _ pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Self.palette, id: \.self) { c in
                    Button { pick(c) } label: {
                        Circle().fill(Color(hexString: c))
                            .overlay(Circle().stroke(Color.white.opacity(c == "#000000" ? 0.5 : 0), lineWidth: 1))
                            .padding(4)
                            .overlay(Circle().stroke(selected.uppercased() == c ? Color.white : Color.clear, lineWidth: 2.5))
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Color \(c)")
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func apply(_ p: BTTextOverlay.Preset) {
        m.updateText(id) { $0.style = p.style; $0.textColor = p.color; if let bg = p.bg { $0.boxColor = bg } }
    }

    /// Tapping the A-box tool steps through the looks, like TikTok.
    private func cycleStyle() {
        let ps = BTTextOverlay.presets
        let i = ps.firstIndex { $0.style == t?.style } ?? 0
        if tool == .style { apply(ps[(i + 1) % ps.count]) }
    }

    private func cycleAlign() {
        let order = ["center", "left", "right"]
        let i = order.firstIndex(of: t?.align ?? "center") ?? 0
        if tool == .align { m.updateText(id) { $0.align = order[(i + 1) % order.count] } }
    }

    private func finish() {
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { m.deleteText(id) }
        m.selectNone()
        close()
    }
}
#endif
