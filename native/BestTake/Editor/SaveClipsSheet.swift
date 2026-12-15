import SwiftUI

/// "Save to my clips" (artifact: #saveClipModal): pick clips from this video, and they're rendered with your
/// edits (speed, quick actions, flip, cuts, mute) and no text into one new clip in your text-post library.
struct SaveClipsSheet: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    var close: () -> Void = {}

    @State private var picked: Set<UUID> = []
    @State private var name = ""
    @State private var section = ""          // "" = Unsorted, else a section id
    @State private var product = ""

    private var kept: [BTSegment] { m.p.segments.filter(\.keep) }
    private var length: Double { kept.filter { picked.contains($0.id) }.reduce(0) { $0 + $1.playDuration } }

    var body: some View {
        BTModalCard(width: 520) {
            HStack {
                BTModalTitle("Save to my clips")
                Spacer()
                Button("Cancel") { close() }.buttonStyle(BTButtonStyle()).disabled(m.savingClip)
            }
            Text("Your edits stay: speed, quick actions (zoom, push), flips, cuts and muted parts. Text, captions, stickers and added sounds are left out.")
                .font(BT.font(12.5)).foregroundStyle(BT.muted).fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Clips · \(picked.count) of \(kept.count) · \(btTime(length))").font(BT.font(12, .semibold)).foregroundStyle(BT.muted)
                Spacer()
                Button("All") { picked = Set(kept.map(\.id)) }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent)
                Button("None") { picked = [] }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(kept.enumerated()), id: \.element.id) { i, s in row(i, s) }
                }
            }
            .frame(maxHeight: isPhone ? 260 : 300)

            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(BT.font(12, .semibold)).foregroundStyle(BT.muted)
                TextField("Name", text: $name).textFieldStyle(.plain).font(BT.font(14))
                    .padding(.horizontal, 10).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(BT.border2))
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Section").font(BT.font(12, .semibold)).foregroundStyle(BT.muted)
                    BTSelect(options: [("", "Unsorted")] + library.textLib.sections.map { ($0.id.uuidString, $0.name) }, selection: $section)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Product").font(BT.font(12, .semibold)).foregroundStyle(BT.muted)
                    BTSelect(options: [("", "No product")] + library.settings.products.map { ($0.key, $0.name) }, selection: $product)
                }
            }

            if m.savingClip {
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(BT.surface2)
                            Capsule().fill(BT.accent).frame(width: max(4, g.size.width * m.saveClipProgress))
                        }
                    }
                    .frame(height: 6)
                    Text("Rendering your clip… \(Int(m.saveClipProgress * 100))%").font(BT.font(12)).foregroundStyle(BT.muted)
                }
            }

            HStack {
                Spacer()
                Button(m.savingClip ? "Saving…" : "Save clip") { save() }
                    .buttonStyle(BTButtonStyle(kind: .primary))
                    .disabled(m.savingClip || picked.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear(perform: setUp)
    }

    private func row(_ i: Int, _ s: BTSegment) -> some View {
        let on = picked.contains(s.id)
        let label = (s.text?.components(separatedBy: " · ").last).flatMap { $0.isEmpty ? nil : $0 } ?? "Clip \(i + 1)"
        let fx = m.p.effects.filter { $0.segmentID == s.id }.map(\.kind.name)
        return Button {
            if on { picked.remove(s.id) } else { picked.insert(s.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(on ? BT.accent : BT.dim)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(BT.font(13, .medium)).foregroundStyle(BT.text).lineLimit(1)
                    Text(([btTime(s.playDuration)] + (s.speed != 1 ? ["\(s.speed.formatted())x"] : []) + fx + (s.flipped ? ["flipped"] : []) + (s.muted ? ["muted"] : [])).joined(separator: " · "))
                        .font(BT.font(11.5)).foregroundStyle(BT.muted).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 10).frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? BT.accent.opacity(0.08) : BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? BT.accent.opacity(0.6) : BT.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func setUp() {
        picked = m.clipsToSave
        let first = kept.first { picked.contains($0.id) }
        let base = (first?.text?.components(separatedBy: " · ").last).flatMap { $0.isEmpty ? nil : $0 } ?? m.p.name
        name = String((picked.count > 1 ? base + " combo" : base).prefix(40))
        // the section of the library clip it came from, else the last one used
        if let c = first?.clip, let lc = library.textLib.clips.first(where: { $0.id.uuidString == c || $0.file == c }), let sid = lc.sectionID {
            section = sid.uuidString
        } else if let last = UserDefaults.standard.string(forKey: "bt-save-clip-section"), library.textLib.sections.contains(where: { $0.id.uuidString == last }) {
            section = last
        }
        product = m.p.review.productKey ?? ""
    }

    private func save() {
        UserDefaults.standard.set(section, forKey: "bt-save-clip-section")
        m.saveToClips(picked, name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "Edited clip" : name,
                      section: UUID(uuidString: section), product: product.isEmpty ? nil : product) { ok in if ok { close() } }
    }
}
