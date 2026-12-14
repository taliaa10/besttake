import SwiftUI
import UniformTypeIdentifiers

/// POST DETAILS (artifact: detailsForm): product, button name, caption, sound, campaign hashtags, mute all.
struct DetailsPanel: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    @State private var findProduct = ""

    var body: some View {
        let product = library.product(for: m.p)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Eyebrow("Post details")
                Text(m.p.review.approved ? "Approved" : (product != nil ? "Ready" : "Needs product"))
                    .font(BT.font(12, .medium)).foregroundStyle(m.p.review.approved ? Color(hex: 0x7FE0B5) : (product != nil ? BT.muted : BT.amber))
            }
            field("Product") {
                Menu {
                    let used = library.settings.productUse
                    let sorted = library.settings.products.sorted { (used[$0.key] ?? 0) > (used[$1.key] ?? 0) }
                    if sorted.isEmpty { Text("No products yet: add them in Products & settings") }
                    ForEach(sorted) { p in
                        Button("\(p.name) (\(p.brand))") {
                            m.editDetails {
                                $0.productKey = p.key
                                if $0.linkName.isEmpty { $0.linkName = p.linkName }
                                if $0.hashtags.isEmpty { $0.hashtags = p.tags }
                            }
                            library.noteProductUse(p.key)
                            m.objectWillChange.send()
                        }
                    }
                } label: {
                    HStack {
                        Text(product?.name ?? (library.settings.products.isEmpty ? "No products yet" : "Pick a product…"))
                            .foregroundStyle(product == nil ? BT.muted : BT.text)
                        Spacer()
                        if let product { Text(product.brand).foregroundStyle(BT.muted) }
                        Text("▾").foregroundStyle(BT.muted)
                    }
                    .font(BT.font(14))
                    .padding(.horizontal, 10).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(product == nil ? BT.amber.opacity(0.7) : BT.border2))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                if let product {
                    Text("ID \(product.id.isEmpty ? "missing" : product.id)\(product.shop.isEmpty ? "" : " · " + product.shop) · exports to \(product.brand)/Approved")
                        .font(BT.font(12)).foregroundStyle(BT.muted)
                } else { warn("No product picked") }
            }
            field("Button name", count: "\(m.p.review.linkName.count) / 30") {
                HStack(spacing: 8) {
                    TextField("Type button text or pick one", text: binding(\.linkName, max: 30)).btField(warn: m.p.review.linkName.isEmpty)
                    Menu("From Trakr") {
                        let vault = trakrLines.filter { $0.count <= 30 }
                        if !vault.isEmpty { Section("Trakr copy") { ForEach(vault, id: \.self) { n in Button(n) { setLink(n) } } } }
                        Section("Button names") { ForEach(library.settings.linkNames, id: \.self) { n in Button(n) { setLink(n) } } }
                    }
                    .menuStyle(.button).buttonStyle(BTButtonStyle()).fixedSize()
                }
                if m.p.review.linkName.isEmpty { warn("No button name") }
            }
            field("Caption") {
                TextField("Leave blank and one gets written from what you said", text: binding(\.caption), axis: .vertical)
                    .lineLimit(3...6).btField(warn: m.p.review.caption.isEmpty)
                    .padding(.vertical, 2)
                HStack(spacing: 8) {
                    Button("Write from transcript") { writeCaption() }.buttonStyle(BTButtonStyle(small: true)).disabled(m.p.words.isEmpty)
                    Menu("From Trakr") {
                        if trakrLines.isEmpty { Text("Paste your Trakr copy in the Copy tab first") }
                        ForEach(trakrLines, id: \.self) { n in Button(String(n.prefix(60))) { m.editDetails { $0.caption = n }; m.objectWillChange.send() } }
                    }
                    .menuStyle(.button).buttonStyle(BTButtonStyle(small: true)).fixedSize()
                }
                if m.p.review.caption.isEmpty { warn("No caption yet · type one or pick From Trakr") }
            }
            field("Sound to add in TikTok") {
                TextField("e.g. Dance For You x Kiss it Better · bry", text: binding(\.soundNote)).btField(warn: m.p.review.soundNote.isEmpty)
                Text("In TikTok: tap Add sound → Favorites → this one, before you post.").font(BT.font(12)).foregroundStyle(BT.muted)
                if m.p.review.soundNote.isEmpty { warn("No sound picked") }
            }
            field("Campaign hashtags") {
                TextField("#campaigntag #another", text: binding(\.hashtags)).btField()
            }
            Button(m.p.review.muteAll ? "Unmute clip sound" : "Mute all clip sound") {
                m.edit { $0.review.muteAll.toggle() }
            }
            .buttonStyle(BTButtonStyle())
        }
    }

    private var trakrLines: [String] {
        library.settings.copyVault.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 1 }
    }

    private func setLink(_ n: String) { m.editDetails { $0.linkName = String(n.prefix(30)) }; m.objectWillChange.send() }

    /// A caption from the first thing you say (artifact: Write from transcript, without Claude).
    private func writeCaption() {
        let spoken = m.p.words.filter { !$0.auto && m.outTime($0.mid) != nil }.map(\.w)
        guard !spoken.isEmpty else { return }
        var line = spoken.prefix(18).joined(separator: " ")
        if let dot = line.firstIndex(where: { ".!?".contains($0) }) { line = String(line[...dot]) }
        let tags = library.product(for: m.p)?.tags ?? ""
        m.editDetails { $0.caption = line.prefix(1).lowercased() + line.dropFirst() + (tags.isEmpty ? "" : " " + tags) }
        m.objectWillChange.send()
    }

    private func binding(_ kp: WritableKeyPath<BTReview, String>, max: Int = 5000) -> Binding<String> {
        Binding(get: { m.p.review[keyPath: kp] }, set: { v in m.editDetails { $0[keyPath: kp] = String(v.prefix(max)) } })
    }

    private func warn(_ t: String) -> some View {
        Label(t, systemImage: "exclamationmark.triangle.fill").font(BT.font(12, .medium)).foregroundStyle(BT.amber)
    }

    private func field<C: View>(_ label: String, count: String? = nil, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Eyebrow(label); Spacer(); if let count { Text(count).font(BT.font(12)).foregroundStyle(BT.muted) } }
            c()
        }
    }
}

/// TEXT & IMAGES (deskui.js textSec) + the selected text's settings.
struct TextPanel: View {
    @ObservedObject var m: EditorModel
    @State private var pickingImage = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Text & images")
            Button { m.addText() } label: { Label("Add text", systemImage: "textformat") }.buttonStyle(BTButtonStyle(full: true))
            Button { pickingImage = true } label: { Label("Add image", systemImage: "photo") }
                .buttonStyle(BTButtonStyle(full: true))
            Text("Click a text on the video or timeline to change its style, size and colors.")
                .font(BT.font(12)).foregroundStyle(BT.muted)
            if m.selectedText != nil { TextInspector(m: m) }
            if m.selectedImage != nil { ImageInspector(m: m) }
        }
        .fileImporter(isPresented: $pickingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
            if case .success(let urls) = r, let u = urls.first { m.addImage(u) }
        }
    }
}

struct TextInspector: View {
    @ObservedObject var m: EditorModel
    private let textColors = ["#111114", "#FFFFFF", "#FF6F96", "#FFC27A"]
    private let boxColors = ["#FFFFFF", "#111114", "#FF6F96", "#00000000"]

    var body: some View {
        if let id = m.selectedText, let t = m.p.texts.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Text", text: Binding(get: { t.text }, set: { v in m.updateText(id) { $0.text = v } }), axis: .vertical)
                    .lineLimit(1...4).btField()
                HStack(spacing: 6) {
                    Text("Size").font(BT.font(12)).foregroundStyle(BT.muted).frame(width: 44, alignment: .leading)
                    ForEach([("Small", 0.8), ("Medium", 1.0), ("Large", 1.3)], id: \.0) { n, v in
                        Button(n) { m.updateText(id) { $0.size = v } }.buttonStyle(BTButtonStyle(kind: t.size == v ? .primary : .normal, small: true))
                    }
                }
                swatches("Text", textColors, t.textColor) { c in m.updateText(id) { $0.textColor = c } }
                swatches("Box", boxColors, t.boxColor) { c in m.updateText(id) { $0.boxColor = c } }
                RotationRow(value: t.rotation) { v in m.updateText(id) { $0.rotation = v } }
                HStack {
                    Text("Shows \(btTime(t.start, tenths: true)) – \(btTime(t.end, tenths: true))").font(BT.font(12)).foregroundStyle(BT.muted)
                    Spacer()
                    Button("Delete") { m.deleteText(id) }.buttonStyle(BTButtonStyle(kind: .danger, small: true))
                }
            }
        }
    }

    private func swatches(_ label: String, _ colors: [String], _ current: String, _ pick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label).font(BT.font(12)).foregroundStyle(BT.muted).frame(width: 44, alignment: .leading)
            ForEach(colors, id: \.self) { c in
                Button { pick(c) } label: {
                    RoundedRectangle(cornerRadius: 6).fill(c == "#00000000" ? Color.clear : Color(hexString: c))
                        .frame(width: 26, height: 26)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(current == c ? BT.accent : BT.border2, lineWidth: current == c ? 2 : 1))
                        .overlay { if c == "#00000000" { Image(systemName: "slash.circle").font(.system(size: 12)).foregroundStyle(BT.muted) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label) color \(c)")
            }
        }
    }
}

/// FRAME: Fill 9:16 / Fit (bars).
struct FramePanel: View {
    @ObservedObject var m: EditorModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Frame")
            HStack(spacing: 8) {
                Button("Fill 9:16") { m.setFill(true) }.buttonStyle(BTButtonStyle(kind: m.p.fill ? .primary : .normal, full: true))
                Button("Fit (bars)") { m.setFill(false) }.buttonStyle(BTButtonStyle(kind: m.p.fill ? .normal : .primary, full: true))
            }
            Text("Fill crops to TikTok's full screen. Fit shows the whole picture with bars.").font(BT.font(12)).foregroundStyle(BT.muted)
        }
    }
}

/// Panels that need the AI engine (speech → transcript) or the sound/copy libraries: next update.
struct ComingNextPanel: View {
    let title: String
    let what: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(title)
            Text(what).font(BT.font(13)).foregroundStyle(BT.muted)
            Text("Coming in the next update.").font(BT.font(12, .medium)).foregroundStyle(BT.amber)
        }
    }
}

/// Right panel (Mac) / Clip sheet (iPhone): CLIP buttons + SPEED.
struct ClipInspector: View {
    @ObservedObject var m: EditorModel
    static let speeds: [Double] = [0.5, 0.75, 1, 1.1, 1.2, 1.25, 1.3, 1.4, 1.5, 1.75, 2]

    var body: some View {
        let t = m.target
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Clip")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                Button { m.split() } label: { Label("Split", systemImage: "scissors") }.buttonStyle(BTButtonStyle(small: true, full: true))
                Button { m.toggleCut() } label: { Label("Cut / restore", systemImage: "trash") }.buttonStyle(BTButtonStyle(small: true, full: true))
                Button { m.flip() } label: { Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }.buttonStyle(BTButtonStyle(small: true, full: true))
                Button { m.toggleMute() } label: { Label(t?.muted == true ? "Unmute clip" : "Mute clip", systemImage: t?.muted == true ? "speaker.slash" : "speaker.wave.1") }
                    .buttonStyle(BTButtonStyle(small: true, full: true))
            }
            HStack(spacing: 6) { Eyebrow("Speed"); Text(EditorModel.speedLabel(t?.speed ?? 1)).font(BT.font(11)).foregroundStyle(BT.muted) }
            Text("This clip: \(EditorModel.speedLabel(t?.speed ?? 1))").font(BT.font(12)).foregroundStyle(BT.muted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 4)], spacing: 4) {
                ForEach(Self.speeds, id: \.self) { v in
                    Button(EditorModel.speedLabel(v)) { m.setSpeed(v) }
                        .font(BT.font(11, t?.speed == v ? .semibold : .regular))
                        .foregroundStyle(t?.speed == v ? BT.onAccent : BT.text)
                        .frame(height: 26).frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 6).fill(t?.speed == v ? BT.accent : BT.chipBg))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(t?.speed == v ? BT.accent : BT.border2))
                        .buttonStyle(.plain)
                }
            }
            HStack { Text("Custom").font(BT.font(13)); Spacer(); Text(String(format: "%.2fx", t?.speed ?? 1)).font(BT.font(13)).foregroundStyle(BT.muted) }
            Slider(value: Binding(get: { t?.speed ?? 1 }, set: { m.setSpeed(($0 * 20).rounded() / 20) }), in: 0.5...2).tint(BT.accent)
            Button("Apply this speed to all clips") { m.applySpeedToAll() }.buttonStyle(BTButtonStyle(full: true))
            Text("Your voice keeps its normal pitch at any speed.").font(BT.font(12)).foregroundStyle(BT.muted)
            if m.selectedSeg == nil {
                Text("Click a clip, text, picture or sound to edit it here. Speed and clip tools below work on the clip under the playhead.")
                    .font(BT.font(12)).foregroundStyle(BT.muted)
            }
        }
    }
}
