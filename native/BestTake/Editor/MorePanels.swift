import SwiftUI
import UniformTypeIdentifiers

/// TRANSCRIPT: every line you said. Click a line to jump there, its ✕ to cut or restore it,
/// double-click a word to fix it (artifact: #txPanel).
struct TranscriptPanel: View {
    @ObservedObject var m: EditorModel
    @State private var editing: Int?
    @State private var draft = ""

    private struct Line: Identifiable { let id: UUID; let seg: BTSegment; let words: [(Int, BTWord)] }

    private var lines: [Line] {
        m.p.segments.filter { $0.source == nil }.map { s in
            Line(id: s.id, seg: s, words: m.p.words.enumerated().filter { $0.element.mid >= s.start && $0.element.mid < s.end }.map { ($0.offset, $0.element) })
        }.filter { !$0.words.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("Transcript")
            if m.p.words.isEmpty {
                Text(m.p.kind == .textPost ? "Text posts have no transcript." : "No transcript yet. Run the AI cut (↻ in the timeline) to get one.")
                    .font(BT.font(12)).foregroundStyle(BT.muted)
            }
            ForEach(lines) { line in
                HStack(alignment: .top, spacing: 8) {
                    WrapLayout(spacing: 4) {
                        ForEach(line.words, id: \.0) { idx, w in
                            if editing == idx {
                                TextField("", text: $draft).font(BT.font(13)).frame(width: 90).btField()
                                    .onSubmit { m.fixWord(at: idx, to: draft); editing = nil }
                            } else {
                                Text(w.auto ? "[um]" : w.w).font(BT.font(13))
                                    .foregroundStyle(w.auto ? BT.dim : (line.seg.keep ? BT.text : BT.dim))
                                    .strikethrough(!line.seg.keep)
                                    .onTapGesture(count: 2) { if !w.auto { draft = w.w; editing = idx } }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { m.selectedSeg = line.id; m.toggleCut() } label: {
                        Image(systemName: line.seg.keep ? "xmark" : "arrow.uturn.backward").font(.system(size: 10, weight: .semibold)).foregroundStyle(BT.muted)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain).help(line.seg.keep ? "Cut this line" : "Restore this line")
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(line.seg.keep ? BT.surface : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(line.seg.keep ? (m.target?.id == line.id ? BT.accent : Color.clear) : BT.border2, style: StrokeStyle(lineWidth: 1, dash: line.seg.keep ? [] : [4, 3])))
                .contentShape(Rectangle())
                .onTapGesture { if let t = m.starts()[line.id] { m.seek(t + 0.01) } else { m.setSkipCuts(false) } }
            }
            if !m.p.words.isEmpty {
                Text("Double-click a word to fix a typo. Cut lines show crossed out.").font(BT.font(12)).foregroundStyle(BT.muted)
            }
        }
    }
}

/// CAPTIONS (artifact: #capDetails).
struct CaptionsPanel: View {
    @ObservedObject var m: EditorModel
    private let colors = ["#FFFFFF", "#111114", "#FF6F96", "#FFC27A", "#7FE0B5"]

    var body: some View {
        let c = m.p.captions
        VStack(alignment: .leading, spacing: 12) {
            HStack { Eyebrow("Captions"); Text(c.enabled ? "On" : "Off").font(BT.font(12)).foregroundStyle(BT.muted) }
            Toggle("Show captions", isOn: bind(\.enabled)).font(BT.font(13)).tint(BT.accent)
            slider("Words per caption", "\(c.words)", Binding(get: { Double(c.words) }, set: { v in m.edit { $0.captions.words = Int(v) } }), 1...6, 1)
            slider("Size", "\(Int(c.size))", bindD(\.size), 36...120, 1)
            slider("Position", "\(Int(c.y * 100))%", bindD(\.y), 0.1...0.92, 0.01)
            HStack {
                Toggle("ALL CAPS", isOn: bind(\.upper)).font(BT.font(13)).tint(BT.accent)
                Spacer()
                Text("Color").font(BT.font(13))
                ForEach(colors, id: \.self) { col in
                    Button { m.edit { $0.captions.color = col } } label: {
                        Circle().fill(Color(hexString: col)).frame(width: 20, height: 20)
                            .overlay(Circle().stroke(c.color == col ? BT.accent : BT.border2, lineWidth: c.color == col ? 2 : 1))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Caption color \(col)")
                }
            }
            Text(m.p.words.isEmpty ? "Captions come from the transcript. Run the AI cut first." : "Typo in a caption? Double-click the word in the transcript, type, press Enter.")
                .font(BT.font(12)).foregroundStyle(BT.muted)
        }
    }

    private func bind(_ kp: WritableKeyPath<BTCaptions, Bool>) -> Binding<Bool> {
        Binding(get: { m.p.captions[keyPath: kp] }, set: { v in m.edit { $0.captions[keyPath: kp] = v } })
    }
    private func bindD(_ kp: WritableKeyPath<BTCaptions, Double>) -> Binding<Double> {
        Binding(get: { m.p.captions[keyPath: kp] }, set: { v in m.edit { $0.captions[keyPath: kp] = v } })
    }
    private func slider(_ label: String, _ value: String, _ b: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(label).font(BT.font(13)); Spacer(); Text(value).font(BT.font(12)).foregroundStyle(BT.muted) }
            Slider(value: b, in: r, step: step).tint(BT.accent)
        }
    }
}

/// QUICK ACTIONS: punch in · quick zoom · slow push (artifact: #quick).
struct QuickPanel: View {
    @ObservedObject var m: EditorModel
    @State private var zoomOut = false
    @State private var pushOut = false

    var body: some View {
        let fx = m.target.map { t in m.p.effects.filter { $0.segmentID == t.id } } ?? []
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Quick actions")
            Text(m.target == nil ? "Pick a clip" : (m.selectedSeg != nil ? "Selected clip" : "Clip under the playhead")).font(BT.font(12)).foregroundStyle(BT.muted)
            card("Punch in", "Crop in on a spot for the whole clip", kind: .punch, dir: nil, on: fx.contains { $0.kind == .punch })
            card("Quick zoom", "Snap zoom at the playhead", kind: .zoom, dir: $zoomOut, on: fx.contains { $0.kind == .zoom })
            card("Slow push", "Gradual zoom in or out across the clip", kind: .push, dir: $pushOut, on: fx.contains { $0.kind == .push })
        }
    }

    private func card(_ title: String, _ desc: String, kind: BTEffect.Kind, dir: Binding<Bool>?, on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title).font(BT.font(13, .semibold))
                if let dir {
                    HStack(spacing: 2) {
                        ForEach([("In", false), ("Out", true)], id: \.0) { n, v in
                            Button(n) { dir.wrappedValue = v }.buttonStyle(.plain).font(BT.font(11, .medium))
                                .foregroundStyle(dir.wrappedValue == v ? BT.onAccent : BT.muted)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(dir.wrappedValue == v ? BT.accent : Color.clear))
                        }
                    }
                }
                Spacer()
                if on { Button("Reset") { m.resetQuick(kind) }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent) }
            }
            Text(desc).font(BT.font(12)).foregroundStyle(BT.muted)
            HStack(spacing: 6) {
                ForEach(EditorModel.quickSizes, id: \.0) { n, v in
                    Button(n) { m.quick(kind, scale: v, zoomOut: dir?.wrappedValue ?? false) }.buttonStyle(BTButtonStyle(small: true, full: true))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? BT.accent.opacity(0.6) : BT.border))
    }
}

/// SOUNDS: Favorites · My sounds · Starter pack, and the selected sound's settings (artifact: sounds.js).
struct SoundsPanel: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    @State private var tab = 2
    @State private var importing = false

    private var list: [BTSoundItem] {
        switch tab {
        case 0: return library.settings.favoriteSounds.compactMap { library.soundItem($0) }
        case 1: return library.settings.sounds
        default: return Library.starterSounds
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Sounds")
            if m.selectedSound != nil { SoundInspector(m: m) }
            HStack(spacing: 2) {
                ForEach(Array(["Favorites", "My sounds", "Starter pack"].enumerated()), id: \.offset) { i, n in
                    Button(n) { tab = i }.buttonStyle(.plain).font(BT.font(12, .semibold))
                        .foregroundStyle(tab == i ? Color.white : Color(hex: 0xA7A7B3))
                        .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tab == i ? BT.tabOn : Color.clear))
                }
            }
            .padding(3).background(RoundedRectangle(cornerRadius: 8).fill(BT.tabsBg))
            if list.isEmpty {
                Text(tab == 0 ? "Star a sound to keep it here." : "Import your own sound effects (mp3, wav, m4a).").font(BT.font(12)).foregroundStyle(BT.muted)
            }
            ForEach(list) { s in
                HStack(spacing: 8) {
                    Button { m.preview(s) } label: { Image(systemName: "play.fill").font(.system(size: 11)).frame(width: 26, height: 26).background(Circle().fill(BT.surface2)) }
                        .buttonStyle(.plain).accessibilityLabel("Preview \(s.name)")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(BT.font(13))
                        Text(String(format: "%.1fs", s.duration)).font(BT.font(11)).foregroundStyle(BT.muted)
                    }
                    Spacer()
                    Button { toggleFav(s.id) } label: {
                        Image(systemName: library.settings.favoriteSounds.contains(s.id) ? "star.fill" : "star").foregroundStyle(BT.amber)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Favorite")
                    Button("Add") { m.addSound(s) }.buttonStyle(BTButtonStyle(small: true))
                }
            }
            HStack {
                Button("Import") { importing = true }.buttonStyle(BTButtonStyle(small: true))
                Spacer()
                Text("Adds at the playhead").font(BT.font(12)).foregroundStyle(BT.muted)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .mp3, .wav, .mpeg4Audio, .aiff], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { library.importSounds(urls) }
        }
    }

    private func toggleFav(_ id: String) {
        if let i = library.settings.favoriteSounds.firstIndex(of: id) { library.settings.favoriteSounds.remove(at: i) }
        else { library.settings.favoriteSounds.append(id) }
    }
}

struct SoundInspector: View {
    @ObservedObject var m: EditorModel
    var body: some View {
        if let id = m.selectedSound, let s = m.p.sounds.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(s.name).font(BT.font(14, .bold))
                    Text("at \(btTime(s.at, tenths: true))").font(BT.font(12)).foregroundStyle(BT.muted)
                    Spacer()
                    Button("Remove from video") { m.deleteSound(id) }.buttonStyle(BTButtonStyle(kind: .danger, small: true))
                }
                row("Volume", "\(Int(s.volume * 100))%") { Slider(value: Binding(get: { s.volume }, set: { v in m.updateSound(id) { $0.volume = v } }), in: 0...1.5).tint(BT.accent) }
                Toggle("Lower my voice under it", isOn: Binding(get: { s.duck }, set: { v in m.updateSound(id) { $0.duck = v } })).font(BT.font(13)).tint(BT.accent)
                HStack(spacing: 12) {
                    row("Fade in (s)", String(format: "%.1f", s.fadeIn)) { Slider(value: Binding(get: { s.fadeIn }, set: { v in m.updateSound(id) { $0.fadeIn = v } }), in: 0...2).tint(BT.accent) }
                    row("Fade out (s)", String(format: "%.1f", s.fadeOut)) { Slider(value: Binding(get: { s.fadeOut }, set: { v in m.updateSound(id) { $0.fadeOut = v } }), in: 0...2).tint(BT.accent) }
                }
                HStack(spacing: 6) {
                    Button("◀ 0.1s") { m.updateSound(id) { $0.at = max(0, $0.at - 0.1) } }.buttonStyle(BTButtonStyle(small: true))
                    Button("Move to playhead") { m.updateSound(id) { $0.at = m.time } }.buttonStyle(BTButtonStyle(small: true))
                    Button("0.1s ▶") { m.updateSound(id) { $0.at += 0.1 } }.buttonStyle(BTButtonStyle(small: true))
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
        }
    }
    private func row<C: View>(_ l: String, _ v: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(l).font(BT.font(12)); Spacer(); Text(v).font(BT.font(12)).foregroundStyle(BT.muted) }
            c()
        }
    }
}

/// A picture on the video: size, rotation, timing, delete.
struct ImageInspector: View {
    @ObservedObject var m: EditorModel
    var body: some View {
        if let id = m.selectedImage, let i = m.p.images.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("Size").font(BT.font(12)); Spacer(); Text("\(Int(i.width * 100))%").font(BT.font(12)).foregroundStyle(BT.muted) }
                    Slider(value: Binding(get: { i.width }, set: { v in m.updateImage(id) { $0.width = v } }), in: 0.1...1).tint(BT.accent)
                }
                RotationRow(value: i.rotation) { v in m.updateImage(id) { $0.rotation = v } }
                HStack {
                    Text("Shows \(btTime(i.start, tenths: true)) – \(btTime(i.end, tenths: true))").font(BT.font(12)).foregroundStyle(BT.muted)
                    Spacer()
                    Button("Delete") { m.deleteImage(id) }.buttonStyle(BTButtonStyle(kind: .danger, small: true))
                }
                Text("Drag the picture on the video to move it.").font(BT.font(12)).foregroundStyle(BT.muted)
            }
        }
    }
}

struct RotationRow: View {
    let value: Double
    let set: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Rotation").font(BT.font(12)); Spacer()
                Text("\(Int(value))°").font(BT.font(12)).foregroundStyle(BT.muted)
                Button("Reset") { set(0) }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent)
            }
            Slider(value: Binding(get: { value }, set: { set($0.rounded()) }), in: -45...45).tint(BT.accent)
        }
    }
}

/// COPY: your Trakr copy vault (pasted post text, captions, button text, CTAs) (artifact: trakr.js).
struct CopyPanel: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    @State private var editingVault = false

    private var lines: [String] {
        library.settings.copyVault.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 1 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Eyebrow("Trakr copy"); Spacer(); Button(editingVault ? "Done" : "Paste / edit") { editingVault.toggle() }.buttonStyle(BTButtonStyle(small: true)) }
            if editingVault || lines.isEmpty {
                Text("Open your Trakr feed, copy it, and paste it here. Everything is kept in BestTake.").font(BT.font(12)).foregroundStyle(BT.muted)
                TextEditor(text: $library.settings.copyVault).font(BT.font(13)).frame(minHeight: 160).scrollContentBackground(.hidden).btField()
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                VStack(alignment: .leading, spacing: 6) {
                    Text(line).font(BT.font(13)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button("Caption") { m.editDetails { $0.caption = line }; m.objectWillChange.send(); Toast.shared.show("Caption set") }.buttonStyle(BTButtonStyle(small: true))
                        if line.count <= 30 { Button("Button") { m.editDetails { $0.linkName = line }; m.objectWillChange.send(); Toast.shared.show("Button name set") }.buttonStyle(BTButtonStyle(small: true)) }
                        Button("On video") { m.addText(); if let id = m.selectedText { m.updateText(id) { $0.text = line } } }.buttonStyle(BTButtonStyle(small: true))
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface))
            }
        }
    }
}

/// Pick a clip from your Text posts sections (Add clip / Replace clip).
struct ClipPickerSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    let title: String
    let pick: (BTLibraryClip) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text(title).font(BT.font(16, .bold)); Spacer(); Button("Cancel") { dismiss() }.buttonStyle(BTButtonStyle()) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    group("Unsorted", library.textLib.clips.filter { $0.sectionID == nil })
                    ForEach(library.textLib.sections) { s in group(s.name, library.textLib.clips.filter { $0.sectionID == s.id }) }
                    if library.textLib.clips.isEmpty {
                        Text("No clips yet. Upload clips in Text posts first.").font(BT.font(13)).foregroundStyle(BT.muted)
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: isPhone ? nil : 560, minHeight: isPhone ? nil : 480)
        .background(BT.panel).foregroundStyle(BT.text)
        .preferredColorScheme(.dark)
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
