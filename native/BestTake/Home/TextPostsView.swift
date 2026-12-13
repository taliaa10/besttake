import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

/// Text posts: clip library in sections + "Build a post" (artifact: #tpView + textposts.js).
struct TextPostsView: View {
    @EnvironmentObject var library: Library
    var open: (UUID) -> Void

    @State private var search = ""
    @State private var productFilter = ""        // "" = All products
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var newSectionName = ""
    @State private var askingNewSection = false
    @State private var uploadTarget: UUID?? = nil  // .some(nil) = Unsorted
    @State private var uploading = false
    @State private var making = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            head
            if isPhone {
                VStack(alignment: .leading, spacing: 16) { libraryColumn; PostBuilder(open: open) }
            } else {
                HStack(alignment: .top, spacing: 22) {
                    libraryColumn.frame(maxWidth: .infinity)
                    PostBuilder(open: open).frame(width: 402)
                }
            }
        }
        .fileImporter(isPresented: $uploading, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { library.importClips(urls, section: uploadTarget ?? nil) }
        }
        .alert("New section", isPresented: $askingNewSection) {
            TextField("Name", text: $newSectionName)
            Button("Add") {
                let n = newSectionName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { library.textLib.sections.append(BTClipSection(key: n.lowercased(), name: n, hint: "", colorHex: 0x4C8DFF)) }
                newSectionName = ""
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var head: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Text posts").font(BT.font(isPhone ? 24 : 30, .bold))
                Text("Pick a framework, shuffle clips and text, make the video, then fine-tune it on the timeline.")
                    .font(BT.font(14)).foregroundStyle(BT.muted)
            }
            Spacer()
            HStack(spacing: 0) {
                Button { makeToday() } label: { Label("Make today's posts", systemImage: "sparkles") }
                    .buttonStyle(BTButtonStyle(kind: .primary))
                    .disabled(making)
            }
        }
    }

    // MARK: Library

    private var libraryColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            tools
            if selecting { bulkBar }
            sectionCard(nil, name: "Unsorted", hint: "Drop all your clips here, sort them later", color: 0x8A8A93,
                        empty: "Drop all your clips here, then drag each one into a section below", dashed: true)
            ForEach(library.textLib.sections) { s in
                sectionCard(s.id, name: s.name, hint: s.hint, color: s.colorHex, empty: "Drop clips here, or drag them in from Unsorted", dashed: false)
            }
        }
    }

    private var tools: some View {
        let cols = isPhone ? [GridItem(.flexible()), GridItem(.flexible())] : [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: cols, spacing: 8) {
                TextField("Search clips", text: $search).btField()
                Picker("", selection: $productFilter) {
                    Text("All products").tag("")
                    ForEach(library.settings.products) { p in Text(p.name).tag(p.key) }
                }
                .labelsHidden().btField()
                if !isPhone { Color.clear.frame(height: 1) }
            }
            HStack(spacing: 8) {
                Spacer()
                Button(selecting ? "Done" : "Select") { selecting.toggle(); selected = [] }.buttonStyle(BTButtonStyle())
                Button("+ New section") { askingNewSection = true }.buttonStyle(BTButtonStyle())
            }
        }
    }

    private var bulkBar: some View {
        HStack(spacing: 8) {
            Text("\(selected.count) selected").font(BT.font(13, .semibold))
            Spacer()
            Button("All") { selected = Set(visibleClips(in: .some(nil)).map(\.id) + library.textLib.sections.flatMap { visibleClips(in: $0.id) }.map(\.id)) }
                .buttonStyle(BTButtonStyle(small: true))
            Button("None") { selected = [] }.buttonStyle(BTButtonStyle(small: true))
            Menu("Move to…") {
                Button("Unsorted") { bulk { $0.sectionID = nil } }
                ForEach(library.textLib.sections) { s in Button(s.name) { bulk { $0.sectionID = s.id } } }
            }
            .menuStyle(.borderlessButton).fixedSize()
            Menu("Product…") {
                Button("No product") { bulk { $0.productKey = nil } }
                ForEach(library.settings.products) { p in Button(p.name) { bulk { $0.productKey = p.key } } }
            }
            .menuStyle(.borderlessButton).fixedSize()
            Button("★ Star") { bulk { $0.starred.toggle() } }.buttonStyle(BTButtonStyle(small: true))
            Button("Delete") {
                library.textLib.clips.removeAll { selected.contains($0.id) }
                selected = []
            }
            .buttonStyle(BTButtonStyle(kind: .danger, small: true))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
    }

    private func bulk(_ change: (inout BTLibraryClip) -> Void) {
        for i in library.textLib.clips.indices where selected.contains(library.textLib.clips[i].id) { change(&library.textLib.clips[i]) }
    }

    private func visibleClips(in section: UUID??) -> [BTLibraryClip] {
        library.textLib.clips.filter { c in
            (c.sectionID == (section ?? nil)) &&
            (productFilter.isEmpty || c.productKey == productFilter) &&
            (search.isEmpty || c.file.localizedCaseInsensitiveContains(search) || (library.settings.products.first { $0.key == c.productKey }?.name.localizedCaseInsensitiveContains(search) ?? false))
        }
        .sorted { ($0.starred ? 0 : 1, $0.added) < ($1.starred ? 0 : 1, $1.added) }
    }

    private func sectionCard(_ id: UUID?, name: String, hint: String, color: UInt32, empty: String, dashed: Bool) -> some View {
        let clips = visibleClips(in: .some(id))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: color)).frame(width: 9, height: 9)
                Text(name).font(BT.font(15, .bold))
                Text(hint).font(BT.font(13)).foregroundStyle(BT.muted).lineLimit(1)
                Spacer()
                Text("\(clips.count) clips").font(BT.font(12)).foregroundStyle(BT.muted)
                Button("Upload") { uploadTarget = .some(id); uploading = true }
                    .buttonStyle(BTButtonStyle(kind: id == nil ? .primary : .normal, small: true))
            }
            if clips.isEmpty {
                Text(empty).font(BT.font(13)).foregroundStyle(BT.dim).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BT.border2, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 8)], spacing: 8) {
                    ForEach(clips) { c in clipTile(c) }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x18181D)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(dashed ? BT.border2 : BT.border, style: StrokeStyle(lineWidth: 1, dash: dashed ? [5, 4] : [])))
        .onDrop(of: [.movie, .fileURL, .text], isTargeted: nil) { providers in
            handleDrop(providers, into: id)
        }
    }

    private func clipTile(_ c: BTLibraryClip) -> some View {
        VideoThumb(url: library.clipURL(c))
            .frame(height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topLeading) { if c.starred { Text("★").font(BT.font(12)).foregroundStyle(BT.amber).padding(5) } }
            .overlay(alignment: .bottomTrailing) {
                Text(btTime(c.duration)).font(BT.font(10, .semibold)).padding(.horizontal, 4).background(Color.black.opacity(0.6)).padding(4)
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected.contains(c.id) ? BT.accent : .clear, lineWidth: 2))
            .onTapGesture { if selecting { if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) } } }
            .onDrag { NSItemProvider(object: c.id.uuidString as NSString) }
            .contextMenu {
                Button(c.starred ? "Unstar" : "★ Star") { update(c) { $0.starred.toggle() } }
                Menu("Move to") {
                    Button("Unsorted") { update(c) { $0.sectionID = nil } }
                    ForEach(library.textLib.sections) { s in Button(s.name) { update(c) { $0.sectionID = s.id } } }
                }
                Button("Delete", role: .destructive) { library.textLib.clips.removeAll { $0.id == c.id } }
            }
    }

    private func update(_ c: BTLibraryClip, _ change: (inout BTLibraryClip) -> Void) {
        if let i = library.textLib.clips.firstIndex(where: { $0.id == c.id }) { change(&library.textLib.clips[i]) }
    }

    /// Dragging a clip between sections, or dropping new files onto a section.
    private func handleDrop(_ providers: [NSItemProvider], into section: UUID?) -> Bool {
        for pr in providers {
            if pr.canLoadObject(ofClass: URL.self) {
                _ = pr.loadObject(ofClass: URL.self) { u, _ in
                    if let u, u.isFileURL { DispatchQueue.main.async { library.importClips([u], section: section) } }
                }
            } else {
                _ = pr.loadObject(ofClass: NSString.self) { s, _ in
                    guard let s = s as? String, let id = UUID(uuidString: s) else { return }
                    DispatchQueue.main.async {
                        if let i = library.textLib.clips.firstIndex(where: { $0.id == id }) { library.textLib.clips[i].sectionID = section }
                    }
                }
            }
        }
        return true
    }

    /// ✨ Make today's posts: one draft per framework that has clips for every slot.
    private func makeToday() {
        making = true
        let builds = BTFramework.all.compactMap { PostBuilder.randomBuild(for: $0, library: library) }
        guard !builds.isEmpty else { making = false; Toast.shared.show("Add clips to your sections first"); return }
        Task {
            for b in builds { _ = try? await VideoMaker.make(b, library: library) }
            making = false
            Toast.shared.show("Made \(builds.count) draft\(builds.count == 1 ? "" : "s"). They're in Talking heads › Ready for review.")
        }
    }
}

/// One post to make: a clip and a line of text per slot.
struct PostBuild {
    var framework: BTFramework
    var clips: [BTLibraryClip]
    var texts: [String]
    var productKey: String?
    var caption: String
    var sound: String
}

/// "Build a post" panel.
struct PostBuilder: View {
    @EnvironmentObject var library: Library
    var open: (UUID) -> Void

    @State private var fwID = BTFramework.all.first?.id ?? ""
    @State private var fills: [String: String] = [:]
    @State private var productKey = ""
    @State private var picks: [Int: UUID] = [:]
    @State private var texts: [Int: String] = [:]
    @State private var caption = ""
    @State private var captionIndex = 0
    @State private var sound = ""
    @State private var making = false

    private var fw: BTFramework? { BTFramework.all.first { $0.id == fwID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Build a post").font(BT.font(18, .bold))
            label("Framework") {
                Picker("", selection: $fwID) { ForEach(BTFramework.all) { f in Text(f.name).tag(f.id) } }
                    .labelsHidden().btField()
                    .onChange(of: fwID) { picks = [:]; texts = [:]; captionIndex = 0; caption = "" }
            }
            if let note = fw?.note { Text(note).font(BT.font(13)).foregroundStyle(BT.muted).padding(.leading, 8).overlay(alignment: .leading) { Rectangle().fill(BT.border2).frame(width: 2) } }
            fillPickers
            label("Product") {
                Picker("", selection: $productKey) {
                    Text(library.settings.products.isEmpty ? "No products yet" : "Pick a product…").tag("")
                    ForEach(library.settings.products) { p in Text("\(p.name) (\(p.brand))").tag(p.key) }
                }
                .labelsHidden().btField()
            }
            if let fw {
                ForEach(Array(fw.slots.enumerated()), id: \.offset) { i, slot in slotCard(i, slot) }
            }
            label("TikTok caption", trailing: AnyView(Button("Next caption") { nextCaption() }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent))) {
                TextField("Caption for TikTok (optional)", text: $caption, axis: .vertical).lineLimit(2...4).btField()
            }
            label("Sound to use") {
                TextField("Sound name, e.g. Dance For You · bry", text: $sound).btField()
            }
            HStack(spacing: 8) {
                Text("\(btTime(total)) total").font(BT.font(12)).foregroundStyle(BT.muted)
                Spacer()
                Button("Shuffle all") { shuffleAll() }.buttonStyle(BTButtonStyle())
                Button(making ? "Making…" : "Make video") { make() }.buttonStyle(BTButtonStyle(kind: .primary)).disabled(making)
            }
            Text("Each section's text shows while its clips play. It opens in the editor so you can drag clips, trim, move or restyle the text and add sounds.")
                .font(BT.font(12)).foregroundStyle(BT.muted)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0x18181D)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(BT.border))
    }

    private func label<C: View>(_ t: String, trailing: AnyView? = nil, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(t).font(BT.font(13)).foregroundStyle(BT.muted); Spacer(); trailing }
            c()
        }
    }

    @ViewBuilder private var fillPickers: some View {
        let used = BTFramework.fills.filter { f in
            (fw?.name.contains("{\(f.key)}") ?? false) || (fw?.slots.contains { $0.lines.joined().contains("{\(f.key)}") } ?? false)
        }
        if !used.isEmpty {
            HStack(spacing: 8) {
                ForEach(used, id: \.key) { f in
                    Picker(f.label, selection: Binding(get: { fills[f.key] ?? f.opts[0] }, set: { fills[f.key] = $0 })) {
                        ForEach(f.opts, id: \.self) { Text($0).tag($0) }
                    }
                    .btField()
                }
            }
        }
    }

    private func section(for slot: BTFramework.Slot) -> BTClipSection? { library.textLib.sections.first { $0.key == slot.section } }
    private func clips(for slot: BTFramework.Slot) -> [BTLibraryClip] {
        guard let s = section(for: slot) else { return [] }
        return library.textLib.clips.filter { $0.sectionID == s.id && (productKey.isEmpty || $0.productKey == nil || $0.productKey == productKey) }
    }

    private func slotCard(_ i: Int, _ slot: BTFramework.Slot) -> some View {
        let pool = clips(for: slot)
        let pick = picks[i].flatMap { id in library.textLib.clips.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(i + 1)").font(BT.font(11, .bold)).foregroundStyle(BT.onAccent).frame(width: 19, height: 19)
                    .background(Circle().fill(Color(hex: section(for: slot)?.colorHex ?? 0x8A8A93)))
                Text(slot.name).font(BT.font(14, .bold))
                Text(section(for: slot)?.name ?? slot.section).font(BT.font(13)).foregroundStyle(BT.muted)
            }
            HStack(spacing: 8) {
                Menu("Pick copy") {
                    ForEach(slot.lines.map(fill), id: \.self) { l in Button(l) { texts[i] = l } }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(slot.lines.isEmpty)
                Button("Shuffle") { picks[i] = pool.randomElement()?.id; if let l = slot.lines.randomElement() { texts[i] = fill(l) } }
                    .buttonStyle(BTButtonStyle(small: true))
            }
            Menu {
                if pool.isEmpty { Text("No clips in \(section(for: slot)?.name ?? "this section") yet") }
                ForEach(pool) { c in Button(btTime(c.duration) + (c.starred ? " ★" : "")) { picks[i] = c.id } }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(BT.border2, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    if let pick { VideoThumb(url: library.clipURL(pick)).clipShape(RoundedRectangle(cornerRadius: 8)) } else { Text("+").font(BT.font(18)).foregroundStyle(BT.dim) }
                }
                .frame(width: 60, height: 92)
            }
            .menuStyle(.borderlessButton).fixedSize()
            TextField("Text on screen (\(slot.hint ?? ""))", text: Binding(get: { texts[i] ?? "" }, set: { texts[i] = $0 }), axis: .vertical)
                .lineLimit(2...3).btField()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(BT.border))
    }

    private func fill(_ s: String) -> String {
        var out = s
        for f in BTFramework.fills { out = out.replacingOccurrences(of: "{\(f.key)}", with: fills[f.key] ?? f.opts[0]) }
        return out
    }

    private var total: Double {
        guard let fw else { return 0 }
        return fw.slots.indices.compactMap { i in picks[i].flatMap { id in library.textLib.clips.first { $0.id == id }?.duration } }.reduce(0, +)
    }

    private func nextCaption() {
        guard let caps = fw?.captions, !caps.isEmpty else { return }
        caption = fill(caps[captionIndex % caps.count])
        captionIndex += 1
    }

    private func shuffleAll() {
        guard let fw else { return }
        for (i, slot) in fw.slots.enumerated() {
            picks[i] = clips(for: slot).randomElement()?.id
            if let l = slot.lines.randomElement() { texts[i] = fill(l) }
        }
        if caption.isEmpty { nextCaption() }
    }

    private func make() {
        guard let fw else { return }
        var cl: [BTLibraryClip] = []
        var tx: [String] = []
        for i in fw.slots.indices {
            guard let id = picks[i], let c = library.textLib.clips.first(where: { $0.id == id }) else {
                Toast.shared.show("Pick a clip for \(fw.slots[i].name) first"); return
            }
            cl.append(c); tx.append(texts[i] ?? "")
        }
        making = true
        let build = PostBuild(framework: fw, clips: cl, texts: tx, productKey: productKey.isEmpty ? nil : productKey, caption: caption, sound: sound)
        Task {
            let p = try? await VideoMaker.make(build, library: library)
            making = false
            if let p { open(p.id) } else { Toast.shared.show("Couldn't make the video") }
        }
    }

    static func randomBuild(for fw: BTFramework, library: Library) -> PostBuild? {
        var cl: [BTLibraryClip] = []
        var tx: [String] = []
        for slot in fw.slots {
            guard let s = library.textLib.sections.first(where: { $0.key == slot.section }),
                  let c = library.textLib.clips.filter({ $0.sectionID == s.id }).randomElement() else { return nil }
            cl.append(c)
            var line = slot.lines.randomElement() ?? ""
            for f in BTFramework.fills { line = line.replacingOccurrences(of: "{\(f.key)}", with: f.opts.randomElement() ?? "") }
            tx.append(line)
        }
        return PostBuild(framework: fw, clips: cl, texts: tx, productKey: nil, caption: fw.captions?.randomElement() ?? "", sound: "")
    }
}

/// Stitches the picked clips into one video and makes a project with each slot's text on top.
enum VideoMaker {
    static func make(_ b: PostBuild, library: Library) async throws -> BTProject {
        let comp = AVMutableComposition()
        guard let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.featureUnsupported) }
        let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        var ranges: [(Double, Double)] = []
        var transform: CGAffineTransform?
        for c in b.clips {
            let asset = AVURLAsset(url: library.clipURL(c))
            let dur = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: dur)
            if let v = try await asset.loadTracks(withMediaType: .video).first {
                try vt.insertTimeRange(range, of: v, at: cursor)
                if transform == nil { transform = try await v.load(.preferredTransform) }
            }
            if let a = try await asset.loadTracks(withMediaType: .audio).first { try? at?.insertTimeRange(range, of: a, at: cursor) }
            ranges.append((CMTimeGetSeconds(cursor), CMTimeGetSeconds(cursor + dur)))
            cursor = cursor + dur
        }
        if let transform { vt.preferredTransform = transform }

        var p = BTProject(name: b.framework.name.replacingOccurrences(of: "\"", with: ""), sourceFile: "source.mp4")
        p.kind = .textPost
        let dir = library.folder(p)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(p.sourceFile)
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.featureUnsupported) }
        ex.outputURL = out
        ex.outputFileType = .mp4
        await ex.export()
        guard ex.status == .completed else { throw ex.error ?? CocoaError(.fileWriteUnknown) }

        let total = CMTimeGetSeconds(cursor)
        p.sourceDuration = total
        p.segments = ranges.map { BTSegment(start: $0.0, end: $0.1) }
        p.texts = zip(b.texts, ranges).compactMap { t, r in t.isEmpty ? nil : BTTextOverlay(text: t, start: r.0, end: r.1) }
        p.review.productKey = b.productKey
        p.review.caption = b.caption
        p.review.soundNote = b.sound
        await MainActor.run { library.save(p) }
        return p
    }
}
