import Foundation
#if os(macOS)
import AppKit
#endif

/// A file or folder you picked once, remembered on this device (security-scoped bookmark).
struct Bookmark {
    let key: String
    static let inbox = Bookmark(key: "inboxFolderBookmark")
    static let uploader = Bookmark(key: "uploaderScriptBookmark")

    func set(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
        let opts: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let opts: URL.BookmarkCreationOptions = []
        #endif
        if let data = try? url.bookmarkData(options: opts, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func clear() { UserDefaults.standard.removeObject(forKey: key) }

    func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        #if os(macOS)
        let opts: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let opts: URL.BookmarkResolutionOptions = []
        #endif
        guard let url = try? URL(resolvingBookmarkData: data, options: opts, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale { set(url) }
        return url
    }
}

/// FirstTake inbox (artifact: inbox.js, Mac only): every 30 seconds, new takes in
/// iCloud Drive › BestTake Inbox come in as projects (and start their AI cut), then move into
/// BestTake Inbox › Imported so they're never brought in twice.
final class InboxWatcher: ObservableObject {
    static let shared = InboxWatcher()
    @Published var status = ""
    @Published var todayCount = 0
    private var timer: Timer?
    private let q = DispatchQueue(label: "besttake.inbox")
    private var busy = false

    func start() {
        #if os(macOS)
        guard timer == nil else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.check() }
        #endif
    }

    func check() {
        #if os(macOS)
        guard !busy, let dir = Bookmark.inbox.resolve() else {
            if Bookmark.inbox.resolve() == nil { DispatchQueue.main.async { self.status = "" } }
            return
        }
        busy = true
        q.async {
            defer { self.busy = false }
            let scoped = dir.startAccessingSecurityScopedResource()
            defer { if scoped { dir.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            var got = 0, downloading = 0
            let done = dir.appendingPathComponent("Imported", isDirectory: true)
            for n in names {
                let lower = n.lowercased()
                if n.hasPrefix("."), n.hasSuffix(".icloud") {           // still only in iCloud: ask for it
                    let real = String(n.dropFirst().dropLast(7))
                    if ["mp4", "mov", "m4v"].contains((real as NSString).pathExtension.lowercased()) {
                        try? fm.startDownloadingUbiquitousItem(at: dir.appendingPathComponent(real)); downloading += 1
                    }
                    continue
                }
                guard !n.hasPrefix("."), lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".m4v") else { continue }
                let u = dir.appendingPathComponent(n)
                do {
                    try Library.shared.importRecording(u, named: n)
                    try? fm.createDirectory(at: done, withIntermediateDirectories: true)
                    var dest = done.appendingPathComponent(n)
                    if fm.fileExists(atPath: dest.path) { dest = done.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(n)") }
                    try? fm.moveItem(at: u, to: dest)
                    got += 1
                } catch { }
            }
            let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
            DispatchQueue.main.async {
                self.todayCount += got
                self.status = (got > 0 ? "Brought in \(got) new take\(got == 1 ? "" : "s")" : "Checked \(time)") + (downloading > 0 ? " · \(downloading) downloading from iCloud" : "") + (self.todayCount > 0 ? " · \(self.todayCount) today" : "")
                if got > 0 { Toast.shared.show("Brought in \(got) take\(got == 1 ? "" : "s") from FirstTake") }
            }
        }
        #endif
    }
}

/// Runs your TikTok draft uploader (artifact: runUploader). The Mac app is sandboxed, so it hands the
/// exact same command the artifact runs to Terminal, then reads back what got drafted.
enum Uploader {
    static var ready: Bool { Bookmark.uploader.resolve() != nil && ExportFolder.resolve() != nil }

    static func run(test: Bool) {
        #if os(macOS)
        guard let script = Bookmark.uploader.resolve() else { Toast.shared.show("Pick your uploader (run.sh) in Products & settings first"); return }
        guard let content = ExportFolder.resolve() else { Toast.shared.show("Pick your Content folder in Products & settings first"); return }
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let cmd = """
        #!/bin/bash
        # BestTake: save your approved exports as TikTok drafts\(test ? " (TEST: private, no product)" : "")
        bash \(q(script.path)) --batch\(test ? " --test" : "") --content-dir \(q(content.path))
        echo
        echo "Done. You can close this window."
        """
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("BestTake uploader.command")
        do {
            try cmd.write(to: tmp, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
            let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            NSWorkspace.shared.open([tmp], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, err in
                if let err { Toast.shared.show("Couldn’t start the uploader: \(err.localizedDescription)") }
            }
            Toast.shared.show(test ? "Uploader running in TEST mode: posts as Only you, no product. Leave the TikTok window be." : "Uploader running: the TikTok Chrome window fills in each draft. Leave it be until it finishes.")
        } catch { Toast.shared.show("Couldn’t start the uploader: \(error.localizedDescription)") }
        #endif
    }

    /// Reads back what the uploader did: finished ones move to Approved/Uploaded, failures leave an .error.txt.
    static func refresh(_ library: Library) {
        guard let content = ExportFolder.resolve() else { return }
        let scoped = content.startAccessingSecurityScopedResource()
        defer { if scoped { content.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        for p in library.projects where p.stage == .exported && p.review.upload != "drafted" {
            guard let dirPath = p.review.exportDir, let base = p.review.exportBase else { continue }
            let dir = URL(fileURLWithPath: dirPath)
            var q = p
            let up = dir.appendingPathComponent("Uploaded").appendingPathComponent(base + ".json")
            let still = fm.fileExists(atPath: dir.appendingPathComponent(base + ".json").path)
            if let d = try? Data(contentsOf: up), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], !still,
               (p.review.exportID == nil || j["exportId"] as? String == p.review.exportID) {
                q.review.upload = "drafted"
            } else if let e = try? String(contentsOf: dir.appendingPathComponent(base + ".error.txt"), encoding: .utf8) {
                q.review.upload = "failed"; q.review.uploadError = String((e.components(separatedBy: "\n").first ?? "").prefix(120))
            } else { continue }
            if q.review != p.review { library.save(q) }
        }
    }
}
