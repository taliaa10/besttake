import SwiftUI
#if os(macOS)
import AppKit
#endif
import UniformTypeIdentifiers
import AVFoundation

/// Text posts: clip library in sections + "Build a post" (artifact: #tpView + textposts.js).
struct TextPostsView: View {
    @EnvironmentObject var library: Library
    var open: (UUID) -> Void

    @State private var search = ""
    @State private var productFilter = ""        // "" = All products
    @ObservedObject private var tp = TPBuild.shared
    @State private var expanded: Set<String> = []          // sections opened with "Show all"
    @State private var gridWidth: CGFloat = 600
    @State private var tileFrames: [UUID: CGRect] = [:]
    @State private var marq: CGRect?
    @State private var marqOn: Bool?                       // nil = not decided yet for this drag
    @State private var marqBase: Set<UUID> = []
    @State private var newSectionName = ""
    @State private var askingNewSection = false
    @State private var uploadTarget: UUID?? = nil  // .some(nil) = Unsorted
    @State private var uploading = false
    @State private var making = false
    @AppStorage("tpLibMode") private var libMode = "sections"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            head
            if isPhone {
                VStack(alignment: .leading, spacing: 16) { libraryColumn; PostBuilder(open: open, shotMode: libMode == "shot") }
            } else {
                HStack(alignment: .top, spacing: 22) {
                    libraryColumn.frame(maxWidth: .infinity)
                    PostBuilder(open: open, shotMode: libMode == "shot").frame(width: 402)
                }
            }
        }
        .fileImporter(isPresented: $uploading, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { library.importClips(urls, section: uploadTarget ?? nil) }
        }
        .onAppear { runPendingDaily(); tp.library = library; refreshVisible() }
        .onDisappear { tp.setSelecting(false) }
        .onChange(of: visibleKey) { refreshVisible() }
        .onChange(of: HomeNav.shared.pendingDaily) { runPendingDaily() }
    }

    /// Today's "Make today's text posts" lands here and presses ✨ Make today's posts.
    /// Mac: the standard Open window, starting at Documents › BestTake Library Export.
    private func pickWebLibrary() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        panel.message = "Pick the “BestTake Library Export” folder (in Documents)"
        let docs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        let export = docs.appendingPathComponent("BestTake Library Export")
        panel.directoryURL = FileManager.default.fileExists(atPath: export.path) ? export : docs
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Toast.shared.show("Importing your clip library… (big libraries take a minute)")
        library.importWebLibrary(from: url) { msg in Toast.shared.show(msg) }
        #endif
    }

    private func runPendingDaily() {
        guard HomeNav.shared.pendingDaily else { return }
        HomeNav.shared.pendingDaily = false
        makeDaily()
    }

    private func makeDaily() {
        if library.settings.tpDailyProduct.isEmpty && library.settings.tpDailyN <= 1 && library.settings.fwDaily.isEmpty { openDaily() }
        else { makeToday(library.settings.tpDailyN, library.settings.tpDailyProduct) }
    }

    private var head: some View {
        Group {
            if isPhone {
                // iPhone: title, then one full-width Make button with its options button beside it
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Text posts").font(BT.font(24, .bold))
                        Text("Pick a framework, shuffle clips and text, make the video, then fine-tune it on the timeline.")
                            .font(BT.font(13.5)).foregroundStyle(BT.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Button { makeDaily() } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles").font(.system(size: 16, weight: .semibold))
                                Text(making ? "Making…" : "Make today's posts").font(BT.font(15, .bold)).lineLimit(1).fixedSize()
                            }
                            .foregroundStyle(BT.onAccent)
                            .padding(.horizontal, 18).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 12).fill(BT.accent))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(making)
                        Button { openDaily() } label: {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border2))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Make today's posts options")
                        Spacer(minLength: 0)
                    }
                }
            } else {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Text posts").font(BT.font(30, .bold))
                        Text("Pick a framework, shuffle clips and text, make the video, then fine-tune it on the timeline.")
                            .font(BT.font(14)).foregroundStyle(BT.muted)
                    }
                    Spacer()
                    HStack(spacing: 1) {
                        Button { makeDaily() } label: { Text(making ? "Making…" : "✨ Make today's posts") }
                            .buttonStyle(BTButtonStyle(kind: .primary))
                            .help("One draft per framework in your daily lineup")
                            .disabled(making)
                        Button("▾") { openDaily() }.buttonStyle(BTButtonStyle(kind: .primary))
                            .help("Change how many, product, lineup").accessibilityLabel("Make today's posts options")
                    }
                }
            }
        }
    }


    // MARK: Library

    private var libraryColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            tools
            if libMode == "shot" {
                shotCard(nil)
                ForEach(BTShot.all) { shotCard($0) }
            } else {
                sectionCard(nil, name: "Unsorted", hint: "Drop all your clips here, sort them later", color: 0x8A8A93,
                            empty: "Drop all your clips here, then drag each one into a section below", dashed: true)
                ForEach(library.textLib.sections) { s in
                    sectionCard(s.id, name: s.name, hint: s.hint, color: s.colorHex, empty: "Drop clips here, or drag them in from Unsorted", dashed: false)
                }
            }
        }
        .coordinateSpace(name: "tplib")
        .onPreferenceChange(TileFramesKey.self) { tileFrames = $0 }
        .overlay(alignment: .topLeading) {
            if let r = marq {
                RoundedRectangle(cornerRadius: 6).fill(BT.accent.opacity(0.10))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(BT.accent.opacity(0.75), lineWidth: 1))
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
            }
        }
        #if os(macOS)
        .contentShape(Rectangle())
        .gesture(marquee)
        #endif
    }

    /// Mac: press on an empty spot in the library and drag a box over clips (artifact: marqueeStart/Move/End).
    private var marquee: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("tplib"))
            .onChanged { v in
                if marqOn == nil {
                    marqOn = !tileFrames.values.contains { $0.insetBy(dx: 0, dy: -4).contains(v.startLocation) }
                    if marqOn == true {
                        #if os(macOS)
                        let mods = !NSEvent.modifierFlags.intersection([.shift, .command, .control]).isEmpty
                        #else
                        let mods = false
                        #endif
                        marqBase = (tp.selecting || mods) ? tp.selected : []
                        if !tp.selecting { tp.selecting = true }
                    }
                }
                guard marqOn == true else { return }
                let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                               width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                marq = r
                var sel = marqBase
                for (id, f) in tileFrames where f.intersects(r) { sel.insert(id) }
                tp.selected = sel
            }
            .onEnded { _ in marq = nil; marqOn = nil }
    }

    /// Clip click: select when selecting (Shift = range, ⌘/Shift starts selecting), else add it to Build a post.
    private func tapClip(_ c: BTLibraryClip) {
        #if os(macOS)
        let f = NSEvent.modifierFlags
        let shift = f.contains(.shift), cmd = f.contains(.command) || f.contains(.control)
        #else
        let shift = false, cmd = false
        #endif
        if tp.selecting { tp.toggleChosen(c.id, range: shift) }
        else if cmd || shift { tp.selecting = true; tp.toggleChosen(c.id, range: shift) }
        else { tp.addPick(c) }
    }

    private var visibleKey: String {
        "\(search)|\(productFilter)|\(libMode)|\(library.textLib.clips.map { "\($0.id)\($0.sectionID?.uuidString ?? "")\($0.starred)\($0.productKey ?? "")" }.joined())"
    }
    private func refreshVisible() {
        tp.visible = libMode == "shot"
            ? ([nil] + BTShot.all.map { Optional($0) }).flatMap { shotClips($0) }.map(\.id)
            : (visibleClips(in: .some(nil)) + library.textLib.sections.flatMap { visibleClips(in: $0.id) }).map(\.id)
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Search clips", text: $search).btField().frame(maxWidth: 220)
                BTSelect(options: [("", "All products")] + library.settings.products.map { ($0.key, $0.name) }, selection: $productFilter, height: 34).frame(maxWidth: 200)
                BTSelect(options: [("sections", "View: My sections"), ("shot", "View: Shot types (beta)")], selection: $libMode, height: 34).frame(maxWidth: 210)
                Spacer(minLength: 0)
                if !isPhone {
                    Button("Select") { tp.setSelecting(!tp.selecting) }.buttonStyle(BTButtonStyle(kind: tp.selecting ? .primary : .normal, small: true))
                        .help("Select several clips (or drag a box over them)")
                    Button("+ New section") { newSection() }.buttonStyle(BTButtonStyle(small: true))
                    Button("Import from web app") { pickWebLibrary() }.buttonStyle(BTButtonStyle(small: true))
                        .help("Pick Documents › BestTake Library Export (made by Export to native app in the web app)")
                }
            }
            if isPhone {
                HStack(spacing: 8) {
                    Spacer()
                    Button("Select") { tp.setSelecting(!tp.selecting) }.buttonStyle(BTButtonStyle(kind: tp.selecting ? .primary : .normal, small: true))
                    Button("+ New section") { newSection() }.buttonStyle(BTButtonStyle(small: true))
                }
            }
            if libMode == "shot" {
                (Text("Shot types are just tags on your clips. Your sections aren't changed. Switch back to ") + Text("My sections").bold() + Text(" anytime and everything is where you left it."))
                    .font(BT.font(12)).foregroundStyle(BT.muted)
                    .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
            }
        }
    }

    private func visibleClips(in section: UUID??) -> [BTLibraryClip] {
        library.textLib.clips.filter { c in
            (c.sectionID == (section ?? nil)) &&
            (productFilter.isEmpty || c.productKey == productFilter || c.productKey == nil) &&
            (search.isEmpty || (c.name ?? c.file).localizedCaseInsensitiveContains(search) || (library.settings.products.first { $0.key == c.productKey }?.name.localizedCaseInsensitiveContains(search) ?? false))
        }
        .sorted { ($0.starred ? 0 : 1, $0.added) < ($1.starred ? 0 : 1, $1.added) }
    }

    private func sectionCard(_ id: UUID?, name: String, hint: String, color: UInt32, empty: String, dashed: Bool) -> some View {
        let clips = visibleClips(in: .some(id))
        let key = id?.uuidString ?? "unsorted"
        let sec = id.flatMap { i in library.textLib.sections.first { $0.id == i } }
        let used = sec.map { s in BTFramework.all.contains { $0.slots.contains { $0.section == s.key } } } ?? true
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: color)).frame(width: 9, height: 9)
                Text(name).font(BT.font(15, .bold))
                    .onTapGesture(count: 2) { if let sec { rename(sec) } }
                    .help(sec == nil ? "" : "Double-click to rename")
                if !isPhone { Text(hint).font(BT.font(13)).foregroundStyle(BT.muted).lineLimit(1) }
                Spacer(minLength: 4)
                moreLink(key, clips.count)
                countLabel(clips)
                Button("Upload") { uploadTarget = .some(id); uploading = true }
                    .buttonStyle(BTButtonStyle(kind: id == nil ? .primary : .normal, small: true))
                if let sec, !used {
                    Button("Delete") { deleteSection(sec) }.buttonStyle(BTButtonStyle(kind: .danger, small: true))
                }
            }
            if clips.isEmpty {
                Text(empty).font(BT.font(13)).foregroundStyle(BT.dim).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BT.border2, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            } else {
                clipGrid(clips, key: key)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x18181D)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(dashed ? BT.border2 : BT.border, style: StrokeStyle(lineWidth: 1, dash: dashed ? [5, 4] : [])))
        .onDrop(of: [.movie, .fileURL, .text], isTargeted: nil) { providers in
            handleDrop(providers, into: id)
        }
    }

    /// "★ 2 · 15 clips"
    private func countLabel(_ clips: [BTLibraryClip]) -> some View {
        let fav = clips.filter(\.starred).count
        return (fav > 0 ? Text("★ \(fav)").foregroundColor(Color(hex: 0xFFC94D)) + Text(" · ") : Text(""))
            + Text("\(clips.count) clip\(clips.count == 1 ? "" : "s")")
    }

    private let tileMin: CGFloat = 96, tileGap: CGFloat = 10
    private var perRow: Int { max(1, Int((gridWidth + tileGap) / (tileMin + tileGap))) }

    /// "Show all 15" / "Show less" (each section shows 2 rows until opened)
    @ViewBuilder private func moreLink(_ key: String, _ n: Int) -> some View {
        if n > perRow * 2 {
            Button(expanded.contains(key) ? "Show less" : "Show all \(n)") {
                if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
            }
            .buttonStyle(.plain).font(BT.font(12, .semibold)).foregroundStyle(BT.accent).underline()
            .help(expanded.contains(key) ? "" : "\(n - perRow * 2) more")
        }
    }

    private func clipGrid(_ clips: [BTLibraryClip], key: String) -> some View {
        let open = expanded.contains(key)
        let shown = open ? clips : Array(clips.prefix(perRow * 2))
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: tileMin), spacing: tileGap)], spacing: 12) {
            ForEach(shown) { c in
                ClipTile(clip: c, shotMode: libMode == "shot") { tapClip(c) }
                    .opacity(1)
                    .onDrag { NSItemProvider(object: c.id.uuidString as NSString) }
                    .contextMenu { tileMenu(c) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        .mask {
            if !open && clips.count > shown.count {
                LinearGradient(stops: [.init(color: .black, location: 0.82), .init(color: .black.opacity(0.15), location: 1)], startPoint: .top, endPoint: .bottom)
            } else { Rectangle() }
        }
    }

    @ViewBuilder private func tileMenu(_ c: BTLibraryClip) -> some View {
        Button(tp.selecting ? (tp.selected.contains(c.id) ? "Deselect" : "Select") : "Select") {
            tp.selecting = true; tp.toggleChosen(c.id)
        }
        Button("Preview") { tp.openPreview(c.id) }
        Button(c.starred ? "Unstar" : "★ Star") { update(c) { $0.starred.toggle() } }
        Menu("Move to") {
            Button("Unsorted") { update(c) { $0.sectionID = nil } }
            ForEach(library.textLib.sections) { s in Button(s.name) { update(c) { $0.sectionID = s.id } } }
        }
        Menu("Shot type") {
            Button("None") { update(c) { $0.shot = nil } }
            ForEach(BTShot.all) { sh in Button((c.shot == sh.id ? "✓ " : "") + sh.name) { update(c) { $0.shot = sh.id } } }
        }
        Menu("Product") {
            Button("No product") { update(c) { $0.productKey = nil } }
            ForEach(library.settings.products) { p in Button(p.name) { update(c) { $0.productKey = p.key } } }
        }
        Button("Remove", role: .destructive) {
            let id = c.id
            library.textLib.clips.removeAll { $0.id == id }
            tp.picks = tp.picks.map { $0.filter { $0 != id } }
        }
    }

    private func rename(_ sec: BTClipSection) {
        Modals.shared.ask = Modals.Ask(title: "Rename “\(sec.name)”", field: sec.name, yes: "Rename") { t in
            let n = String(t.trimmingCharacters(in: .whitespaces).prefix(40))
            if !n.isEmpty, let i = library.textLib.sections.firstIndex(where: { $0.id == sec.id }) { library.textLib.sections[i].name = n }
        }
    }
    private func deleteSection(_ sec: BTClipSection) {
        if library.textLib.clips.contains(where: { $0.sectionID == sec.id }) { Toast.shared.show("Move or remove its clips first"); return }
        library.textLib.sections.removeAll { $0.id == sec.id }
    }

    private func shotClips(_ shot: BTShot?) -> [BTLibraryClip] {
        library.textLib.clips.filter { c in
            c.shot == shot?.id && (productFilter.isEmpty || c.productKey == productFilter || c.productKey == nil) &&
            (search.isEmpty || (c.name ?? c.file).localizedCaseInsensitiveContains(search))
        }.sorted { ($0.starred ? 0 : 1, $0.added) < ($1.starred ? 0 : 1, $1.added) }
    }

    /// Shot types view: the same clips grouped by their shot tag (drop a clip here to tag it).
    private func shotCard(_ shot: BTShot?) -> some View {
        let clips = shotClips(shot)
        let key = "shot:" + (shot?.id ?? "none")
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: shot?.color ?? 0x8A8A93)).frame(width: 9, height: 9)
                Text(shot?.name ?? "No shot type yet").font(BT.font(15, .bold))
                if !isPhone { Text(shot?.hint ?? "Drag clips onto a shot type to tag them").font(BT.font(13)).foregroundStyle(BT.muted).lineLimit(1) }
                Spacer(minLength: 4)
                moreLink(key, clips.count)
                countLabel(clips)
            }
            if clips.isEmpty {
                Text("Drag clips here to tag them with this shot type").font(BT.font(13)).foregroundStyle(BT.dim)
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BT.border2, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            } else {
                clipGrid(clips, key: key)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x18181D)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BT.border, lineWidth: 1))
        .onDrop(of: [.text], isTargeted: nil) { providers in
            for pr in providers {
                _ = pr.loadObject(ofClass: NSString.self) { s, _ in
                    guard let s = s as? String, let id = UUID(uuidString: s) else { return }
                    DispatchQueue.main.async {
                        let ids = TPBuild.shared.selected.contains(id) && TPBuild.shared.selected.count > 1 ? TPBuild.shared.selected : [id]
                        for i in library.textLib.clips.indices where ids.contains(library.textLib.clips[i].id) { library.textLib.clips[i].shot = shot?.id }
                    }
                }
            }
            return true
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
                        let tp = TPBuild.shared
                        if tp.selected.contains(id) && tp.selected.count > 1 {   // dragging one selected clip moves them all
                            let n = tp.selected.count
                            for i in library.textLib.clips.indices where tp.selected.contains(library.textLib.clips[i].id) { library.textLib.clips[i].sectionID = section }
                            tp.picks = tp.picks.map { $0.filter { !tp.selected.contains($0) } }
                            tp.selected = []
                            Toast.shared.show("Moved \(n) clips to \(section.flatMap { s in library.textLib.sections.first { $0.id == s }?.name } ?? "Unsorted")")
                        } else if let i = library.textLib.clips.firstIndex(where: { $0.id == id }) { library.textLib.clips[i].sectionID = section }
                    }
                }
            }
        }
        return true
    }

    private func newSection() {
        Modals.shared.ask = Modals.Ask(title: "Name the new section", field: "e.g. Car selfies", yes: "Add") { t in
            let n = t.trimmingCharacters(in: .whitespaces)
            if !n.isEmpty { library.textLib.sections.append(BTClipSection(key: n.lowercased(), name: n, hint: "", colorHex: 0x4C8DFF)) }
        }
    }

    private func openDaily() {
        Modals.shared.dailyGo = { n, prod in makeToday(n, prod) }
        Modals.shared.daily = true
    }

    /// ✨ Make today's posts: the daily lineup, then open the first one (Approve & next walks through the rest).
    private func makeToday(_ n: Int, _ product: String) {
        making = true
        let box = ProgressBox.shared
        box.start("Making post 1 of \(n)")
        Task { @MainActor in
            let r = await DailyMaker.make(count: max(1, n), productKey: product, library: library, shotMode: libMode == "shot")
            making = false
            if let first = r.made.first, !box.minimized {
                box.close()
                Toast.shared.show((r.made.count == 1 ? "Post ready: review it, then Approve" : "\(r.made.count) posts ready. Approve & next takes you through them") + (r.skipped.isEmpty ? "" : " (skipped: \(r.skipped.joined(separator: ", ")))"))
                open(first)
            } else if !r.made.isEmpty {
                box.done("Made \(r.made.count) post\(r.made.count == 1 ? "" : "s")", "They’re on the home screen, waiting for review. Open each one to tweak it, then Approve." + (r.skipped.isEmpty ? "" : " Skipped: \(r.skipped.joined(separator: ", ")).")); box.showHome = true
            } else {
                box.done("Made 0 posts", "Nothing was made. Add clips to your sections first.")
            }
        }
    }
}

/// One post to make: the clips and the line of text for each slot.
struct PostBuild {
    var framework: BTFramework
    var slots: [[BTLibraryClip]]
    var texts: [String]
    var productKey: String?
    var caption: String
    var sound: String
    var style = "outline"
    var linkName = ""
}

/// Clip pools for a slot (artifact: poolFor): product, shot type or section, ★ first, spread across a batch.
enum ClipPool {
    static func pool(_ sl: BTFramework.Slot, product: String, library: Library, avoid: Set<UUID> = [], shotMode: Bool = false) -> [BTLibraryClip] {
        let ok: (BTLibraryClip) -> Bool = { product.isEmpty || $0.productKey == nil || $0.productKey == product }
        var pool: [BTLibraryClip] = shotMode ? library.textLib.clips.filter { $0.shot == sl.shot && sl.shot != nil && ok($0) } : []
        if pool.isEmpty {
            let sec = library.textLib.sections.first { $0.key == sl.section }
            pool = library.textLib.clips.filter { $0.sectionID != nil && $0.sectionID == sec?.id && ok($0) }
        }
        if library.settings.tpStarFirst { let fav = pool.filter(\.starred); if !fav.isEmpty { pool = fav } }
        let L = library.settings.learn.off ? nil : Learning.posts(library.settings.learn)
        if let L, !L.avoid.isEmpty { let k = pool.filter { $0.starred || !L.avoid.contains($0.id.uuidString) }; if !k.isEmpty { pool = k } }   // clips you keep taking out (a star overrides)
        if !avoid.isEmpty { let fresh = pool.filter { !avoid.contains($0.id) }; if !fresh.isEmpty { pool = fresh } }
        return pool
    }

    /// Picks clips you keep adding more often (artifact: wpick).
    static func pick(_ pool: [BTLibraryClip], library: Library) -> BTLibraryClip? {
        guard !pool.isEmpty else { return nil }
        if library.settings.learn.off { return pool.randomElement() }
        let L = Learning.posts(library.settings.learn)
        let w = pool.map { L.weight($0.id.uuidString) }
        var r = Double.random(in: 0..<max(0.0001, w.reduce(0, +)))
        for (i, x) in w.enumerated() { r -= x; if r <= 0 { return pool[i] } }
        return pool.last
    }

    static func fill(_ s: String, _ vals: [String: String]) -> String {
        var out = s
        for f in BTFramework.fills { out = out.replacingOccurrences(of: "{\(f.key)}", with: vals[f.key] ?? f.opts[0]) }
        return out
    }

    static func usedKeys(_ fw: BTFramework) -> [String] {
        BTFramework.fills.map(\.key).filter { k in fw.name.contains("{\(k)}") || fw.slots.contains { $0.lines.joined().contains("{\(k)}") } }
    }

    /// The framework's own sound if it wasn't used today, else the one you've gone longest without (artifact: pickSound).
    static func pickSound(_ fw: BTFramework, used: Set<String>, library: Library) -> BTTikTokSound? {
        let lib = library.settings.tpSounds, last = library.settings.tpSoundLast
        guard !lib.isEmpty else { return nil }
        if let f = BTTikTokSound.forFramework[fw.id], let s = lib.first(where: { $0.id == f }), !used.contains(f),
           Date().timeIntervalSince(last[f] ?? .distantPast) > 20 * 3600 { return s }
        let free = lib.filter { !used.contains($0.id) }, pool = free.isEmpty ? lib : free
        let oldest = pool.map { last[$0.id] ?? .distantPast }.min() ?? .distantPast
        return pool.filter { (last[$0.id] ?? .distantPast).timeIntervalSince(oldest) < 3600 }.randomElement()
    }
}

/// "Build a post" panel (artifact: renderBuilder).
struct PostBuilder: View {
    @EnvironmentObject var library: Library
    var open: (UUID) -> Void
    var shotMode = false

    @State private var fwID = BTFramework.all.first?.id ?? ""
    @State private var fills: [String: String] = [:]
    @State private var productKey = ""
    @ObservedObject private var tp = TPBuild.shared
    private var picks: [[UUID]] { get { tp.picks } nonmutating set { tp.picks = newValue } }
    @State private var texts: [String] = []
    @State private var lineIdx: [Int] = []
    @State private var caption = ""
    @State private var captionIndex = 0
    @State private var soundID = ""
    @State private var addingSound = false
    @State private var newSoundName = ""
    @State private var newSoundURL = ""
    @State private var making = false

    private var fw: BTFramework? { BTFramework.all.first { $0.id == fwID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Build a post").font(BT.font(18, .bold))
            label("Framework") {
                BTSelect(options: BTFramework.all.map { ($0.id, $0.name.replacingOccurrences(of: "{celeb}", with: "[celeb]")) }, selection: $fwID)
                    .onChange(of: fwID) { reset() }
            }
            HStack(spacing: 4) {
                if let note = fw?.note { Text(note).font(BT.font(12)).foregroundStyle(BT.muted) ; Text("·").foregroundStyle(BT.muted) }
                Button("Trakr copy") { Modals.shared.showTrakr() }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline()
            }
            fillPickers
            label("Product") {
                BTSelect(options: [("", library.settings.products.isEmpty ? "No products yet" : "Any product")] + library.settings.products.map { ($0.key, "\($0.name) (\($0.brand))") }, selection: $productKey)
            }
            if let fw {
                ForEach(Array(fw.slots.enumerated()), id: \.offset) { i, slot in slotCard(i, slot) }
            }
            label("TikTok caption", trailing: (fw?.captions?.count ?? 0) > 1 ? AnyView(Button("Next caption") { nextCaption() }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline()) : nil) {
                TextField("Caption for TikTok (optional)", text: $caption, axis: .vertical).lineLimit(2...4).btInput(multiline: true)
            }
            soundField
            label("Text style") {
                StyleChips(current: library.settings.tpStyle) { library.settings.tpStyle = $0.style }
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
        .onAppear { tp.library = library; if picks.count != (fw?.slots.count ?? 0) { reset() } else { tp.slots = fw?.slots ?? [] } }

    }

    private func label<C: View>(_ t: String, trailing: AnyView? = nil, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(t).font(BT.font(13)).foregroundStyle(BT.muted); Spacer(); trailing }
            c()
        }
    }

    /// Fresh post for the framework (artifact: resetPost): first line of each slot, first caption, its sound.
    private func reset() {
        guard let fw else { return }
        picks = fw.slots.map { _ in [] }
        tp.slots = fw.slots; tp.armed = -1
        fills = [:]; for k in ClipPool.usedKeys(fw) { fills[k] = BTFramework.fills.first { $0.key == k }?.opts.first }
        lineIdx = fw.slots.map { _ in 0 }
        texts = fw.slots.map { $0.lines.first.map { ClipPool.fill($0, fills) } ?? "" }
        caption = fw.captions?.first ?? ""
        captionIndex = 1
        let f = BTTikTokSound.forFramework[fw.id] ?? ""
        soundID = library.settings.tpSounds.contains { $0.id == f } ? f : ""
    }

    @ViewBuilder private var fillPickers: some View {
        if let fw {
            let used = ClipPool.usedKeys(fw)
            if !used.isEmpty {
                HStack(spacing: 8) {
                    ForEach(used, id: \.self) { k in
                        let f = BTFramework.fills.first { $0.key == k }!
                        VStack(alignment: .leading, spacing: 4) {
                            Text(f.label).font(BT.font(12)).foregroundStyle(BT.muted)
                            BTSelect(options: f.opts.map { ($0, $0) }, selection: Binding(get: { fills[k] ?? f.opts[0] }, set: { v in
                                fills[k] = v
                                texts = fw.slots.enumerated().map { i, sl in sl.lines.isEmpty ? texts[i] : ClipPool.fill(sl.lines[min(lineIdx[i], sl.lines.count - 1)], fills) }
                            }))
                        }
                    }
                }
            }
        }
    }

    private func clip(_ id: UUID) -> BTLibraryClip? { library.textLib.clips.first { $0.id == id } }
    private func sectionOf(_ sl: BTFramework.Slot) -> BTClipSection? { library.textLib.sections.first { $0.key == sl.section } }

    private func slotCard(_ i: Int, _ slot: BTFramework.Slot) -> some View {
        let sec = sectionOf(slot)
        let shot = shotMode ? BTShot.all.first { $0.id == slot.shot } : nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(i + 1)").font(BT.font(11, .bold)).foregroundStyle(BT.onAccent).frame(width: 19, height: 19)
                    .background(Circle().fill(Color(hex: shot?.color ?? sec?.colorHex ?? 0x8A8A93)))
                Text(slot.name).font(BT.font(14, .bold))
                Text(shot?.name ?? sec?.name ?? slot.section).font(BT.font(13)).foregroundStyle(BT.muted).help("Clips come from here")
            }
            HStack(spacing: 6) {
                if slot.lines.count > 1 { Button("New text") { nextText(i) }.buttonStyle(BTButtonStyle(small: true)).help("Next saved line for this framework") }
                TrakrButton(kind: "post_text", brand: library.settings.products.first { $0.key == productKey }?.brand ?? "", title: "Post text from Trakr", small: true, label: "Pick copy") { it in
                    let bl = it.blocks
                    if bl.count <= 1 { if texts.indices.contains(i) { texts[i] = it.copyText.trimmingCharacters(in: .whitespacesAndNewlines) } }
                    else {
                        let n = texts.count
                        for j in 0..<n { texts[j] = j < n - 1 ? (bl.indices.contains(j) ? bl[j] : "") : bl.dropFirst(j).joined(separator: "\n\n") }
                        Toast.shared.show("Filled \(min(bl.count, n)) sections from \(bl.count) copy blocks")
                    }
                }
                .help("Pick post text from your Trakr Copy Vault")
                Button("Shuffle") { shuffleSlot(i) }.buttonStyle(BTButtonStyle(small: true))
            }
            WrapLayout(spacing: 6) {
                ForEach(picks.indices.contains(i) ? picks[i] : [], id: \.self) { id in
                    if let c = clip(id) {
                        Button { picks[i].removeAll { $0 == id } } label: {
                            VideoThumb(url: library.clipURL(c)).frame(width: 60, height: 92).clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .bottomTrailing) { Text(btTime(c.duration)).font(BT.font(10, .semibold)).padding(.horizontal, 3).background(Color.black.opacity(0.6)).padding(3) }
                        }
                        .buttonStyle(.plain).help("Click to take it out")
                    }
                }
                addMenu(i, slot)
            }
            TextField("Text on screen (\(slot.hint ?? ""))", text: Binding(get: { texts.indices.contains(i) ? texts[i] : "" }, set: { if texts.indices.contains(i) { texts[i] = $0 } }), axis: .vertical)
                .lineLimit(2...3).btInput(multiline: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(BT.border))
    }

    /// The + tile: arm this step, then click any clip from any section to add it here (artifact .tpadd).
    private func addMenu(_ i: Int, _ slot: BTFramework.Slot) -> some View {
        let on = tp.armed == i
        return Button {
            tp.armed = on ? -1 : i
            if tp.armed == i { Toast.shared.show("\(isPhone ? "Tap" : "Click") any clip to add it to \(slot.name)") }
        } label: {
            Text("+").font(BT.font(18)).foregroundStyle(on ? BT.accent : BT.dim).frame(width: 60, height: 92)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? BT.accent.opacity(0.1) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? BT.accent : BT.border2, style: StrokeStyle(lineWidth: on ? 1.5 : 1, dash: on ? [] : [4, 4])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Now click any clip, from any section, to add it here (tap again to cancel)" : "Click clips in \(sectionOf(slot)?.name ?? "this section") to add them, or tap here to add a clip from any section")
    }

    @ViewBuilder private var soundField: some View {
        let lib = library.settings.tpSounds
        let cur = lib.first { $0.id == soundID }
        label("Sound to use", trailing: AnyView(Button("Next sound") { nextSound() }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline())) {
            HStack(spacing: 6) {
                BTSelect(options: [("", "No sound note")] + lib.map { ($0.id, $0.name) } + [("__add", "＋ Add a sound…")],
                         selection: Binding(get: { soundID }, set: { v in if v == "__add" { addingSound = true } else { soundID = v } }))
                if let cur, let u = URL(string: cur.url.isEmpty ? cur.video : cur.url), u.scheme == "https" {
                    Link("↗", destination: u).buttonStyle(BTButtonStyle(small: true))
                }
            }
            if addingSound {
                VStack(spacing: 6) {
                    TextField("Sound name, e.g. Dance For You · bry", text: $newSoundName).btField()
                    TextField("TikTok sound link (optional)", text: $newSoundURL).btField()
                    HStack {
                        Spacer()
                        Button("Cancel") { addingSound = false }.buttonStyle(BTButtonStyle(small: true))
                        Button("Add sound") {
                            let n = newSoundName.trimmingCharacters(in: .whitespaces)
                            guard !n.isEmpty else { return }
                            let s = BTTikTokSound(id: UUID().uuidString, name: n, url: newSoundURL.trimmingCharacters(in: .whitespaces))
                            library.settings.tpSounds.append(s); soundID = s.id
                            newSoundName = ""; newSoundURL = ""; addingSound = false
                        }
                        .buttonStyle(BTButtonStyle(kind: .primary, small: true))
                    }
                }
            }
            Text(cur.map { $0.note.isEmpty ? "Pick the TikTok sound you’ll add when you post." : "Worked on \($0.note) · \(SoundNoteMenu.ago(library.settings.tpSoundLast[$0.id]))" } ?? "Pick the TikTok sound you’ll add when you post.")
                .font(BT.font(12)).foregroundStyle(BT.muted)
        }
    }

    private func nextSound() {
        let lib = library.settings.tpSounds
        guard !lib.isEmpty else { return }
        let last = library.settings.tpSoundLast
        let sorted = lib.sorted { (last[$0.id] ?? .distantPast) < (last[$1.id] ?? .distantPast) }
        let i = sorted.firstIndex { $0.id == soundID }.map { ($0 + 1) % sorted.count } ?? 0
        soundID = sorted[i].id
    }

    private func nextText(_ i: Int) {
        guard let sl = fw?.slots[i], !sl.lines.isEmpty else { Toast.shared.show("No saved lines for this one. Use Pick copy or type your own."); return }
        lineIdx[i] = (lineIdx[i] + 1) % sl.lines.count
        texts[i] = ClipPool.fill(sl.lines[lineIdx[i]], fills)
    }

    /// Keep however many clips you already had there (1 if none), just swap which ones (artifact: shuffleSlot).
    private func shuffleSlot(_ i: Int, quiet: Bool = false) {
        guard let sl = fw?.slots[i] else { return }
        let pool = ClipPool.pool(sl, product: productKey, library: library, shotMode: shotMode)
        guard !pool.isEmpty else { if !quiet { Toast.shared.show("No clips for \(sl.name) yet") }; return }
        let n = min(pool.count, max(1, picks[i].count))
        let fresh = pool.filter { !picks[i].contains($0.id) }.shuffled(), rest = pool.filter { picks[i].contains($0.id) }.shuffled()
        picks[i] = Array((fresh + rest).prefix(n)).map(\.id)
    }

    private var total: Double { picks.flatMap { $0 }.compactMap { clip($0)?.duration }.reduce(0, +) }

    private func nextCaption() {
        guard let caps = fw?.captions, !caps.isEmpty else { return }
        caption = ClipPool.fill(caps[captionIndex % caps.count], fills)
        captionIndex += 1
    }

    private func shuffleAll() {
        guard let fw else { return }
        for (i, slot) in fw.slots.enumerated() {
            shuffleSlot(i, quiet: true)
            if !slot.lines.isEmpty { lineIdx[i] = Int.random(in: 0..<slot.lines.count); texts[i] = ClipPool.fill(slot.lines[lineIdx[i]], fills) }
        }
        if caption.isEmpty { nextCaption() }
    }

    private func make() {
        guard let fw else { return }
        let slots = picks.map { $0.compactMap(clip) }
        guard slots.contains(where: { !$0.isEmpty }) else { Toast.shared.show("Pick some clips first: tap + on a section, or hit Shuffle all"); return }
        making = true
        let snd = library.settings.tpSounds.first { $0.id == soundID }
        if let snd { library.settings.tpSoundLast[snd.id] = Date() }
        let build = PostBuild(framework: fw, slots: slots, texts: texts, productKey: productKey.isEmpty ? nil : productKey,
                              caption: caption, sound: snd?.name ?? "", style: library.settings.tpStyle)
        let box = ProgressBox.shared
        box.start("Making your text post", "Stitching your clips into one 1080 × 1920 video…")
        Task { @MainActor in
            do {
                let p = try await VideoMaker.make(build, library: library)
                box.step(nil, "Opening it in the editor…", 0.97)
                making = false
                box.close()
                reset(); open(p.id); Toast.shared.show("Text post ready: drag, trim, add sounds, then Approve")
            } catch {
                making = false
                box.done("Couldn’t make the video", error.localizedDescription)
            }
        }
    }
}

/// ✨ Make today's posts (artifact: makeDaily): the daily lineup, one framework after another.
enum DailyMaker {
    static let defaults: [String: Int] = ["not_lying": 2, "thank_you": 1, "pov": 1, "hype": 1, "stock": 1, "regret": 1, "car": 1, "holiday": 1, "oneoff": 1, "runway": 0]

    static func daily(_ s: BTSettings) -> [String: Int] { defaults.merging(s.fwDaily) { $1 } }

    /// One of each framework, then seconds, so a small number still spreads across frameworks.
    static func lineup(_ s: BTSettings) -> [BTFramework] {
        let d = daily(s), mx = d.values.max() ?? 0
        var out: [BTFramework] = []
        for r in 0..<max(0, mx) { for fw in BTFramework.all where fw.id != "classic" && (d[fw.id] ?? 0) > r { out.append(fw) } }
        return out
    }

    @MainActor
    static func make(count: Int, productKey: String, library: Library, shotMode: Bool) async -> (made: [UUID], skipped: [String]) {
        let order = lineup(library.settings)
        guard !order.isEmpty else { return ([], []) }
        let plan = (0..<count).map { order[$0 % order.count] }
        var used = Set<UUID>(), usedSnd = Set<String>(), made: [UUID] = [], skipped: [String] = []
        let btns = library.settings.tpDailyBtns.filter { !$0.isEmpty }.shuffled()
        var celebs = (BTFramework.fills.first { $0.key == "celeb" }?.opts ?? []).shuffled(), ci = 0
        if celebs.isEmpty { celebs = [""] }
        let box = ProgressBox.shared
        for (i, fw) in plan.enumerated() {
            if box.cancelled { break }
            box.step("Making post \(i + 1) of \(plan.count)", "\(fw.name.replacingOccurrences(of: "{celeb}", with: "[celeb]")): stitching the clips…", Double(i) / Double(plan.count))
            let slots: [[BTLibraryClip]] = fw.slots.map { sl in
                let pool = ClipPool.pool(sl, product: productKey, library: library, avoid: used, shotMode: shotMode)
                guard let c = ClipPool.pick(pool, library: library) else { return [] }
                used.insert(c.id); return [c]
            }
            if slots.first?.isEmpty ?? true {
                let nm = fw.name.replacingOccurrences(of: "{celeb}", with: "[celeb]")
                skipped.append(nm); box.addLog("\(nm): skipped, no clips for \(fw.slots[0].name)\n"); continue
            }
            var vals: [String: String] = [:]
            for k in ClipPool.usedKeys(fw) { vals[k] = k == "celeb" ? celebs[ci % celebs.count] : BTFramework.fills.first { $0.key == k }?.opts.randomElement(); if k == "celeb" { ci += 1 } }
            let tx = fw.slots.map { $0.lines.randomElement().map { ClipPool.fill($0, vals) } ?? "" }
            let cap = fw.captions?.randomElement().map { ClipPool.fill($0, vals) } ?? ""
            let snd = ClipPool.pickSound(fw, used: usedSnd, library: library)
            if let snd { usedSnd.insert(snd.id); library.settings.tpSoundLast[snd.id] = Date() }
            let b = PostBuild(framework: fw, slots: slots, texts: tx, productKey: productKey.isEmpty ? nil : productKey, caption: cap,
                              sound: snd?.name ?? "", style: library.settings.tpStyle, linkName: btns.isEmpty ? "" : btns[made.count % btns.count])
            do { let p = try await VideoMaker.make(b, library: library); made.append(p.id) }
            catch { box.addLog("\(fw.name): \(error.localizedDescription)\n") }
        }
        return (made, skipped)
    }
}

/// The ✨ Make today's posts options (artifact: openDaily).
struct DailySheet: View {
    @EnvironmentObject var library: Library
    let go: (Int, String) -> Void
    private func dismiss() { Modals.shared.daily = false }

    var body: some View {
        let order = DailyMaker.lineup(library.settings)
        let n = max(1, library.settings.tpDailyN)
        let names = Array(NSOrderedSet(array: (0..<n).compactMap { order.isEmpty ? nil : order[$0 % order.count].name.replacingOccurrences(of: "{celeb}", with: "[celeb]") })) as? [String] ?? []
        let d = DailyMaker.daily(library.settings)
        BTModalCard(width: 460) {
            BTModalTitle("Make today's posts")
            Text("One draft per framework, with shuffled clips, rotated text and a caption. They land on the home screen so you can tweak each one, then Approve.")
                .font(BT.font(12)).foregroundStyle(BT.muted)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("How many to make").font(BT.font(13))
                    Spacer()
                    Button("−") { library.settings.tpDailyN = max(1, n - 1) }.buttonStyle(BTButtonStyle(small: true)).accessibilityLabel("Fewer")
                    Text("\(n)").font(BT.font(14, .semibold)).frame(width: 50, height: 32).btField()
                    Button("+") { library.settings.tpDailyN = min(30, n + 1) }.buttonStyle(BTButtonStyle(small: true)).accessibilityLabel("More")
                }
                Text(order.isEmpty ? "Add frameworks to your daily lineup below" : "Makes: " + names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " + \(names.count - 3) more" : ""))
                    .font(BT.font(12)).foregroundStyle(BT.muted)
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 10).stroke(BT.border2))
            BTCollapse(title: "Daily lineup", state: "· \(d.values.reduce(0, +)) a day", open: false) {
                VStack(spacing: 6) {
                    ForEach(BTFramework.all.filter { $0.id != "classic" }) { fw in
                        HStack(spacing: 8) {
                            Circle().fill(Color(hexString: fw.color ?? "#888888")).frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(fw.name.replacingOccurrences(of: "{celeb}", with: "[celeb]")).font(BT.font(13))
                                if let note = fw.note { Text(note).font(BT.font(11)).foregroundStyle(BT.muted) }
                            }
                            Spacer()
                            Button("−") { bump(fw.id, -1) }.buttonStyle(BTButtonStyle(small: true)).accessibilityLabel("One less")
                            Text("\(d[fw.id] ?? 0)").font(BT.font(13, .semibold)).frame(width: 22)
                            Button("+") { bump(fw.id, 1) }.buttonStyle(BTButtonStyle(small: true)).accessibilityLabel("One more")
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Product").font(BT.font(13)).foregroundStyle(BT.muted)
                BTSelect(options: [("", "Any product")] + library.settings.products.map { ($0.key, $0.name) }, selection: $library.settings.tpDailyProduct)
            }
            BTCollapse(title: "Button names to shuffle", state: library.settings.tpDailyBtns.isEmpty ? "· off (each post uses the product’s button name)" : "· shuffling \(library.settings.tpDailyBtns.count)", open: false) {
                VStack(alignment: .leading, spacing: 6) {
                    let items = library.settings.trakr?.items("button", brand: "") ?? []
                    let texts = Array(NSOrderedSet(array: items.map { String($0.copyText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }.filter { !$0.isEmpty } + library.settings.tpDailyBtns)) as? [String] ?? []
                    if texts.isEmpty { Text(library.settings.trakr == nil ? "Connect Trakr to see your button copy." : "No button copy in Trakr yet.").font(BT.font(12)).foregroundStyle(BT.muted) }
                    ForEach(texts, id: \.self) { v in
                        HStack {
                            BTCheck(label: v, isOn: Binding(get: { library.settings.tpDailyBtns.contains(v) }, set: { on in
                                if on { library.settings.tpDailyBtns.append(v) } else { library.settings.tpDailyBtns.removeAll { $0 == v } }
                            }), small: true)
                            let it = items.first { String($0.copyText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) == v }
                            Text(it.map { $0.brands.joined(separator: ", ") + ($0.favorite == 1 ? " ★" : "") } ?? "saved").font(BT.font(11)).foregroundStyle(BT.muted)
                        }
                    }
                    HStack(spacing: 12) {
                        Button("Select all") { library.settings.tpDailyBtns = texts }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline()
                        Button("Clear") { library.settings.tpDailyBtns = [] }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline()
                        Spacer()
                        Button("Refresh from Trakr") { Modals.shared.showTrakr() }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline()
                    }
                }
            }
            HStack(spacing: 6) {
                BTCheck(label: "Use my ★ starred clips first", isOn: $library.settings.tpStarFirst)
                Text("(when a section has some)").font(BT.font(12)).foregroundStyle(BT.muted)
            }
            HStack(spacing: 10) {
                Text("\(n) post\(n == 1 ? "" : "s")").font(BT.font(13, .bold))
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(BTButtonStyle())
                Button(n == 1 ? "Make 1 post" : "Make \(n) posts") { dismiss(); go(n, library.settings.tpDailyProduct) }
                    .buttonStyle(BTButtonStyle(kind: .primary)).disabled(order.isEmpty)
            }
        }
        .padding(22)
        .frame(width: isPhone ? nil : 480)
        .background(BT.panel).foregroundStyle(BT.text)
        .preferredColorScheme(.dark)

    }

    private func bump(_ id: String, _ delta: Int) {
        var d = DailyMaker.daily(library.settings)
        d[id] = max(0, min(5, (d[id] ?? 0) + delta))
        library.settings.fwDaily = d
    }
}

/// Stitches the picked clips into one video and makes a project with each slot's text on top.
enum VideoMaker {
    static func make(_ b: PostBuild, library: Library) async throws -> BTProject {
        let comp = AVMutableComposition()
        guard let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.featureUnsupported) }
        let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        var clipRanges: [(Double, Double, String, String)] = []
        var slotRanges: [(Double, Double)?] = []
        var transform: CGAffineTransform?
        for (k, list) in b.slots.enumerated() {
            let slotStart = CMTimeGetSeconds(cursor)
            for c in list {
                let asset = AVURLAsset(url: library.clipURL(c))
                let dur = try await asset.load(.duration)
                let range = CMTimeRange(start: .zero, duration: dur)
                if let v = try await asset.loadTracks(withMediaType: .video).first {
                    try vt.insertTimeRange(range, of: v, at: cursor)
                    if transform == nil { transform = try await v.load(.preferredTransform) }
                }
                if let a = try await asset.loadTracks(withMediaType: .audio).first { try? at?.insertTimeRange(range, of: a, at: cursor) }
                let name = b.framework.slots.indices.contains(k) ? b.framework.slots[k].name : "Clip"
                clipRanges.append((CMTimeGetSeconds(cursor), CMTimeGetSeconds(cursor + dur), "\(name) · clip", c.id.uuidString))
                cursor = cursor + dur
            }
            slotRanges.append(list.isEmpty ? nil : (slotStart, CMTimeGetSeconds(cursor)))
        }
        if let transform { vt.preferredTransform = transform }

        var p = BTProject(name: b.framework.name.replacingOccurrences(of: "{celeb}", with: "[celeb]").replacingOccurrences(of: "\"", with: ""), sourceFile: "source.mp4")
        p.kind = .textPost
        let dir = library.folder(p)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(p.sourceFile)
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.featureUnsupported) }
        ex.outputURL = out
        ex.outputFileType = .mp4
        await ex.export()
        guard ex.status == .completed else { throw ex.error ?? CocoaError(.fileWriteUnknown) }

        p.sourceDuration = CMTimeGetSeconds(cursor)
        // what you've taught it: text spot and size, speed
        let L = library.settings.learn.off ? Learning.Posts() : Learning.posts(library.settings.learn)
        let t0 = [0.5 + (L.text?[0] ?? 0), 0.3 + (L.text?[1] ?? 0), 64 * (L.text?[2] ?? 1)]
        p.segments = clipRanges.map { var sg = BTSegment(start: $0.0, end: $0.1, text: $0.2); sg.clip = $0.3; if L.speed != 0 { sg.speed = L.speed }; return sg }
        let pr = BTTextOverlay.presets.first { $0.style == b.style } ?? BTTextOverlay.presets[1]
        p.texts = zip(b.texts, slotRanges).compactMap { t, r in
            guard let r, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return BTTextOverlay(text: t, start: r.0, end: r.1, x: t0[0], y: t0[1], size: t0[2].rounded(), textColor: pr.color, boxColor: pr.bg ?? "#FFFFFF", style: pr.style)
        }
        p.tpBase = BTTPBase(clips: clipRanges.map(\.3), texts: p.texts.map { $0.id.uuidString }, text: t0)
        p.review.productKey = b.productKey
        p.review.caption = b.caption
        p.review.soundNote = b.sound
        p.review.linkName = b.linkName
        p.status = "ready"
        await MainActor.run { library.save(p) }
        return p
    }
}
