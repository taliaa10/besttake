import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// Layout C: Today. One big Review, every waiting video laid out as thumbnails, your daily goal,
/// shortcuts to make more, and Export all. Nothing is tied to a day: what you don't review stays
/// in the queue (oldest first, marked "Earlier"). Only the goal counts reset each day.
struct TodayView: View {
    @EnvironmentObject var library: Library
    @ObservedObject var nav = HomeNav.shared
    var open: (UUID) -> Void

    @State private var kind = "all"
    @State private var exporting = false
    @State private var review: ReviewStart?
    @State private var selected: UUID?
    @State private var picking = false
    @State private var needsProduct: BTProject?
    #if os(macOS)
    @State private var keyMonitor: Any?
    #endif

    private var allQueue: [BTProject] { Pipeline.reviewQueue(library) }
    private var queue: [BTProject] { allQueue.filter { kind == "all" || (kind == "talking") == ($0.kind == .talkingHead) } }
    private var approved: [BTProject] { Pipeline.approved(library) }
    private var editing: [BTProject] { Pipeline.editing(library) }

    var body: some View {
        Group {
            if isPhone { phone } else { mac }
        }
        .sheet(item: $needsProduct) { p in
            ApproveProductSheet(project: p) { ok in afterProductApprove(p, ok) }
                .environmentObject(library)
                #if os(iOS)
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                .presentationBackground(Color(hex: 0x17171B)).preferredColorScheme(.dark)
                #endif
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { library.importVideos(urls) }
        }
        #if os(iOS)
        .fullScreenCover(item: $review) { s in
            SwipeReview(ids: s.ids, start: s.index, open: { id in review = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open(id) } }, close: { review = nil })
                .environmentObject(library)
        }
        #endif
    }

    // MARK: - iPhone

    private var phone: some View {
        VStack(alignment: .leading, spacing: 16) {
            title
            reviewHero
            if !allQueue.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Waiting for review").font(BT.font(16, .bold))
                        CountChip(n: queue.count, tone: .pink)
                        Spacer()
                    }
                    BTSeg(options: kinds, selection: $kind)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                        ForEach(Array(queue.enumerated()), id: \.element.id) { i, p in
                            Button { startReview(at: i) } label: { TodayThumb(p: p, selected: false) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            cuttingRow
            goalCard
            makeMore
            approvedCard
        }
    }

    private var kinds: [(String, String)] {
        let t = allQueue.filter { $0.kind == .talkingHead }.count
        return [("all", "All \(allQueue.count)"), ("talking", "Talking \(t)"), ("text", "Text \(allQueue.count - t)")]
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).font(BT.font(13)).foregroundStyle(BT.muted)
            Text("Today").font(BT.font(isPhone ? 26 : 28, .bold))
        }
    }

    private var summary: String {
        let t = allQueue.filter { $0.kind == .talkingHead }.count, x = allQueue.count - t
        let early = allQueue.filter(Pipeline.isEarlier).count
        return ["\(t) talking", "\(x) text", early > 0 ? "\(early) from earlier" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var reviewHero: some View {
        if allQueue.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 26)).foregroundStyle(BT.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("All caught up").font(BT.font(17, .bold))
                    Text("Finished cuts and new text posts land here for review.").font(BT.font(12.5)).foregroundStyle(BT.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16).fill(BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(BT.border))
        } else {
            Button { startReview(at: 0) } label: {
                HStack(spacing: 14) {
                    HStack(spacing: -12) {
                        ForEach(allQueue.prefix(3)) { p in
                            VideoThumb(url: thumbURL(p, library)).frame(width: 34, height: 60).clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(BT.accent, lineWidth: 2))
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Review \(allQueue.count) video\(allQueue.count == 1 ? "" : "s")").font(BT.font(18, .bold))
                        Text(summary).font(BT.font(12.5, .medium)).opacity(0.8)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill").font(.system(size: 22))
                }
                .foregroundStyle(BT.onAccent)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 16).fill(BT.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Review \(allQueue.count) videos")
        }
    }

    private func startReview(at i: Int) {
        let list = isPhone ? queue : queue
        guard !list.isEmpty else { return }
        #if os(iOS)
        review = ReviewStart(ids: list.map(\.id), index: min(i, list.count - 1))
        #else
        selected = list[min(i, list.count - 1)].id
        #endif
    }

    @ViewBuilder private var cuttingRow: some View {
        if !editing.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Cutting now").font(BT.font(14, .bold)); CountChip(n: editing.count, tone: .plain); Spacer() }
                ForEach(editing) { p in
                    HStack(spacing: 10) {
                        VideoThumb(url: thumbURL(p, library)).frame(width: 30, height: 53).clipShape(RoundedRectangle(cornerRadius: 5))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.name).font(BT.font(13, .semibold)).lineLimit(1)
                            Text(statusText(p)).font(BT.font(11.5)).foregroundStyle(p.status == "error" || p.status == "stopped" ? BT.amber : BT.muted)
                        }
                        Spacer(minLength: 0)
                        if p.status == "error" || p.status == "stopped" {
                            Button("Try again") { library.enqueue(p.id) }.buttonStyle(BTButtonStyle(small: true))
                        } else {
                            Button("Stop") { library.stop(p.id) }.buttonStyle(BTButtonStyle(small: true))
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border))
        }
    }

    private func statusText(_ p: BTProject) -> String {
        switch p.status {
        case "queued": return "Waiting…"
        case "cutting": return "AI cut \(Int(p.progress * 100))%"
        case "error": return "Couldn't cut: \(p.error ?? "error")"
        case "stopped": return "Stopped"
        default: return ""
        }
    }

    private var goalCard: some View {
        let goal = library.settings.dailyGoal
        let a = Pipeline.approvedToday(library), e = Pipeline.exportedToday(library)
        return Button(action: setGoal) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Today's goal").font(BT.font(14, .bold))
                    Spacer()
                    Text(goal > 0 ? "\(goal) a day · change" : "Set a goal").font(BT.font(12)).foregroundStyle(goal > 0 ? BT.muted : BT.accent)
                }
                GoalBar(label: "Approved", n: a, goal: goal, color: BT.green)
                GoalBar(label: "Exported to TikTok", n: e, goal: goal, color: BT.blue)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func setGoal() {
        Modals.shared.ask = Modals.Ask(title: "How many videos do you want to approve a day?", field: "e.g. 10", yes: "Save") { t in
            if let n = Int(t.trimmingCharacters(in: .whitespaces)), n >= 0 { library.settings.dailyGoal = min(n, 200) }
        }
    }

    private var makeMore: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Make more").font(BT.font(14, .bold)).padding(.top, 2)
            if isPhone {
                MakeRow(icon: "record.circle", title: "Record a talking head", sub: "Script + teleprompter") { nav.tab = .record }
            }
            MakeRow(icon: "square.and.arrow.down", title: isPhone ? "Add talking heads" : "Drop talking heads", sub: "AI picks the best takes") { picking = true }
            MakeRow(icon: "sparkles", title: "Make today's text posts", sub: "From your clip library") { nav.pendingDaily = true; nav.tab = .textPosts }
            MakeRow(icon: "textformat", title: "Build one text post", sub: "Pick clips, copy, sound") { nav.tab = .textPosts }
        }
    }

    @ViewBuilder private var approvedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(approved.count) approved").font(BT.font(14, .bold))
                Spacer()
                Button(exporting ? "Exporting…" : "Export all") {
                    exporting = true
                    Pipeline.exportAll(approved, library: library) { exporting = false }
                }
                .buttonStyle(BTButtonStyle(kind: .primary, small: true)).disabled(approved.isEmpty || exporting)
            }
            #if os(macOS)
            BTCheck(label: "Test mode (private post)", isOn: $library.settings.uploadTest, small: true)
            #endif
            Button { nav.tab = .talkingHeads } label: {
                Text("See all videos (approved, exported, uploader) ›").font(BT.font(12.5)).foregroundStyle(BT.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border))
    }

    // MARK: - Mac

    private var current: BTProject? {
        if let s = selected, let p = queue.first(where: { $0.id == s }) { return p }
        return queue.first
    }

    private var mac: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    title
                    goalCard
                    makeMore
                    cuttingRow
                    approvedCard
                }
                .padding(22)
            }
            .frame(width: 300)
            .overlay(alignment: .trailing) { Rectangle().fill(BT.border).frame(width: 1) }

            GeometryReader { geo in
                // Player grows and shrinks with the window; the thumbnail row always stays on screen.
                let thumbsH: CGFloat = 118, headH: CGFloat = 48, pad: CGFloat = 22
                let playerH = max(260, geo.size.height - pad * 2 - headH - thumbsH - 36)
                let playerW = playerH * 9 / 16
                let narrow = geo.size.width < playerW + 380 + 56
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            Text("Review").font(BT.font(20, .bold))
                            CountChip(n: allQueue.count, tone: .pink)
                            if let c = current, let i = queue.firstIndex(where: { $0.id == c.id }) {
                                Text("· \(i + 1) of \(queue.count)").font(BT.font(13)).foregroundStyle(BT.muted)
                            }
                            Spacer(minLength: 8)
                            BTSeg(options: kinds, selection: $kind).frame(maxWidth: 300)
                        }
                        .frame(height: headH - 16)
                        if let p = current {
                            if narrow {
                                // small window: details go under the player
                                VStack(alignment: .leading, spacing: 18) {
                                    ReviewStage(project: p, autoplay: false, tiktokView: false).id(p.id)
                                        .frame(width: playerW, height: playerH)
                                    details(p)
                                }
                            } else {
                                HStack(alignment: .top, spacing: 28) {
                                    ReviewStage(project: p, autoplay: false, tiktokView: false).id(p.id)
                                        .frame(width: playerW, height: playerH)
                                    details(p)
                                }
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Waiting for review · oldest first").font(BT.font(12.5, .semibold)).foregroundStyle(BT.muted)
                                ScrollView(.horizontal) {
                                    HStack(spacing: 10) {
                                        ForEach(queue) { q in
                                            Button { selected = q.id } label: { TodayThumb(p: q, selected: q.id == p.id, small: true).frame(height: 90) }
                                                .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(3)
                                }
                            }
                            .frame(height: thumbsH - 12, alignment: .top)
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(BT.green)
                                Text("All caught up").font(BT.font(20, .bold))
                                Text("Finished cuts and new text posts land here for review.").font(BT.font(13)).foregroundStyle(BT.muted)
                            }
                            .frame(maxWidth: .infinity).frame(height: max(260, geo.size.height - 140))
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, pad)
                    .frame(minHeight: geo.size.height, alignment: .topLeading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDrop(of: [.movie, .fileURL], isTargeted: nil) { providers in
            var urls: [URL] = []
            let g = DispatchGroup()
            for pr in providers { g.enter(); _ = pr.loadObject(ofClass: URL.self) { u, _ in if let u { urls.append(u) }; g.leave() } }
            g.notify(queue: .main) { if !urls.isEmpty { library.importVideos(urls) } }
            return true
        }
        #if os(macOS)
        .onAppear { keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in handleKey(e) ? nil : e } }
        .onDisappear { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }; keyMonitor = nil }
        #endif
    }

    private func details(_ p: BTProject) -> some View {
        let prod = library.product(for: p)
        let button = p.review.linkName.isEmpty ? (prod.map { $0.linkName.isEmpty ? $0.name : $0.linkName } ?? "") : p.review.linkName
        let cap = p.review.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 14) {
            FlowChips(chips: [(p.kind == .talkingHead ? "Talking" : "Text post", .plain), (prod?.name ?? "No product", prod == nil ? .warn : .ok)]
                      + (Pipeline.isEarlier(p) ? [("Earlier", .warn)] : []))
            Text(p.name).font(BT.font(20, .bold)).lineLimit(2)
            VStack(alignment: .leading, spacing: 10) {
                row("Caption", cap.isEmpty ? "Auto (from the product)" : cap)
                Divider().overlay(BT.border)
                row("Product button", button.isEmpty ? "—" : String(button.prefix(30)))
                Divider().overlay(BT.border)
                row(p.kind == .talkingHead ? "AI cut" : "Made", Pipeline.cutSummary(p))
                Divider().overlay(BT.border)
                row("Length", btTime(p.cutDuration))
            }
            .font(BT.font(13))
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border))
            HStack(spacing: 10) {
                Button { open(p.id) } label: { Label("Open in editor", systemImage: "pencil").frame(maxWidth: .infinity) }
                    .buttonStyle(BTButtonStyle())
                Button { approveAndNext(p) } label: { Label("Approve & next", systemImage: "checkmark").frame(maxWidth: .infinity) }
                    .buttonStyle(BTButtonStyle(kind: .primary))
            }
            HStack(spacing: 10) {
                Button("Skip for now") { step(1) }.buttonStyle(BTButtonStyle(small: true))
                Button("Delete", role: .destructive) {
                    Modals.shared.ask = Modals.Ask(title: "Delete \(p.name)? This can't be undone.", field: nil, yes: "Delete") { _ in library.delete(p) }
                }
                .buttonStyle(BTButtonStyle(kind: .danger, small: true))
            }
            Text("Keys: Return approve · E open in editor · ↓ next · ↑ back").font(BT.font(12)).foregroundStyle(BT.muted)
        }
        .frame(maxWidth: 460, alignment: .leading)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(k).foregroundStyle(BT.muted).frame(width: 110, alignment: .leading)
            Text(v).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ d: Int) {
        guard let c = current, let i = queue.firstIndex(where: { $0.id == c.id }), !queue.isEmpty else { return }
        selected = queue[(i + d + queue.count) % queue.count].id
    }

    private func approveAndNext(_ p: BTProject) {
        let list = queue
        let i = list.firstIndex(where: { $0.id == p.id }) ?? 0
        if library.product(for: p) == nil { needsProduct = p; return }
        guard Pipeline.approve(p, library: library, open: open, toast: false) else { return }
        Toast.shared.show("Approved ✓")
        let rest = list.filter { $0.id != p.id }
        selected = rest.isEmpty ? nil : rest[min(i, rest.count - 1)].id
    }

    private func afterProductApprove(_ p: BTProject, _ ok: Bool) {
        needsProduct = nil
        guard ok else { return }
        Toast.shared.show("Approved ✓")
        let rest = queue.filter { $0.id != p.id }
        selected = rest.first?.id
    }

    #if os(macOS)
    private func handleKey(_ e: NSEvent) -> Bool {
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }      // typing in a field
        if Modals.shared.ask != nil || Modals.shared.products || Modals.shared.daily || Modals.shared.trakr { return false }
        guard nav.tab == .today, let p = current else { return false }
        switch e.keyCode {
        case 36, 76: approveAndNext(p); return true                           // Return
        case 125: step(1); return true                                         // ↓
        case 126: step(-1); return true                                        // ↑
        default:
            if e.charactersIgnoringModifiers?.lowercased() == "e", e.modifierFlags.intersection([.command, .control, .option]).isEmpty { open(p.id); return true }
            return false
        }
    }
    #endif
}

struct ReviewStart: Identifiable { let id = UUID(); let ids: [UUID]; let index: Int }

/// The first clip of a project (text posts are built from library clips).
@MainActor func thumbURL(_ p: BTProject, _ library: Library) -> URL {
    if let src = p.segments.first?.source { return library.clipsDir.appendingPathComponent(src) }
    return library.videoURL(p)
}

/// A 9:16 thumbnail with Talking/Text, "Earlier" and "No product" marks.
struct TodayThumb: View {
    @EnvironmentObject var library: Library
    let p: BTProject
    var selected: Bool
    var small = false
    var body: some View {
        VideoThumb(url: thumbURL(p, library))
            .aspectRatio(9 / 16, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: small ? 7 : 9))
            .overlay(alignment: .topLeading) {
                if Pipeline.isEarlier(p) {
                    Text("Earlier").font(BT.font(small ? 9 : 10, .semibold)).foregroundStyle(BT.onAccent)
                        .padding(.horizontal, 5).frame(height: small ? 15 : 17).background(Capsule().fill(BT.amber)).padding(4)
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    Image(systemName: p.kind == .talkingHead ? "person.wave.2.fill" : "textformat").font(.system(size: small ? 8 : 10, weight: .bold))
                    if !small { Text(p.kind == .talkingHead ? "Talking" : "Text").font(BT.font(10, .semibold)) }
                    if library.product(for: p) == nil { Circle().fill(BT.amber).frame(width: 6, height: 6) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 6).frame(height: small ? 16 : 19)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(4)
            }
            .overlay(RoundedRectangle(cornerRadius: small ? 7 : 9).stroke(selected ? BT.accent : Color.white.opacity(0.08), lineWidth: selected ? 2.5 : 1))
            .contentShape(Rectangle())
            .accessibilityLabel("\(p.name), \(p.kind == .talkingHead ? "talking head" : "text post")\(Pipeline.isEarlier(p) ? ", from earlier" : "")")
    }
}

struct GoalBar: View {
    let label: String
    let n: Int
    let goal: Int
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(BT.font(12.5))
                Spacer()
                Text(goal > 0 ? "\(n) of \(goal)" : "\(n)").font(BT.font(12.5)).foregroundStyle(BT.muted)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(BT.border)
                    Capsule().fill(color).frame(width: goal > 0 ? g.size.width * min(1, CGFloat(n) / CGFloat(goal)) : (n > 0 ? 6 : 0))
                }
            }
            .frame(height: 6)
        }
    }
}

struct MakeRow: View {
    let icon: String
    let title: String
    let sub: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface2))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(BT.font(14, .semibold))
                    Text(sub).font(BT.font(12)).foregroundStyle(BT.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BT.dim)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 12).fill(BT.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The edited video (cuts, text, stickers, captions) for review. Tap to play / pause.
struct ReviewStage: View {
    @StateObject private var m: EditorModel
    let autoplay: Bool
    let tiktokView: Bool
    var fullScreen = false

    init(project: BTProject, autoplay: Bool, tiktokView: Bool, fullScreen: Bool = false) {
        _m = StateObject(wrappedValue: EditorModel(project: project))
        self.autoplay = autoplay
        self.tiktokView = tiktokView
        self.fullScreen = fullScreen
    }

    var body: some View {
        PreviewStage(m: m, tiktokView: tiktokView, fullScreen: fullScreen)
            .overlay {
                Color.clear.contentShape(Rectangle()).onTapGesture { m.togglePlay() }
            }
            .overlay {
                if !m.playing {
                    Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(.white)
                        .frame(width: 60, height: 60).background(Circle().fill(Color.black.opacity(0.45)))
                        .allowsHitTesting(false)
                }
            }
            .onAppear {
                #if os(iOS)
                BTAudio.playback()
                #endif
                if autoplay && !m.playing { m.togglePlay() }
            }
            .onDisappear { m.player.pause() }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(m.playing ? "Pause" : "Play")
    }
}

#if os(iOS)
/// iPhone review: each video full screen, one after another like the For You feed.
/// Swipe up for the next one; Approve or Fix (opens the editor). A last page wraps up with Export all.
struct SwipeReview: View {
    @EnvironmentObject var library: Library
    let ids: [UUID]
    let start: Int
    let open: (UUID) -> Void
    let close: () -> Void

    @State private var page: Int?
    @State private var approvedIDs: Set<UUID> = []
    @State private var tiktok = false
    @State private var exporting = false
    @State private var needsProduct: BTProject?

    private var index: Int { page ?? start }
    private func project(_ id: UUID) -> BTProject? { library.projects.first { $0.id == id } }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.offset) { i, id in
                    reviewPage(i, id).containerRelativeFrame([.horizontal, .vertical]).id(i)
                }
                donePage.containerRelativeFrame([.horizontal, .vertical]).id(ids.count)
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) { topBar }
        .onAppear { page = start }
        .sheet(item: $needsProduct) { p in
            ApproveProductSheet(project: p) { ok in
                needsProduct = nil
                if ok {
                    approvedIDs.insert(p.id)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { withAnimation { page = index + 1 } }
                }
            }
            .environmentObject(library)
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            .presentationBackground(Color(hex: 0x17171B))
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40)
                    .background(Circle().fill(Color.black.opacity(0.45))).contentShape(Circle())
            }
            .buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel("Close review")
            HStack(spacing: 4) {
                ForEach(ids.indices, id: \.self) { i in
                    Capsule().fill(approvedIDs.contains(ids[i]) ? BT.green : (i <= index ? Color.white : Color.white.opacity(0.3))).frame(height: 3)
                }
            }
            Text(index < ids.count ? "\(index + 1) of \(ids.count)" : "Done").font(BT.font(13, .semibold)).foregroundStyle(.white).monospacedDigit()
            Button { tiktok.toggle() } label: {
                Image(systemName: "iphone").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40)
                    .background(Circle().fill(tiktok ? BT.accent : Color.black.opacity(0.45))).contentShape(Circle())
            }
            .buttonStyle(.plain).foregroundStyle(tiktok ? BT.onAccent : .white).accessibilityLabel("TikTok view")
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    @ViewBuilder private func reviewPage(_ i: Int, _ id: UUID) -> some View {
        if let p = project(id) {
            ZStack {
                Color.black
                if i == index {
                    ReviewStage(project: p, autoplay: true, tiktokView: tiktok, fullScreen: true).id("\(id)-\(tiktok)")
                } else {
                    VideoThumb(url: thumbURL(p, library)).aspectRatio(9 / 16, contentMode: .fit).opacity(0.6)
                }
            }
            .overlay(alignment: .bottom) { if !tiktok { info(p) } else { actions(p).padding(.bottom, 28) } }
        } else {
            Color.black.overlay { Text("This video was removed").foregroundStyle(BT.muted) }
        }
    }

    private func info(_ p: BTProject) -> some View {
        let prod = library.product(for: p)
        let cap = p.review.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 8) {
            FlowChips(chips: [(p.kind == .talkingHead ? "Talking" : "Text post", .plain), (prod?.name ?? "No product yet", prod == nil ? .warn : .ok)]
                      + (Pipeline.isEarlier(p) ? [("Earlier", .warn)] : []) + (approvedIDs.contains(p.id) ? [("Approved ✓", .ok)] : []))
            Text(p.name).font(BT.font(15, .bold)).foregroundStyle(.white).lineLimit(1)
            Text(cap.isEmpty ? Pipeline.cutSummary(p) : cap).font(BT.font(13)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
            actions(p)
            Text("Swipe up for the next one").font(BT.font(11.5)).foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16).padding(.top, 40).padding(.bottom, 26)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }

    private func actions(_ p: BTProject) -> some View {
        HStack(spacing: 10) {
            Button { open(p.id) } label: {
                Label("Fix", systemImage: "pencil").font(BT.font(15, .semibold)).lineLimit(1).fixedSize()
                    .frame(width: 120, height: 54)
                    .background(Capsule().fill(Color.white.opacity(0.14))).contentShape(Capsule())
            }
            .buttonStyle(.plain).foregroundStyle(.white)
            Button { approve(p) } label: {
                Label(approvedIDs.contains(p.id) ? "Approved" : "Approve", systemImage: "checkmark").font(BT.font(15, .bold))
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(Capsule().fill(approvedIDs.contains(p.id) ? BT.green : BT.accent)).contentShape(Capsule())
            }
            .buttonStyle(.plain).foregroundStyle(BT.onAccent)
            .disabled(approvedIDs.contains(p.id))
        }
        .padding(.horizontal, tiktok ? 16 : 0)
    }

    private func approve(_ p: BTProject) {
        if library.product(for: p) == nil { needsProduct = p; return }      // ask which product, right here
        guard Pipeline.approve(p, library: library, open: open, toast: false) else { return }
        approvedIDs.insert(p.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { withAnimation { page = index + 1 } }
    }

    private var donePage: some View {
        let approved = Pipeline.approved(library)
        let left = Pipeline.reviewQueue(library).count
        return VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(BT.green)
            Text(approvedIDs.isEmpty ? "That's the queue" : "Approved \(approvedIDs.count)").font(BT.font(24, .bold)).foregroundStyle(.white)
            Text(left > 0 ? "\(left) still waiting. They stay in the queue for later." : "Nothing left to review.").font(BT.font(14)).foregroundStyle(BT.muted)
            Button(exporting ? "Exporting…" : "Export all approved (\(approved.count))") {
                exporting = true
                Pipeline.exportAll(approved, library: library) { exporting = false }
            }
            .buttonStyle(BTButtonStyle(kind: .primary)).disabled(approved.isEmpty || exporting)
            Button("Back to Today", action: close).buttonStyle(BTButtonStyle())
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}
#endif
