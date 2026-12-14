import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
#if os(iOS)
import PhotosUI
#endif

/// Talking heads home: "Drop your raw clips" + the project sections (artifact: #thView + refreshProjects()).
struct TalkingHeadsView: View {
    @EnvironmentObject var library: Library
    var open: (UUID) -> Void

    @State private var dropping = false
    @State private var exportingAll: String?
    @State private var picking = false
    #if os(iOS)
    @State private var photoItems: [PhotosPickerItem] = []
    #endif

    private var heads: [BTProject] { library.projects.filter { !$0.isDemo } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Drop your raw clips").font(BT.font(isPhone ? 24 : 30, .bold))
                Text("Drop one clip or a whole batch. Each one gets an AI rough cut (best take, no dead air, no ums), then you fine-tune it. Everything runs on your device: your videos never leave your iCloud.")
                    .font(BT.font(14)).foregroundStyle(BT.muted)
            }
            drop
            sections
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { library.importVideos(urls) }
        }
    }

    // MARK: Drop zone

    private var drop: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.up").font(.system(size: 26, weight: .medium)).foregroundStyle(BT.accent)
            Text(isPhone ? "Add videos" : "Drag videos here").font(BT.font(15, .semibold))
            Text(".mov or .mp4 · \(isPhone ? "pick several" : "drop several") for batch mode").font(BT.font(12)).foregroundStyle(BT.muted)
            HStack(spacing: 8) {
                #if os(iOS)
                PhotosPicker(selection: $photoItems, matching: .videos) { Text("From Photos") }
                    .buttonStyle(BTButtonStyle())
                    .onChange(of: photoItems) { loadPhotos() }
                #endif
                Button("Choose files") { picking = true }.buttonStyle(BTButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(34)
        .background(RoundedRectangle(cornerRadius: 16).fill(dropping ? Color(hex: 0x1E1519) : BT.dropBg))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(dropping ? BT.accent : BT.dropBorder, style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
        .onDrop(of: [.movie, .fileURL], isTargeted: $dropping) { providers in
            var urls: [URL] = []
            let g = DispatchGroup()
            for pr in providers {
                g.enter()
                _ = pr.loadObject(ofClass: URL.self) { u, _ in
                    if let u { urls.append(u) }
                    g.leave()
                }
            }
            g.notify(queue: .main) { if !urls.isEmpty { library.importVideos(urls) } }
            return true
        }
    }

    #if os(iOS)
    private func loadPhotos() {
        let items = photoItems
        photoItems = []
        Task {
            var urls: [URL] = []
            for it in items {
                if let movie = try? await it.loadTransferable(type: PickedMovie.self) { urls.append(movie.url) }
            }
            library.importVideos(urls)
        }
    }
    #endif

    // MARK: Mac: takes from the iPhone (replaces the FirstTake inbox bar)

    private var phoneBar: some View {
        HStack(spacing: 12) {
            Circle().fill(library.usingICloud ? BT.green : Color(hex: 0x8A8A93)).frame(width: 10, height: 10)
                .overlay(Circle().stroke((library.usingICloud ? BT.green : .clear).opacity(0.18), lineWidth: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text("iPhone recordings").font(BT.font(15, .semibold))
                Text(phoneStatus).font(BT.font(12)).foregroundStyle(BT.muted)
            }
            Spacer()
            Button("Check now") { library.reload(announce: true); library.clearNewFromPhone() }.buttonStyle(BTButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.12)))
    }

    private var phoneStatus: String {
        guard library.usingICloud else { return "iCloud is off on this Mac. Turn on iCloud Drive to get your iPhone takes." }
        let n = library.newFromPhone
        return "Synced with iCloud" + (n > 0 ? " · \(n) new take\(n == 1 ? "" : "s")" : "")
    }

    // MARK: Sections (Ready for review · Approved · Editing · Exported to TikTok)

    @ViewBuilder private var sections: some View {
        let review = heads.filter { $0.stage == .review }
        let approved = heads.filter { $0.stage == .approved }
        let editing = heads.filter { $0.stage == .editing }
        let exported = heads.filter { $0.stage == .exported && !$0.review.archived }
        if heads.isEmpty {
            Text("No projects yet. \(isPhone ? "Record or add" : "Drop") a video above.").font(BT.font(12)).foregroundStyle(BT.muted)
        } else {
            VStack(alignment: .leading, spacing: 28) {
                section("Ready for review", review, tone: .pink,
                        hint: needProductHint(review), empty: "Nothing waiting. Finished cuts land here.") { p in
                    [("Approve", true, { approve(p) })]
                }
                section("Approved", approved, tone: .green, hint: nil, empty: "Approve videos above, then export them together.",
                        trailing: AnyView(HStack(spacing: 12) {
                            #if os(macOS)
                            BTCheck(label: "Test mode (private post)", isOn: $library.settings.uploadTest, small: true)
                                .help("Uploads skip the product and post as Only you")
                            #endif
                            Button(exportingAll ?? "Export all approved (\(approved.count))") { exportAll(approved) }
                                .buttonStyle(BTButtonStyle(kind: .primary)).disabled(approved.isEmpty || exportingAll != nil)
                                .help("Renders each one into your Content folder › Brand › Approved, then runs your uploader")
                        })) { p in
                    [("Back to review", false, { var q = p; q.review.approved = false; library.save(q) })]
                }
                if !editing.isEmpty {
                    section("Editing", editing, tone: .plain, hint: nil, empty: nil) { p in
                        (p.status == "error" || p.status == "stopped")
                            ? [("Try again", false, { library.enqueue(p.id) })]
                            : [("Stop", false, { library.stop(p.id) })]
                    }
                }
                section("Exported to TikTok", exported, tone: .green, hint: uploadHint(exported), empty: nil,
                        trailing: isPhone ? nil : AnyView(Button("Run uploader") { Uploader.run(test: library.settings.uploadTest) }.buttonStyle(BTButtonStyle(small: true))
                            .help("Save the exported videos as TikTok drafts"))) { p in
                    [("Archive", false, { var q = p; q.review.archived = true; library.save(q) })]
                }
            }
        }
    }

    /// Export all approved (artifact: exportAllApproved): oldest approval first; each needs a product with an ID.
    private func exportAll(_ list: [BTProject]) {
        let todo = list.sorted { ($0.review.approvedAt ?? .distantPast) < ($1.review.approvedAt ?? .distantPast) }
        exportingAll = "Exporting…"
        let box = ProgressBox.shared
        box.start("Exporting 1 of \(todo.count)")
        Task { @MainActor in
            var done = 0
            for (i, p) in todo.enumerated() {
                if box.cancelled { break }
                let head = "Exporting \(i + 1) of \(todo.count)"
                box.step(head, "\(p.name): opening…", Double(i) / Double(todo.count))
                guard let pr = library.product(for: p), !pr.id.isEmpty else { box.addLog("\(p.name): export failed (no product with an ID)\n"); continue }
                let m = EditorModel(project: p, library: library)
                do {
                    _ = try await m.render { f in DispatchQueue.main.async { box.step(nil, "\(p.name): rendering \(Int(f * 100))%…", (Double(i) + f) / Double(todo.count)) } }
                    done += 1
                } catch { box.addLog("\(p.name): export failed (\(error.localizedDescription))\n") }
            }
            exportingAll = nil
            if done == 0 { box.done("Nothing exported", box.cancelled ? "Stopped." : "See the notes below.") }
            else if box.cancelled { box.done("Exported \(done)", "Stopped before uploading. Use “Run uploader” when you’re ready.") }
            else {
                #if os(macOS)
                if Uploader.ready {
                    Uploader.run(test: library.settings.uploadTest)
                    box.done("Exported \(done) video\(done > 1 ? "s" : "")", library.settings.uploadTest ? "Test mode: the uploader posts each one as Only you, with no product. It’s running in Terminal; leave the TikTok window be until it finishes." : "The uploader is saving them as TikTok drafts in Terminal. Leave the TikTok Chrome window be until it finishes.")
                } else {
                    box.done("Exported \(done) video\(done > 1 ? "s" : "")", "They’re in your Content folder › Brand › Approved. Pick your uploader in Products & settings to send them to TikTok drafts from here.")
                }
                #else
                box.done("Exported \(done) video\(done > 1 ? "s" : "")", "They’re in your Content folder › Brand › Approved. Your Mac’s uploader saves them as TikTok drafts.")
                #endif
                box.showDrafts = true
            }
        }
    }

    private func uploadHint(_ list: [BTProject]) -> String? {
        let d = list.filter { $0.review.upload == "drafted" }.count, f = list.filter { $0.review.upload == "failed" }.count
        let w = list.count - d - f
        let parts = [d > 0 ? "\(d) drafted" : nil, w > 0 ? "\(w) waiting for the uploader" : nil, f > 0 ? "\(f) failed" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func needProductHint(_ list: [BTProject]) -> String? {
        let n = list.filter { library.product(for: $0) == nil }.count
        return n > 0 ? "\(n) still need\(n > 1 ? "" : "s") a product" : nil
    }

    private func approve(_ p: BTProject) {
        guard library.product(for: p) != nil else { Toast.shared.show("Pick a product in Post details first"); open(p.id); return }
        var q = p
        q.review.approved = true
        q.review.approvedAt = Date()
        library.save(q)
        Learning.learn(from: q, into: &library.settings.learn)
        Toast.shared.show("Approved. Export the batch when you’re ready.")
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [BTProject], tone: CountChip.Tone, hint: String?, empty: String?, trailing: AnyView? = nil,
                         buttons: @escaping (BTProject) -> [(String, Bool, () -> Void)]) -> some View {
        if !items.isEmpty || empty != nil {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(title).font(BT.font(16, .bold))
                    CountChip(n: items.count, tone: tone)
                    if let hint { Text(hint).font(BT.font(12)).foregroundStyle(BT.muted) }
                    Spacer()
                    trailing
                }
                if items.isEmpty, let empty {
                    Text(empty).font(BT.font(12)).foregroundStyle(BT.muted)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: isPhone ? 300 : 330), spacing: 12)], spacing: 12) {
                        ForEach(items) { p in ProjectCard(project: p, buttons: buttons(p), open: { open(p.id) }) }
                    }
                }
            }
        }
    }
}

/// .vcard: 60×106 thumb, name, chips, buttons.
struct ProjectCard: View {
    @EnvironmentObject var library: Library
    let project: BTProject
    let buttons: [(String, Bool, () -> Void)]
    let open: () -> Void
    @State private var confirmDelete = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VideoThumb(url: library.videoURL(project))
                .frame(width: 60, height: 106)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 8) {
                Text(project.name).font(BT.font(14, .semibold)).lineLimit(1)
                FlowChips(chips: chips)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if project.status == "ready" { Button("Open", action: open).buttonStyle(BTButtonStyle(small: true)) }
                    ForEach(Array(buttons.enumerated()), id: \.offset) { _, b in
                        Button(b.0, action: b.2).buttonStyle(BTButtonStyle(kind: b.1 ? .primary : .normal, small: true))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border))
        .overlay(alignment: .topTrailing) {
            Button { confirmDelete = true } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(BT.muted).frame(width: 26, height: 26)
            }
            .buttonStyle(.plain).padding(6).accessibilityLabel("Delete project")
        }
        .contentShape(Rectangle())
        .onTapGesture { project.status == "ready" ? open() : Toast.shared.show("Still cutting… it opens when the AI cut is done") }
        .confirmationDialog("Delete \(project.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { library.delete(project) }
        }
    }

    private var chips: [(String, FlowChips.Tone)] {
        var c: [(String, FlowChips.Tone)] = []
        if let pr = library.product(for: project) { c.append((pr.name, .ok)) } else { c.append(("No product", .warn)) }
        c.append(("Caption: " + (project.review.caption.trimmingCharacters(in: .whitespaces).isEmpty ? "auto" : "yours"), .plain))
        let tags = project.review.hashtags.split(separator: " ").filter { $0.hasPrefix("#") }.count
        if tags > 0 { c.append(("+\(tags) campaign tag\(tags > 1 ? "s" : "")", .plain)) }
        if project.fromPhone { c.append(("From iPhone", .plain)) }
        c.append((btTime(project.cutDuration), .plain))
        if project.stage == .exported {
            switch project.review.upload {
            case "drafted": c.insert(("TikTok draft ✓", .ok), at: 0)
            case "failed": c.insert(("Upload failed: \(project.review.uploadError ?? "see the error file")", .warn), at: 0)
            default: c.insert(("Waiting for the uploader", .plain), at: 0)
            }
        }
        switch project.status {
        case "queued": c.insert(("Waiting…", .plain), at: 0)
        case "cutting": c.insert(("AI cut \(Int(project.progress * 100))%", .ok), at: 0)
        case "error": c.insert(("Couldn't cut: \(project.error ?? "error")", .warn), at: 0)
        case "stopped": c.insert(("Stopped", .warn), at: 0)
        default: break
        }
        return c
    }
}

/// .chips / .chip (.ok green, .warn amber).
struct FlowChips: View {
    enum Tone { case plain, ok, warn }
    let chips: [(String, Tone)]
    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(Array(chips.enumerated()), id: \.offset) { _, c in
                Text(c.0).font(BT.font(12, c.1 == .plain ? .regular : .medium)).lineLimit(1)
                    .foregroundStyle(c.1 == .ok ? Color(hex: 0x7FE0B5) : c.1 == .warn ? BT.amber : Color(hex: 0xC9C9D3))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(c.1 == .ok ? Color(hex: 0x12352A) : c.1 == .warn ? Color(hex: 0x3A2A12) : BT.surface2))
            }
        }
    }
}

/// First frame of a video, made once and kept in memory.
struct VideoThumb: View {
    let url: URL
    @State private var image: CGImage?
    private static var cache: [URL: CGImage] = [:]

    var body: some View {
        ZStack {
            Color(hex: 0x2B2B33)
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
        }
        .task(id: url) {
            if let c = VideoThumb.cache[url] { image = c; return }
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 240, height: 420)
            if let cg = try? await gen.image(at: CMTime(seconds: 0.3, preferredTimescale: 600)).image {
                VideoThumb.cache[url] = cg
                image = cg
            }
        }
    }
}

#if os(iOS)
/// A video picked from Photos, copied to a temp file.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { m in SentTransferredFile(m.url) } importing: { received in
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + (received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension))
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMovie(url: dest)
        }
    }
}
#endif

/// Lays children out in rows, wrapping to the next line when a row is full (like CSS flex-wrap).
struct WrapLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
