import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
#if os(iOS)
import PhotosUI
#endif
#if os(macOS)
import AppKit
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

    @State private var kindFilter = "all"   // all · talking · text
    @ObservedObject private var vs = VideoSelect.shared
    @State private var cardFrames: [UUID: CGRect] = [:]
    @State private var marq: CGRect?
    @State private var marqOn: Bool?
    @State private var marqBase: Set<UUID> = []
    private var heads: [BTProject] {
        library.projects.filter { !$0.isDemo && (kindFilter == "all" || (kindFilter == "talking") == ($0.kind == .talkingHead)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("All videos").font(BT.font(isPhone ? 24 : 30, .bold))
                Spacer()
                BTSeg(options: [("all", "All"), ("talking", "Talking"), ("text", "Text")], selection: $kindFilter)
                Button("Select") { if vs.selecting { vs.done() } else { vs.selecting = true } }
                    .buttonStyle(BTButtonStyle(kind: vs.selecting ? .primary : .normal, small: true))
                    .help("Pick several videos to change their product or delete them (or drag a box over them)")
                    .frame(maxWidth: isPhone ? 210 : 260)
            }
            if isPhone {
                phoneAdd
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Drop your raw clips").font(BT.font(20, .bold))
                    Text("Drop one clip or a whole batch. Each one gets an AI rough cut (best take, no dead air, no ums), then you fine-tune it. Everything runs on your device: your videos never leave your iCloud.")
                        .font(BT.font(14)).foregroundStyle(BT.muted)
                }
                drop
            }
            sections
        }
        .onDisappear { VideoSelect.shared.done() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { library.importVideos(urls) }
        }
    }

    // MARK: iPhone: two big tap targets instead of a drag-and-drop box

    @ViewBuilder private var phoneAdd: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                PhotosPicker(selection: $photoItems, matching: .videos) {
                    Label("Add from Photos", systemImage: "photo.on.rectangle")
                        .font(BT.font(15, .bold)).foregroundStyle(BT.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: 12).fill(BT.accent))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onChange(of: photoItems) { loadPhotos() }
                Button { picking = true } label: {
                    Label("Files", systemImage: "folder")
                        .font(BT.font(15, .semibold)).foregroundStyle(BT.text)
                        .padding(.horizontal, 18).frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border2))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text("Pick one take or several. Each gets an AI rough cut: best take, no dead air, no ums.")
                .font(BT.font(12.5)).foregroundStyle(BT.muted).fixedSize(horizontal: false, vertical: true)
        }
        #endif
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
        let _ = { vs.visible = heads.map(\.id) }()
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
            .coordinateSpace(name: "vids")
            .onPreferenceChange(CardFramesKey.self) { cardFrames = $0 }
            .overlay(alignment: .topLeading) {
                if let r = marq {
                    RoundedRectangle(cornerRadius: 6).fill(BT.accent.opacity(0.10))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(BT.accent.opacity(0.75)))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
                }
            }
            #if os(macOS)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("vids"))
                .onChanged { v in
                    if marqOn == nil {
                        marqOn = !cardFrames.values.contains { $0.contains(v.startLocation) }
                        if marqOn == true {
                            let mods = !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
                            marqBase = (vs.selecting || mods) ? vs.selected : []
                            vs.selecting = true
                        }
                    }
                    guard marqOn == true else { return }
                    let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                                   width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                    marq = r
                    var sel = marqBase
                    for (id, f) in cardFrames where f.intersects(r) { sel.insert(id) }
                    vs.selected = sel
                }
                .onEnded { _ in marq = nil; marqOn = nil })
            #endif
        }
    }

    private func exportAll(_ list: [BTProject]) {
        exportingAll = "Exporting…"
        Pipeline.exportAll(list, library: library) { exportingAll = nil }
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

    private func approve(_ p: BTProject) { Pipeline.approve(p, library: library, open: open) }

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
                    if vs.selecting && !items.isEmpty {
                        let allIn = items.allSatisfy { vs.selected.contains($0.id) }
                        Button(allIn ? "Unselect these" : "Select these") {
                            if allIn { items.forEach { vs.selected.remove($0.id) } } else { items.forEach { vs.selected.insert($0.id) } }
                        }
                        .buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent)
                    }
                    trailing
                }
                if items.isEmpty, let empty {
                    Text(empty).font(BT.font(12)).foregroundStyle(BT.muted)
                } else {
                    LazyVGrid(columns: isPhone ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                                               : [GridItem(.adaptive(minimum: 330), spacing: 12)], spacing: 12) {
                        ForEach(items) { p in
                            Group {
                                if isPhone { PhoneVideoCard(project: p, buttons: buttons(p), open: { open(p.id) }) }
                                else { ProjectCard(project: p, buttons: buttons(p), open: { open(p.id) }) }
                            }
                                .background(GeometryReader { g in Color.clear.preference(key: CardFramesKey.self, value: [p.id: g.frame(in: .named("vids"))]) })
                        }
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
    @ObservedObject private var vs = VideoSelect.shared

    var body: some View {
        let picked = vs.selected.contains(project.id)
        return HStack(alignment: .top, spacing: 14) {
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
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(vs.selecting && picked ? BT.accent : BT.border, lineWidth: vs.selecting && picked ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if vs.selecting {
                ZStack {
                    Circle().fill(picked ? BT.accent : Color.black.opacity(0.3))
                    Circle().strokeBorder(picked ? BT.accent : BT.muted, lineWidth: 2)
                    if picked { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(BT.onAccent) }
                }
                .frame(width: 22, height: 22).padding(10).allowsHitTesting(false)
            } else {
            Button { confirmDelete = true } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(BT.muted).frame(width: 26, height: 26)
            }
            .buttonStyle(.plain).padding(6).accessibilityLabel("Delete project")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            #if os(macOS)
            let cmd = !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty
            #else
            let cmd = false
            #endif
            if vs.selecting || cmd { vs.selecting = true; vs.toggle(project.id); return }
            project.status == "ready" ? open() : Toast.shared.show("Still cutting… it opens when the AI cut is done")
        }
        .contextMenu { Button("Select") { vs.selecting = true; vs.toggle(project.id) } }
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

/// iPhone: a tall 9:16 video card, two per row. The bottom fades into a blurred, darkened copy of the
/// video (like App Store cards) and holds the title, product, length and the Approve button.
struct PhoneVideoCard: View {
    @EnvironmentObject var library: Library
    let project: BTProject
    let buttons: [(String, Bool, () -> Void)]
    let open: () -> Void
    @State private var confirmDelete = false
    @ObservedObject private var vs = VideoSelect.shared

    var body: some View {
        let picked = vs.selected.contains(project.id)
        let url = library.videoURL(project)
        let product = library.product(for: project)
        let main = buttons.first(where: { $0.1 }) ?? buttons.first
        return Color.clear
            .aspectRatio(9 / 16, contentMode: .fit)
            .overlay { VideoThumb(url: url) }
            .overlay(alignment: .bottom) {
                // App Store style: the picture itself, blurred and darkened, fading in toward the bottom
                // only the bottom third: the blur eases in from ~60% down, so the face stays clear
                VideoThumb(url: url)
                    .blur(radius: 12).saturation(1.2)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0.58), .init(color: .black, location: 0.78), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
                    .overlay(LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.55), .init(color: .black.opacity(0.35), location: 0.78), .init(color: .black.opacity(0.6), location: 1)], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 5) {
                    if let st = statusChip { Text(st.0).font(BT.font(10.5, .semibold)).foregroundStyle(st.1).lineLimit(1) }
                    Text(project.name).font(BT.font(13, .semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                    Text(product?.name ?? "No product").font(BT.font(11, .medium)).lineLimit(1)
                        .foregroundStyle(product == nil ? Color(red: 1, green: 0.76, blue: 0.48) : Color(red: 0.5, green: 0.88, blue: 0.71))
                    HStack(spacing: 6) {
                        Text(btTime(project.cutDuration)).font(BT.font(11, .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                        Spacer(minLength: 0)
                        if !vs.selecting, let b = main {
                            Button(action: b.2) {
                                Text(b.0).font(BT.font(12, .semibold)).lineLimit(1)
                                    .foregroundStyle(b.1 ? BT.onAccent : .white)
                                    .padding(.horizontal, 12).frame(height: 28)
                                    .background(Capsule().fill(b.1 ? BT.accent : Color.white.opacity(0.22)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(10)
                .environment(\.colorScheme, .dark)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(vs.selecting && picked ? BT.accent : Color.white.opacity(0.12), lineWidth: vs.selecting && picked ? 2.5 : 1))
            .overlay(alignment: .topTrailing) {
                if vs.selecting {
                    ZStack {
                        Circle().fill(picked ? BT.accent : Color.black.opacity(0.35))
                        Circle().strokeBorder(picked ? BT.accent : .white, lineWidth: 2)
                        if picked { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BT.onAccent) }
                    }
                    .frame(width: 24, height: 24).padding(9).allowsHitTesting(false)
                } else {
                    Button { confirmDelete = true } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 28, height: 28)
                            .btGlassCircle()
                    }
                    .buttonStyle(.plain).padding(7).accessibilityLabel("Delete project")
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20))
            .onTapGesture {
                if vs.selecting { vs.toggle(project.id); return }
                project.status == "ready" ? open() : Toast.shared.show("Still cutting… it opens when the AI cut is done")
            }
            .contextMenu { Button("Select") { vs.selecting = true; vs.toggle(project.id) } }
            .confirmationDialog("Delete \(project.name)?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { library.delete(project) }
            }
    }

    /// Cutting / waiting / upload state, shown above the title when there is one.
    private var statusChip: (String, Color)? {
        let green = Color(red: 0.5, green: 0.88, blue: 0.71), amber = Color(red: 1, green: 0.76, blue: 0.48)
        switch project.status {
        case "queued": return ("Waiting…", .white.opacity(0.8))
        case "cutting": return ("AI cut \(Int(project.progress * 100))%", green)
        case "error": return ("Couldn't cut", amber)
        case "stopped": return ("Stopped", amber)
        default: break
        }
        if project.stage == .exported {
            switch project.review.upload {
            case "drafted": return ("TikTok draft ✓", green)
            case "failed": return ("Upload failed", amber)
            default: return ("Waiting for the uploader", .white.opacity(0.8))
            }
        }
        return nil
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
