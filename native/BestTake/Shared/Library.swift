import Foundation
import AVFoundation
import Combine

/// Where everything lives: iCloud Drive › BestTake (the app's own iCloud folder), so the iPhone and
/// the Mac see the same projects. Falls back to this device only if iCloud is off.
///
///   BestTake/Projects/<id>/project.json + the video
///   BestTake/Clips/<file>            (Text posts clip library)
///   BestTake/settings.json · textposts.json
///   BestTake/Exports/<Brand>/Approved/…
final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var projects: [BTProject] = []
    @Published var settings = BTSettings() { didSet { if loaded && settings != oldValue { saveSettings() } } }
    @Published var textLib = BTTextLibrary() { didSet { if loaded && textLib != oldValue { saveTextLib() } } }
    @Published private(set) var usingICloud = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var newFromPhone = 0

    private(set) var root: URL
    private var loaded = false
    private var timer: Timer?
    private let io = DispatchQueue(label: "besttake.library", qos: .userInitiated)

    private init() {
        root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("BestTake", isDirectory: true)
        io.async {
            let fm = FileManager.default
            var r = self.root
            var cloud = false
            if let c = fm.url(forUbiquityContainerIdentifier: "iCloud.com.mslialove.besttake") {
                r = c.appendingPathComponent("Documents/BestTake", isDirectory: true)
                cloud = true
            }
            for sub in ["", "Projects", "Clips", "Exports", "Sounds"] {
                try? fm.createDirectory(at: r.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
            }
            DispatchQueue.main.async {
                self.root = r
                self.usingICloud = cloud
                self.reload()
                self.timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in self.reload(); Uploader.refresh(self) }
                InboxWatcher.shared.start()
            }
        }
    }

    var projectsDir: URL { root.appendingPathComponent("Projects", isDirectory: true) }
    var clipsDir: URL { root.appendingPathComponent("Clips", isDirectory: true) }
    var exportsDir: URL { root.appendingPathComponent("Exports", isDirectory: true) }
    var soundsDir: URL { root.appendingPathComponent("Sounds", isDirectory: true) }
    func folder(_ p: BTProject) -> URL { projectsDir.appendingPathComponent(p.id.uuidString, isDirectory: true) }
    func videoURL(_ p: BTProject) -> URL { folder(p).appendingPathComponent(p.sourceFile) }

    // MARK: Loading

    /// Re-reads everything from disk (iCloud brings in changes from the other device).
    func reload(announce: Bool = false) {
        io.async {
            let fm = FileManager.default
            let dec = JSONDecoder()
            var list: [BTProject] = []
            let dirs = (try? fm.contentsOfDirectory(at: self.projectsDir, includingPropertiesForKeys: nil)) ?? []
            for d in dirs where d.hasDirectoryPath {
                self.download(d)
                let j = d.appendingPathComponent("project.json")
                // a new video from the other device can arrive as an iCloud placeholder (.project.json.icloud):
                // ask iCloud for the real file, or the project never shows up on this device
                self.download(j)
                if let data = self.read(j), let p = try? dec.decode(BTProject.self, from: data) {
                    list.append(p)
                    self.download(d.appendingPathComponent(p.sourceFile))
                }
            }
            list.sort { $0.created > $1.created }
            self.download(self.root.appendingPathComponent("settings.json"))
            self.download(self.root.appendingPathComponent("textposts.json"))
            let s = self.read(self.root.appendingPathComponent("settings.json")).flatMap { try? dec.decode(BTSettings.self, from: $0) }
            let t = self.read(self.root.appendingPathComponent("textposts.json")).flatMap { try? dec.decode(BTTextLibrary.self, from: $0) }
            DispatchQueue.main.async {
                let before = Set(self.projects.map(\.id))
                let added = list.filter { !before.contains($0.id) && $0.fromPhone }.count
                if self.loaded && added > 0 { self.newFromPhone += added }
                let firstLoad = !self.loaded
                if self.projects != list { self.projects = list }
                if firstLoad { for p in list where p.status == "queued" || p.status == "cutting" { self.enqueue(p.id) } }
                if let s, s != self.settings { self.settings = s }
                if let t, t != self.textLib { self.textLib = t }
                self.loaded = true
                self.lastSync = Date()
                if announce { Toast.shared.show(added > 0 ? "\(added) new from iPhone" : "Up to date") }
            }
        }
    }

    private func read(_ url: URL) -> Data? {
        var out: Data?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in out = try? Data(contentsOf: u) }
        return out
    }

    private func write(_ data: Data, to url: URL) {
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in
            try? data.write(to: u, options: .atomic)
        }
    }

    private func download(_ url: URL) {
        guard usingICloud else { return }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    // MARK: Saving

    func save(_ p: BTProject) {
        var p = p
        p.updated = Date()
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p } else { projects.insert(p, at: 0) }
        let url = folder(p).appendingPathComponent("project.json")
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(p) else { return }
        io.async {
            try? FileManager.default.createDirectory(at: self.folder(p), withIntermediateDirectories: true)
            self.write(data, to: url)
        }
    }

    func delete(_ p: BTProject) {
        projects.removeAll { $0.id == p.id }
        let dir = folder(p)
        io.async {
            var err: NSError?
            NSFileCoordinator().coordinate(writingItemAt: dir, options: .forDeleting, error: &err) { u in
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    private func saveSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        let url = root.appendingPathComponent("settings.json")
        io.async { self.write(data, to: url) }
    }

    private func saveTextLib() {
        guard let data = try? JSONEncoder().encode(textLib) else { return }
        let url = root.appendingPathComponent("textposts.json")
        io.async { self.write(data, to: url) }
    }

    // MARK: Importing

    /// A take recorded in the Record tab (called from the camera on a background queue).
    func importRecording(_ file: URL, named name: String) throws {
        var label = (name as NSString).deletingPathExtension
        if let r = label.range(of: "BestTake_") { label.removeSubrange(r) }
        try makeProject(from: file, name: label.replacingOccurrences(of: "_", with: " "), fromPhone: true, move: false)
    }

    /// Videos dropped or picked in Talking heads.
    func importVideos(_ urls: [URL]) {
        io.async {
            var n = 0
            for u in urls {
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                if (try? self.makeProject(from: u, name: (u.lastPathComponent as NSString).deletingPathExtension, fromPhone: false, move: false)) != nil { n += 1 }
            }
            Toast.shared.show(n == 1 ? "Added 1 video" : "Added \(n) videos")
        }
    }

    @discardableResult
    private func makeProject(from file: URL, name: String, fromPhone: Bool, move: Bool) throws -> BTProject {
        let ext = file.pathExtension.isEmpty ? "mov" : file.pathExtension.lowercased()
        var p = BTProject(name: name, sourceFile: "source.\(ext)")
        p.fromPhone = fromPhone
        let dir = folder(p)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(p.sourceFile)
        if move { try FileManager.default.moveItem(at: file, to: dest) } else { try FileManager.default.copyItem(at: file, to: dest) }
        let dur = Library.duration(of: dest)
        p.sourceDuration = dur
        p.segments = [BTSegment(start: 0, end: dur)]
        p.status = "queued"
        let data = try JSONEncoder().encode(p)
        try data.write(to: dir.appendingPathComponent("project.json"), options: .atomic)
        DispatchQueue.main.async {
            self.projects.insert(p, at: 0)
            self.enqueue(p.id)
        }
        return p
    }

    /// Text posts: clips into the library (optionally straight into a section).
    func importClips(_ urls: [URL], section: UUID?) {
        io.async {
            var added: [BTLibraryClip] = []
            for u in urls {
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                let name = UUID().uuidString + "." + (u.pathExtension.isEmpty ? "mov" : u.pathExtension.lowercased())
                let dest = self.clipsDir.appendingPathComponent(name)
                if (try? FileManager.default.copyItem(at: u, to: dest)) != nil {
                    added.append(BTLibraryClip(file: name, sectionID: section, duration: Library.duration(of: dest)))
                }
            }
            DispatchQueue.main.async {
                self.textLib.clips.append(contentsOf: added)
                Toast.shared.show(added.count == 1 ? "Added 1 clip" : "Added \(added.count) clips")
            }
        }
    }

    func clipURL(_ c: BTLibraryClip) -> URL { clipsDir.appendingPathComponent(c.file) }

    // MARK: Import the web app's clip library (artifact: Text posts › Export to native app)

    private struct WebLibrary: Decodable {
        struct Section: Decodable { let id: String; let name: String; let color: String?; let hint: String? }
        struct Clip: Decodable {
            let id: String; let file: String; let parts: Int?; let size: Int?; let name: String?; let section: String?; let shot: String?
            let product: String?; let productName: String?; let productBrand: String?; let starred: Bool?
            let dur: Double?; let added: Double?
        }
        let sections: [Section]
        let clips: [Clip]
    }

    /// Big clips arrive as <file>.part0000, .part0001…: join them back into one file.
    private static func joinOrCopy(_ src: URL, parts: Int, size: Int?, to dest: URL) -> Bool {
        guard parts > 0 else { return (try? FileManager.default.copyItem(at: src, to: dest)) != nil }
        guard FileManager.default.createFile(atPath: dest.path, contents: nil),
              let out = try? FileHandle(forWritingTo: dest) else { return false }
        defer { try? out.close() }
        for k in 0..<parts {
            let piece = src.deletingLastPathComponent().appendingPathComponent(src.lastPathComponent + ".part" + String(format: "%04d", k))
            guard let d = try? Data(contentsOf: piece, options: .mappedIfSafe) else {
                try? FileManager.default.removeItem(at: dest); return false
            }
            out.write(d)
        }
        if let size, (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.intValue != size {
            try? FileManager.default.removeItem(at: dest); return false
        }
        return true
    }

    /// Reads Documents › BestTake Library Export (library.json + clips/) and adds every clip to the
    /// matching section, creating any section you made in the web app. Clips already imported are skipped.
    func importWebLibrary(from folder: URL, done: @escaping (String) -> Void) {
        io.async {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("library.json")),
                  let web = try? JSONDecoder().decode(WebLibrary.self, from: data) else {
                DispatchQueue.main.async { done("That folder has no library.json. Pick “BestTake Library Export” in Documents.") }
                return
            }
            let already = Set(DispatchQueue.main.sync { self.textLib.clips.compactMap(\.sourceID) })
            var copied: [(WebLibrary.Clip, String, Double)] = []
            var missing = 0
            for c in web.clips where !already.contains(c.id) {
                let src = folder.appendingPathComponent("clips").appendingPathComponent(c.file)
                let ext = src.pathExtension.isEmpty ? "mov" : src.pathExtension.lowercased()
                let name = UUID().uuidString + "." + ext
                let dest = self.clipsDir.appendingPathComponent(name)
                if Library.joinOrCopy(src, parts: c.parts ?? 0, size: c.size, to: dest) {
                    copied.append((c, name, (c.dur ?? 0) > 0 ? c.dur! : Library.duration(of: dest)))
                } else { missing += 1 }
            }
            DispatchQueue.main.async {
                var lib = self.textLib
                // sections: match by key (before / reveal / broll) or name, else create
                var map: [String: UUID] = [:]
                for ws in web.sections {
                    if let hit = lib.sections.first(where: { $0.key == ws.id || $0.name.lowercased() == ws.name.lowercased() }) {
                        map[ws.id] = hit.id
                    } else {
                        let hex = UInt32((ws.color ?? "#8A8A99").replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0x8A8A99
                        let ns = BTClipSection(key: ws.id, name: ws.name, hint: ws.hint ?? "", colorHex: hex)
                        lib.sections.append(ns)
                        map[ws.id] = ns.id
                    }
                }
                let products = self.settings.products
                for (c, file, dur) in copied {
                    let pk: String? = {
                        guard let k = c.product, !k.isEmpty else { return nil }
                        if products.contains(where: { $0.key == k }) { return k }
                        return products.first(where: { $0.name.lowercased() == (c.productName ?? "").lowercased() && !$0.name.isEmpty })?.key
                    }()
                    var clip = BTLibraryClip(file: file, sectionID: c.section.flatMap { map[$0] }, duration: dur)
                    clip.productKey = pk
                    clip.starred = c.starred ?? false
                    clip.shot = (c.shot ?? "").isEmpty ? nil : c.shot
                    clip.name = c.name
                    clip.sourceID = c.id
                    if let a = c.added, a > 0 { clip.added = Date(timeIntervalSince1970: a / 1000) }
                    lib.clips.append(clip)
                }
                self.textLib = lib
                let skipped = web.clips.count - copied.count - missing
                done("Imported \(copied.count) clip\(copied.count == 1 ? "" : "s") into \(web.sections.count) sections"
                     + (skipped > 0 ? " · \(skipped) already here" : "") + (missing > 0 ? " · \(missing) missing" : ""))
            }
        }
    }

    static func duration(of url: URL) -> Double {
        let asset = AVURLAsset(url: url)
        let d = CMTimeGetSeconds(asset.duration)
        return d.isFinite ? d : 0
    }

    func product(for p: BTProject) -> BTProduct? {
        guard let k = p.review.productKey else { return nil }
        return settings.products.first { $0.key == k }
    }

    func noteProductUse(_ key: String) { settings.productUse[key, default: 0] += 1 }

    func clearNewFromPhone() { newFromPhone = 0 }

    /// Demo editor: a 9-second Before → Reveal → B-roll post to try anything on (artifact: Demo editor).
    func demoProject() -> UUID? {
        if var d = projects.first(where: { $0.isDemo }) {
            // older demos: bring them up to the artifact's demo (clip names, text looks)
            if d.segments.count == 3 && d.segments.contains(where: { $0.text == nil }) {
                Library.fillDemo(&d); save(d)
            }
            return d.id
        }
        guard let src = Bundle.main.url(forResource: "demo", withExtension: "mp4") else { return nil }
        var p = BTProject(name: "Demo (try anything)", sourceFile: "source.mp4")
        p.isDemo = true
        p.kind = .textPost
        do {
            try FileManager.default.createDirectory(at: folder(p), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: src, to: videoURL(p))
        } catch { return nil }
        p.sourceDuration = Library.duration(of: videoURL(p))
        Library.fillDemo(&p)
        save(p)
        return p.id
    }

    /// The artifact's demo: three clips (Before · Reveal · B-roll) and two texts.
    static func fillDemo(_ p: inout BTProject) {
        let third = p.sourceDuration / 3
        p.segments = (0..<3).map { BTSegment(start: Double($0) * third, end: Double($0 + 1) * third, text: ["Before · demo clip", "Reveal · demo clip", "B-roll · demo clip"][$0]) }
        p.texts = [BTTextOverlay(text: "POV: testing on my phone", start: 0, end: third, y: 0.28, size: 60, textColor: "#000000", boxColor: "#FFFFFF", style: "box"),
                   BTTextOverlay(text: "it actually works", start: third, end: p.sourceDuration, y: 0.28, size: 60, textColor: "#FFFFFF", boxColor: "#FFFFFF", style: "outline")]
    }

    // MARK: AI cut queue (one video at a time, like the artifact's batch queue)

    private var queue: [UUID] = []
    private var busy = false
    private var stopped = Set<UUID>()

    func enqueue(_ id: UUID) {
        stopped.remove(id)
        if !queue.contains(id) { queue.append(id) }
        if var p = projects.first(where: { $0.id == id }), p.status != "cutting" { p.status = "queued"; p.error = nil; save(p) }
        runQueue()
    }

    func stop(_ id: UUID) {
        stopped.insert(id)
        queue.removeAll { $0 == id }
        if var p = projects.first(where: { $0.id == id }) { p.status = "stopped"; p.progress = 0; save(p) }
        Toast.shared.show("Stopped")
    }

    private func runQueue() {
        guard !busy, !queue.isEmpty else { return }
        busy = true
        let id = queue.removeFirst()
        guard var p = projects.first(where: { $0.id == id }) else { busy = false; runQueue(); return }
        p.status = "cutting"; p.progress = 0.02
        save(p)
        Task {
            do {
                let done = try await CutPipeline.run(p, library: self) { f in
                    DispatchQueue.main.async {
                        if let i = self.projects.firstIndex(where: { $0.id == id }), !self.stopped.contains(id) { self.projects[i].progress = f }
                    }
                }
                await MainActor.run { if !self.stopped.contains(id) { self.save(done) } }
            } catch {
                await MainActor.run {
                    if var q = self.projects.first(where: { $0.id == id }), !self.stopped.contains(id) {
                        q.status = "error"; q.error = error.localizedDescription; q.progress = 0; self.save(q)
                    }
                }
            }
            await MainActor.run { self.busy = false; self.runQueue() }
        }
    }

    // MARK: Sounds library

    private static let starterList: [(String, String, Double)] = [
        ("riser", "Riser", 2.0), ("whoosh", "Whoosh", 0.6), ("ding", "Ding", 0.9), ("chaching", "Cha-ching", 1.0),
        ("pop", "Pop", 0.25), ("boom", "Boom", 1.4), ("scratch", "Record scratch", 0.8), ("swish", "Swish in", 0.5),
    ]
    static let starterSounds: [BTSoundItem] = starterList.map { BTSoundItem(id: "st-" + $0.0, name: $0.1, file: $0.0 + ".wav", duration: $0.2, starter: true) }

    func soundURL(_ s: BTSoundItem) -> URL? {
        if s.starter { return Bundle.main.url(forResource: (s.file as NSString).deletingPathExtension, withExtension: "wav") }
        return soundsDir.appendingPathComponent(s.file)
    }

    func soundItem(_ id: String) -> BTSoundItem? {
        Library.starterSounds.first { $0.id == id } ?? settings.sounds.first { $0.id == id }
    }

    func importSounds(_ urls: [URL]) {
        io.async {
            var added: [BTSoundItem] = []
            for u in urls {
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                let id = "u" + UUID().uuidString.prefix(8)
                let name = id + "." + (u.pathExtension.isEmpty ? "m4a" : u.pathExtension.lowercased())
                let dest = self.soundsDir.appendingPathComponent(name)
                if (try? FileManager.default.copyItem(at: u, to: dest)) != nil {
                    added.append(BTSoundItem(id: id, name: (u.lastPathComponent as NSString).deletingPathExtension, file: name, duration: Library.duration(of: dest)))
                }
            }
            DispatchQueue.main.async {
                self.settings.sounds.append(contentsOf: added)
                Toast.shared.show(added.count == 1 ? "Added 1 sound" : "Added \(added.count) sounds")
            }
        }
    }

    /// Pictures for the video: copied into the project folder.
    func importImage(_ url: URL, into p: BTProject) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = "img-" + UUID().uuidString.prefix(8) + "." + (url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased())
        return (try? FileManager.default.copyItem(at: url, to: folder(p).appendingPathComponent(name))) != nil ? name : nil
    }
}
