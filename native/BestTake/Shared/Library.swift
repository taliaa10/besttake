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
            for sub in ["", "Projects", "Clips", "Exports"] {
                try? fm.createDirectory(at: r.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
            }
            DispatchQueue.main.async {
                self.root = r
                self.usingICloud = cloud
                self.reload()
                self.timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in self.reload() }
            }
        }
    }

    var projectsDir: URL { root.appendingPathComponent("Projects", isDirectory: true) }
    var clipsDir: URL { root.appendingPathComponent("Clips", isDirectory: true) }
    var exportsDir: URL { root.appendingPathComponent("Exports", isDirectory: true) }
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
                if let data = self.read(j), let p = try? dec.decode(BTProject.self, from: data) {
                    list.append(p)
                    self.download(d.appendingPathComponent(p.sourceFile))
                }
            }
            list.sort { $0.created > $1.created }
            let s = self.read(self.root.appendingPathComponent("settings.json")).flatMap { try? dec.decode(BTSettings.self, from: $0) }
            let t = self.read(self.root.appendingPathComponent("textposts.json")).flatMap { try? dec.decode(BTTextLibrary.self, from: $0) }
            DispatchQueue.main.async {
                let before = Set(self.projects.map(\.id))
                let added = list.filter { !before.contains($0.id) && $0.fromPhone }.count
                if self.loaded && added > 0 { self.newFromPhone += added }
                if self.projects != list { self.projects = list }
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
        let data = try JSONEncoder().encode(p)
        try data.write(to: dir.appendingPathComponent("project.json"), options: .atomic)
        DispatchQueue.main.async { self.projects.insert(p, at: 0) }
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
}
