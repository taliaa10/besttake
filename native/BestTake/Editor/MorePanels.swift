import SwiftUI
import UniformTypeIdentifiers

// MARK: - Transcript

/// TRANSCRIPT (artifact: renderTranscript): every stretch of the video as a card. Click to jump there,
/// Cut / Restore, double-click a word to fix it. The line playing now gets a blue bar on the left.
/// The panel's scroll view, so the transcript can keep the line that's playing in view.
private struct PanelScrollKey: EnvironmentKey { static let defaultValue: ScrollViewProxy? = nil }
extension EnvironmentValues {
    var panelScroll: ScrollViewProxy? { get { self[PanelScrollKey.self] } set { self[PanelScrollKey.self] = newValue } }
}

struct TranscriptPanel: View {
    @ObservedObject var m: EditorModel
    @Environment(\.panelScroll) private var scroll
    @State private var editing: Int?
    @State private var draft = ""

    private struct Line: Identifiable { let id: UUID; let seg: BTSegment; let words: [(Int, BTWord)] }

    private var lines: [Line] {
        m.p.segments.filter { $0.source == nil }.map { s in
            Line(id: s.id, seg: s, words: m.p.words.enumerated().filter { $0.element.mid >= s.start && $0.element.mid < s.end }.map { ($0.offset, $0.element) })
        }.filter { !($0.words.isEmpty && $0.seg.keep && $0.seg.duration < 0.3) }
    }

    private func reasonLabel(_ s: BTSegment) -> String {
        if s.keep { return s.reason == "unheard" ? "Keep · words not caught" : (s.reason != nil && s.reason != "keep" ? "Restored" : "Keep") }
        return ["retake": "Retake", "filler": "Filler", "silence": "Dead air", "manual": "Cut by you"][s.reason ?? ""] ?? "Cut"
    }

    var body: some View {
        let now = m.playing ? m.playingSeg : m.target?.id
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Transcript")
            Text("Click a line to jump there. Use the button to cut it or bring it back.").font(BT.font(12)).foregroundStyle(BT.muted)
            if m.p.kind == .textPost && m.p.words.isEmpty {
                Text("Text posts have no transcript.").font(BT.font(12)).foregroundStyle(BT.muted)
            }
            VStack(spacing: 8) {
                ForEach(lines) { line in
                    let cut = !line.seg.keep
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(reasonLabel(line.seg).uppercased()) · \(btTime(line.seg.start, tenths: true))")
                                .font(BT.font(10, .semibold)).tracking(0.6).foregroundStyle(cut ? Color(hex: 0x7C7C88) : BT.accent)
                            if line.words.isEmpty {
                                Text("[\(String(format: "%.1f", line.seg.duration))s \(line.seg.keep ? "no speech" : "silence")]")
                                    .font(BT.font(13)).foregroundStyle(cut ? Color(hex: 0x7C7C88) : BT.text).strikethrough(cut)
                            } else {
                                WrapLayout(spacing: 4) {
                                    ForEach(line.words, id: \.0) { idx, w in
                                        if editing == idx {
                                            TextField("", text: $draft).font(BT.font(13)).frame(width: 90)
                                                .padding(.horizontal, 2)
                                                .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x33333B)))
                                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(BT.accent))
                                                .onSubmit { m.fixWord(at: idx, to: draft); editing = nil }
                                        } else {
                                            Text(w.auto ? "[um]" : w.w).font(BT.font(13)).italic(w.auto)
                                                .foregroundStyle(w.auto || cut ? Color(hex: 0x7C7C88) : BT.text)
                                                .strikethrough(cut)
                                                .help("Double-click to fix this word")
                                                .onTapGesture(count: 2) { if !w.auto { draft = w.w; editing = idx } }
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button(line.seg.keep ? "Cut" : "Restore") { m.selectedSeg = line.id; m.toggleCut() }
                            .buttonStyle(.plain).font(BT.font(11)).foregroundStyle(BT.muted)
                            .padding(.horizontal, 8).frame(height: 24)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(BT.border2))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(cut ? Color.clear : BT.surface))
                    .overlay(alignment: .leading) { if now == line.id { UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8).fill(BT.blue).frame(width: 3) } }
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(m.selectedSeg == line.id ? BT.accent : Color.clear))
                    .id(line.id)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        m.selectNone(); m.selectedSeg = line.id
                        if let t = m.starts()[line.id] { m.seek(t + 0.001) } else { m.setSkipCuts(false) }
                    }
                }
            }
        }
        // while the video plays, keep the line being said in view (artifact: the transcript scrolls along)
        .onChange(of: m.playing ? m.playingSeg : nil) { _, id in
            guard let id, let scroll else { return }
            withAnimation(.easeOut(duration: 0.25)) { scroll.scrollTo(id, anchor: .center) }
        }
    }
}

// MARK: - Captions

/// CAPTIONS (artifact: #capDetails).
struct CaptionsPanel: View {
    @ObservedObject var m: EditorModel

    var body: some View {
        let c = m.p.captions
        BTCollapse(title: "Captions", state: c.enabled ? "On" : "Off", stateColor: c.enabled ? BT.accent : BT.dim) {
            VStack(alignment: .leading, spacing: 14) {
                BTCheck(label: "Show captions", isOn: bind(\.enabled))
                BTSliderRow(label: "Words per caption", value: "\(c.words)", v: Binding(get: { Double(c.words) }, set: { v in m.edit { $0.captions.words = Int(v.rounded()) } }), range: 1...6, step: 1)
                BTSliderRow(label: "Size", value: "\(Int(c.size))", v: bindD(\.size), range: 36...120, step: 1)
                BTSliderRow(label: "Position", value: "\(Int((c.y * 100).rounded()))%", v: bindD(\.y), range: 0.1...0.92, step: 0.01)
                HStack {
                    BTCheck(label: "ALL CAPS", isOn: bind(\.upper))
                    Spacer()
                    BTColorWell(label: "Color", hex: Binding(get: { c.color }, set: { v in m.edit { $0.captions.color = v } }))
                }
                Text(m.p.words.isEmpty ? "Captions come from the transcript. Run the AI cut first." : "Typo in a caption? Double-click the word in the transcript, type, press Enter.")
                    .font(BT.font(12)).foregroundStyle(BT.muted)
            }
        }
    }

    private func bind(_ kp: WritableKeyPath<BTCaptions, Bool>) -> Binding<Bool> {
        Binding(get: { m.p.captions[keyPath: kp] }, set: { v in m.edit { $0.captions[keyPath: kp] = v } })
    }
    private func bindD(_ kp: WritableKeyPath<BTCaptions, Double>) -> Binding<Double> {
        Binding(get: { m.p.captions[keyPath: kp] }, set: { v in m.edit { $0.captions[keyPath: kp] = v } })
    }
}

// MARK: - Quick actions

/// QUICK ACTIONS: punch in · quick zoom · slow push (artifact: .qcard).
struct QuickPanel: View {
    @ObservedObject var m: EditorModel
    @State private var zoomOut = false
    @State private var pushOut = false

    var body: some View {
        let fx = m.target.map { t in m.p.effects.filter { $0.segmentID == t.id } } ?? []
        BTCollapse(title: "Quick actions") {
            VStack(alignment: .leading, spacing: 8) {
                Text(clipLine).font(BT.font(12)).foregroundStyle(BT.muted).lineLimit(1)
                card("Punch in", "Crop in on a spot for the whole clip", kind: .punch, dir: nil, fx: fx)
                card("Quick zoom", "Snap zoom at the playhead", kind: .zoom, dir: $zoomOut, fx: fx)
                card("Slow push", "Gradual zoom in or out across the clip", kind: .push, dir: $pushOut, fx: fx)
            }
        }
    }

    private var clipLine: String {
        guard let t = m.target else { return "Pick a clip" }
        let at = btTime(m.starts()[t.id] ?? 0, tenths: true)
        return "Clip at \(at)" + ((t.text ?? "").isEmpty ? "" : " · \"\(t.text!)\"")
    }

    private func card(_ title: String, _ desc: String, kind: BTEffect.Kind, dir: Binding<Bool>?, fx: [BTEffect]) -> some View {
        let on = fx.first { $0.kind == kind }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title).font(BT.font(13, .semibold))
                if let dir {
                    HStack(spacing: 2) {
                        ForEach([("In", false), ("Out", true)], id: \.0) { n, v in
                            Button(n) { dir.wrappedValue = v }.buttonStyle(.plain).font(BT.font(11, .semibold))
                                .foregroundStyle(dir.wrappedValue == v ? BT.onAccent : BT.text)
                                .padding(.horizontal, 6).frame(height: 20)
                                .background(RoundedRectangle(cornerRadius: 5).fill(dir.wrappedValue == v ? Color(hex: 0xECECF1) : Color.clear))
                        }
                    }
                    .padding(1)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x15151A)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(BT.border2))
                }
                Spacer()
                if on != nil { Button("Reset") { m.resetQuick(kind) }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.muted).underline() }
            }
            Text(desc).font(BT.font(11.5)).foregroundStyle(BT.muted)
            HStack(spacing: 4) {
                ForEach(EditorModel.quickSizes, id: \.0) { n, v in
                    let sel = on.map { abs($0.scale - v) < 0.001 } ?? false
                    Button(n) { m.quick(kind, scale: v, zoomOut: dir?.wrappedValue ?? false) }
                        .buttonStyle(.plain).font(BT.font(12, sel ? .semibold : .regular))
                        .foregroundStyle(sel ? BT.onAccent : BT.text)
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(sel ? BT.accent : Color(hex: 0x25252B)))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(sel ? BT.accent : BT.border2))
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(on != nil ? Color(hex: 0x2A1720) : BT.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on != nil ? BT.accent : BT.border2))
    }
}

// MARK: - Sounds

/// SOUNDS (artifact: sounds.js): search, Import, Favorites · My sounds · Starter pack, numbered rows, drop zone.
struct SoundsPanel: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    @State private var tab = 2
    @State private var q = ""
    @State private var importing = false
    @State private var dropping = false

    private var list: [BTSoundItem] {
        let base: [BTSoundItem]
        switch tab {
        case 0: base = library.settings.favoriteSounds.compactMap { library.soundItem($0) }
        case 1: base = library.settings.sounds
        default: base = Library.starterSounds
        }
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        if t.isEmpty { return base }
        return (Library.starterSounds + library.settings.sounds).filter { $0.name.lowercased().contains(t) }
    }

    var body: some View {
        BTCollapse(title: "Sounds") {
            VStack(alignment: .leading, spacing: 10) {
                if m.selectedSound != nil && isPhone { SoundInspector(m: m) }
                HStack(spacing: 8) {
                    TextField("Search: bruh, riser, ding…", text: $q).btField()
                    Button("Import") { importing = true }.buttonStyle(BTButtonStyle())
                }
                BTPillTabs(tabs: ["Favorites", "My sounds", "Starter pack"], selected: $tab)
                if list.isEmpty {
                    Text(q.isEmpty ? (tab == 0 ? "Star a sound to keep it here." : "Import your own sound effects (mp3, wav, m4a).") : "No sounds match.")
                        .font(BT.font(12)).foregroundStyle(BT.muted)
                }
                VStack(spacing: 6) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, s in row(s, i + 1) }
                }
                Text("Drop MP3, WAV or M4A files here").font(BT.font(12)).foregroundStyle(BT.muted)
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 10).fill(dropping ? BT.accent.opacity(0.08) : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dropping ? BT.accent : Color(hex: 0x3A3A44), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                    .onDrop(of: [.fileURL], isTargeted: $dropping) { items in
                        for it in items {
                            _ = it.loadObject(ofClass: URL.self) { u, _ in if let u { DispatchQueue.main.async { library.importSounds([u]) } } }
                        }
                        return true
                    }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .mp3, .wav, .mpeg4Audio, .aiff], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { library.importSounds(urls) }
        }
    }

    private func row(_ s: BTSoundItem, _ n: Int) -> some View {
        let fav = library.settings.favoriteSounds.contains(s.id)
        let starter = Library.starterSounds.contains { $0.id == s.id }
        return HStack(spacing: 7) {
            Button { m.preview(s) } label: {
                Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(BT.text)
                    .frame(width: 24, height: 24).background(Circle().fill(Color(hex: 0x2B2B33)))
            }
            .buttonStyle(.plain).accessibilityLabel("Preview \(s.name)")
            VStack(alignment: .leading, spacing: 1) {
                Text(s.name).font(BT.font(13)).lineLimit(1)
                Text("\(starter ? "Starter" : "Mine") · \(String(format: "%.1fs", s.duration))").font(BT.font(11.5)).foregroundStyle(BT.muted)
            }
            Spacer(minLength: 4)
            if n <= 9 {
                Text("\(n)").font(BT.font(10)).foregroundStyle(BT.muted).frame(width: 16, height: 16)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(BT.border2))
                    .help("Press \(n) to add it at the playhead")
            }
            Button { toggleFav(s.id) } label: {
                Image(systemName: fav ? "star.fill" : "star").font(.system(size: 11)).foregroundStyle(fav ? BT.amber : BT.dim).frame(width: 22, height: 22)
            }
            .buttonStyle(.plain).accessibilityLabel(fav ? "Remove from favorites" : "Add to favorites")
            Button("Add") { m.addSound(s) }.buttonStyle(BTButtonStyle(small: true)).help("Add at the playhead")
        }
        .padding(.horizontal, 7).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(BT.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(BT.border))
    }

    private func toggleFav(_ id: String) {
        if let i = library.settings.favoriteSounds.firstIndex(of: id) { library.settings.favoriteSounds.remove(at: i) }
        else { library.settings.favoriteSounds.append(id) }
    }
}

/// The selected sound (artifact: .sndinspect): play, name, when, volume, duck, fades, remove.
struct SoundInspector: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    var body: some View {
        if let id = m.selectedSound, let s = m.p.sounds.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Button { if let item = library.soundItem(s.soundID) { m.preview(item) } } label: {
                        Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(BT.text)
                            .frame(width: 24, height: 24).background(Circle().fill(Color(hex: 0x2B2B33)))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Play \(s.name)")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(BT.font(13, .semibold))
                        Text("at \(btTime(s.at, tenths: true)) · \(String(format: "%.1fs", s.duration))").font(BT.font(11)).foregroundStyle(BT.muted)
                    }
                }
                BTSliderRow(label: "Volume", value: "\(Int((s.volume * 100).rounded()))%", v: Binding(get: { s.volume }, set: { v in m.updateSound(id) { $0.volume = v } }), range: 0...1.5, step: 0.05)
                BTCheck(label: "Lower my voice under it", isOn: Binding(get: { s.duck }, set: { v in m.updateSound(id) { $0.duck = v } }))
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Fade in (s)").font(BT.font(11)).foregroundStyle(BT.muted)
                        BTNumberField(value: Binding(get: { s.fadeIn }, set: { v in m.updateSound(id) { $0.fadeIn = max(0, min(5, v)) } }))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Fade out (s)").font(BT.font(11)).foregroundStyle(BT.muted)
                        BTNumberField(value: Binding(get: { s.fadeOut }, set: { v in m.updateSound(id) { $0.fadeOut = max(0, min(5, v)) } }))
                    }
                }
                Button("Remove from video") { m.deleteSound(id) }
                    .buttonStyle(.plain).font(BT.font(11.5)).foregroundStyle(BT.danger)
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x5A2C33)))
                Text("Drag it on the Sounds lane to move it.").font(BT.font(11)).foregroundStyle(BT.muted)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x1F1A12)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: 0x6B4A1C)))
        }
    }
}

/// A picture on the video: size, rotation, delete.
struct ImageInspector: View {
    @ObservedObject var m: EditorModel
    var body: some View {
        if let id = m.selectedImage, let i = m.p.images.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 14) {
                BTSliderRow(label: "Size", value: "\(Int(i.width * 100))%", v: Binding(get: { i.width }, set: { v in m.updateImage(id) { $0.width = v } }), range: 0.05...1)
                RotationRow(value: i.rotation) { v in m.updateImage(id) { $0.rotation = v } }
                Text("Drag it on the video to move it. Drag its ends on the timeline to change timing.").font(BT.font(12)).foregroundStyle(BT.muted)
                Button("Delete") { m.deleteImage(id) }.buttonStyle(BTButtonStyle(kind: .danger, full: true))
            }
        }
    }
}

/// Rotation slider −180…180 with Reset (artifact: rotation row).
struct RotationRow: View {
    let value: Double
    let set: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Rotation").font(BT.font(13)); Spacer()
                Text("\(Int(value))°").font(BT.font(13)).foregroundStyle(BT.muted)
                Button("Reset") { set(0) }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.muted).underline()
            }
            BTRange(v: Binding(get: { value }, set: { set($0.rounded()) }), range: -180...180, step: 1)
        }
    }
}

// MARK: - Copy vault

/// COPY VAULT (artifact: CopyVault): post text + CTAs from Trakr, one click to put them on the video.
struct CopyPanel: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    @State private var q = ""
    @State private var allBrands = false
    @State private var refreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("Copy vault")
                Spacer()
                Button("Refresh from Trakr") { Modals.shared.showTrakr() }.buttonStyle(.plain).font(BT.font(13)).foregroundStyle(BT.accent).underline()
            }
            if let data = library.settings.trakr {
                let brand = library.product(for: m.p)?.brand ?? ""
                TextField("Search post text & CTAs", text: $q).btField()
                if !brand.isEmpty { BTCheck(label: "Show all brands (not just \(brand))", isOn: $allBrands, small: true) }
                let K = data.kinds()
                section("Post text", kind: K.post, key: "post", data: data, brand: brand)
                section("CTAs", kind: K.cta, key: "cta", data: data, brand: brand)
                Text("Add puts it on the video: CTAs go on the clip under the playhead, post text with several blocks fills your texts in order. Select a text first to swap it.")
                    .font(BT.font(12)).foregroundStyle(BT.muted)
            } else {
                Text("Your post text and CTAs from Trakr show up here.").font(BT.font(12)).foregroundStyle(BT.muted)
                Button("Connect Trakr") { Modals.shared.showTrakr() }.buttonStyle(BTButtonStyle(full: true))
            }
        }

    }

    @ViewBuilder private func section(_ title: String, kind: String, key: String, data: BTTrakr, brand: String) -> some View {
        let term = q.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = data.items(kind, brand: allBrands ? "" : brand).filter { term.isEmpty || $0.copyText.lowercased().contains(term) }
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(title.uppercased()).font(BT.font(11, .semibold)).tracking(0.8).foregroundStyle(BT.muted); Spacer(); Text("\(rows.count)").font(BT.font(11)).foregroundStyle(BT.muted) }
            if rows.isEmpty {
                Text(!term.isEmpty ? "No matches." : (!brand.isEmpty && !allBrands ? "Nothing for this brand. Try Show all brands." : "None saved in Trakr yet."))
                    .font(BT.font(12)).foregroundStyle(BT.muted)
            }
            ForEach(rows) { i in
                VStack(alignment: .leading, spacing: 6) {
                    Text(i.copyText).font(BT.font(13)).fixedSize(horizontal: false, vertical: true)
                    Text([i.favorite == 1 ? "★" : "", i.brands.isEmpty ? "General" : i.brands.joined(separator: ", "), i.blocks.count > 1 ? "\(i.blocks.count) blocks" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(BT.font(11)).foregroundStyle(BT.muted)
                    HStack(spacing: 6) {
                        Button("Add") { use(i, key) }.buttonStyle(BTButtonStyle(kind: .primary, small: true))
                            .help(key == "cta" ? "Put this CTA on the clip under the playhead (or swap the selected text)" : "Put this on the video (or swap the selected text)")
                        Button("Copy") { copy(i.copyText) }.buttonStyle(BTButtonStyle(small: true))
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(BT.border))
            }
        }
    }

    private func copy(_ t: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
        #else
        UIPasteboard.general.string = t
        #endif
        Toast.shared.show("Copied")
    }

    /// The artifact's CopyVault.use: swap the selected text, add on the clip under the playhead, or fill texts in order.
    private func use(_ item: BTTrakr.Item, _ kind: String) {
        let blocks = item.blocks, t = m.time
        let base = m.p.texts.first
        func mk(_ text: String, _ a: Double, _ b: Double, y: Double? = nil) -> BTTextOverlay {
            BTTextOverlay(text: text, start: max(0, a), end: max(a + 0.3, b), x: base?.x ?? 0.5, y: y ?? base?.y ?? 0.3, size: base?.px ?? 64,
                          textColor: base?.textColor ?? "#111114", boxColor: base?.boxColor ?? "#FFFFFF", style: base?.style ?? "box")
        }
        let span: (Double, Double) = {
            let st = m.starts()
            if let s = m.target, let a = st[s.id] { return (a, a + s.playDuration) }
            return (t, min(m.total, t + 3))
        }()
        let selID = m.selectedText
        var first: UUID?
        var msg = ""
        if kind == "cta" {
            if let selID { m.updateText(selID) { $0.text = item.copyText.trimmingCharacters(in: .whitespacesAndNewlines) }; first = selID; msg = "Swapped in the CTA" }
            else {
                let o = mk(item.copyText.trimmingCharacters(in: .whitespacesAndNewlines), max(span.0, min(t, span.1 - 0.5)), span.1, y: min(0.85, (base?.y ?? 0.3) + 0.42))
                m.edit { $0.texts.append(o) }; first = o.id; msg = "Added the CTA on this clip"
            }
        } else if blocks.count <= 1 {
            let txt = item.copyText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let selID { m.updateText(selID) { $0.text = txt }; first = selID; msg = "Swapped in the post text" }
            else { let o = mk(txt, span.0, span.1); m.edit { $0.texts.append(o) }; first = o.id; msg = "Added on this clip" }
        } else {
            var slots = m.p.texts.sorted { $0.start < $1.start }.map(\.id)
            let st = m.starts()
            let clipSpans = m.p.segments.filter(\.keep).compactMap { s in st[s.id].map { ($0, $0 + s.playDuration) } }
            m.edit { p in
                for (i, b) in blocks.enumerated() {
                    if i < slots.count, let k = p.texts.firstIndex(where: { $0.id == slots[i] }) { p.texts[k].text = b; if first == nil { first = slots[i] }; continue }
                    let after = i > 0 ? (p.texts.first { $0.id == slots[i - 1] }?.end ?? t) : t
                    let o: BTTextOverlay
                    if let s = clipSpans.first(where: { $0.0 >= after - 0.01 }) { o = mk(b, s.0, s.1) } else { o = mk(b, min(after, m.total - 1), min(m.total, after + 3)) }
                    p.texts.append(o); slots.append(o.id); if first == nil { first = o.id }
                }
            }
            msg = "Filled \(blocks.count) text blocks"
        }
        if let first { m.selectNone(); m.selectedText = first }
        Toast.shared.show(msg)
    }
}

// MARK: - Clip picker

/// Pick a clip from your Text posts sections (Add clip / Replace clip).
struct ClipPickerSheet: View {
    @EnvironmentObject var library: Library
    let title: String
    var close: () -> Void = {}
    let pick: (BTLibraryClip) -> Void
    private func dismiss() { close() }

    var body: some View {
        BTModalCard(width: 640) {
            HStack { BTModalTitle(title); Spacer(); Button("Cancel") { dismiss() }.buttonStyle(BTButtonStyle()) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    group("Unsorted", library.textLib.clips.filter { $0.sectionID == nil })
                    ForEach(library.textLib.sections) { s in group(s.name, library.textLib.clips.filter { $0.sectionID == s.id }) }
                    if library.textLib.clips.isEmpty {
                        Text("No clips yet. Upload clips in Text posts first.").font(BT.font(13)).foregroundStyle(BT.muted)
                    }
                }
            }
            .frame(maxHeight: 480)
        }
    }

    @ViewBuilder private func group(_ name: String, _ clips: [BTLibraryClip]) -> some View {
        if !clips.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(name).font(BT.font(13, .semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 8)], spacing: 8) {
                    ForEach(clips) { c in
                        Button { pick(c); dismiss() } label: {
                            VideoThumb(url: library.clipURL(c)).frame(height: 130).clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .bottomTrailing) { Text(btTime(c.duration)).font(BT.font(10, .semibold)).padding(3).background(Color.black.opacity(0.6)).padding(4) }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
