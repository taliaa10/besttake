import SwiftUI

/// Which home tab is showing, plus one-off requests between tabs (Today's "Make today's text posts").
@MainActor final class HomeNav: ObservableObject {
    static let shared = HomeNav()
    @Published var tab: HomeTab = .today
    @Published var pendingDaily = false
}

/// The review → approve → export steps, shared by Today and All videos.
@MainActor enum Pipeline {
    /// Waiting for review, oldest first (leftovers from earlier days come up first).
    static func reviewQueue(_ library: Library) -> [BTProject] {
        library.projects.filter { !$0.isDemo && $0.stage == .review }.sorted { $0.created < $1.created }
    }
    static func approved(_ library: Library) -> [BTProject] { library.projects.filter { !$0.isDemo && $0.stage == .approved } }
    static func editing(_ library: Library) -> [BTProject] { library.projects.filter { !$0.isDemo && $0.stage == .editing } }
    static func approvedToday(_ library: Library) -> Int {
        library.projects.filter { !$0.isDemo && ($0.review.approvedAt.map { Calendar.current.isDateInToday($0) } ?? false) }.count
    }
    static func exportedToday(_ library: Library) -> Int {
        library.projects.filter { !$0.isDemo && ($0.review.exportedAt.map { Calendar.current.isDateInToday($0) } ?? false) }.count
    }
    static func isEarlier(_ p: BTProject) -> Bool { !Calendar.current.isDateInToday(p.created) }

    /// Approve (needs a product). Returns false and opens the editor when the product is missing.
    @discardableResult
    static func approve(_ p: BTProject, library: Library, open: (UUID) -> Void, toast: Bool = true) -> Bool {
        guard library.product(for: p) != nil else { Toast.shared.show("Pick a product in Post details first"); open(p.id); return false }
        var q = p
        q.review.approved = true
        q.review.approvedAt = Date()
        library.save(q)
        Learning.learn(from: q, into: &library.settings.learn)
        if toast { Toast.shared.show("Approved. Export the batch when you’re ready.") }
        return true
    }

    /// Export all approved (artifact: exportAllApproved): oldest approval first; each needs a product with an ID.
    static func exportAll(_ list: [BTProject], library: Library, finished: @escaping () -> Void) {
        let todo = list.sorted { ($0.review.approvedAt ?? .distantPast) < ($1.review.approvedAt ?? .distantPast) }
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
            finished()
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

    /// "3 retakes · 4.1 s removed" for the review details.
    static func cutSummary(_ p: BTProject) -> String {
        let cut = p.segments.filter { !$0.keep }
        guard !cut.isEmpty else { return p.kind == .textPost ? "Made from your clip library" : "Nothing cut" }
        let secs = cut.reduce(0) { $0 + $1.duration }
        let retakes = cut.filter { $0.reason == "retake" }.count, fillers = cut.filter { $0.reason == "filler" }.count
        let parts = [retakes > 0 ? "\(retakes) retake\(retakes == 1 ? "" : "s")" : nil, fillers > 0 ? "\(fillers) um\(fillers == 1 ? "" : "s")" : nil,
                     String(format: "%.1f s removed", secs)].compactMap { $0 }
        return parts.joined(separator: " · ")
    }
}

/// Small segmented control (mockup .seg): All · Talking · Text.
struct BTSeg: View {
    let options: [(String, String)]
    @Binding var selection: String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { o in
                Button { selection = o.0 } label: {
                    Text(o.1).font(BT.font(13, .semibold)).lineLimit(1)
                        .foregroundStyle(selection == o.0 ? .white : Color(hex: 0xA7A7B3))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7).fill(selection == o.0 ? BT.tabOn : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == o.0 ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.tabsBg))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(BT.tabsBorder))
    }
}


/// "Which product?" list shown when you approve a video that has none yet.
/// Most-used products first; picking one saves it on the video and approves it.
struct ApproveProductSheet: View {
    @EnvironmentObject var library: Library
    let project: BTProject
    let done: (Bool) -> Void          // true = approved
    @State private var q = ""

    private var list: [BTProduct] {
        let use = library.settings.productUse
        let all = library.settings.products.sorted { (use[$0.key] ?? 0) > (use[$1.key] ?? 0) }
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        return t.isEmpty ? all : all.filter { ($0.name + " " + $0.brand).lowercased().contains(t) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Which product is this for?").font(BT.font(17, .bold))
                    Text("Picking one approves the video.").font(BT.font(12.5)).foregroundStyle(BT.muted)
                }
                Spacer()
                Button("Cancel") { done(false) }.font(BT.font(15, .semibold)).foregroundStyle(BT.accent).buttonStyle(.plain)
            }
            TextField("Search products", text: $q)
                .textFieldStyle(.plain).font(BT.font(15))
                .padding(.horizontal, 12).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(BT.border2))
            if library.settings.products.isEmpty {
                Text("No products yet. Add them in Products & settings.").font(BT.font(13)).foregroundStyle(BT.muted)
                Button("Open Products & settings") { done(false); Modals.shared.showProducts(adding: true) }
                    .buttonStyle(BTButtonStyle(kind: .primary))
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(list) { pr in
                        Button { pick(pr) } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pr.name).font(BT.font(15, .semibold)).foregroundStyle(BT.text).lineLimit(2)
                                    Text([pr.brand, pr.id.isEmpty ? "no product ID yet" : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(BT.font(12)).foregroundStyle(pr.id.isEmpty ? BT.amber : BT.muted).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "checkmark.circle").font(.system(size: 18)).foregroundStyle(BT.accent)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
        .foregroundStyle(BT.text)
        #if os(macOS)
        .frame(width: 440, height: 520)
        #endif
        .background(Color(hex: 0x17171B))
    }

    private func pick(_ pr: BTProduct) {
        var q = project
        q.review.productKey = pr.key
        library.save(q)
        library.noteProductUse(pr.key)
        let ok = Pipeline.approve(q, library: library, open: { _ in }, toast: false)
        done(ok)
    }
}
