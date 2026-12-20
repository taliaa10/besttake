#if os(iOS)
import SwiftUI
import Photos
import UIKit

/// Everything the app remembers between sessions: scripts, takes, retouch and settings.
final class AppStore: ObservableObject {
    @Published var scripts: [Script] = [] { didSet { persist() } }
    @Published var currentScriptID: UUID? { didSet { persist() } }
    @Published var takes: [Take] = [] { didSet { persist(immediately: true) } }
    @Published private(set) var sendingIDs: Set<UUID> = []
    @Published var customRetouch = RetouchSettings() { didSet { persist() } }
    @Published var preset: RetouchPreset = .softGlam { didSet { persist() } }
    @Published var settings = AppSettings() { didSet { persist() } }
    @Published var takeLabel = "take" { didSet { persist() } }
    @Published var folderName: String?
    @Published var banner: String?

    private var ready = false
    private let saveQueue = DispatchQueue(label: "besttake.record-state", qos: .utility)
    private var saveWork: DispatchWorkItem?

    private struct Saved: Codable {
        var scripts: [Script]
        var currentScriptID: UUID?
        var takes: [Take]
        var customRetouch: RetouchSettings
        var preset: RetouchPreset
        var settings: AppSettings
        var takeLabel: String
    }

    static let takesDir: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let stateURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("besttake-record-state.json")
    }()

    static func fileURL(_ take: Take) -> URL { takesDir.appendingPathComponent(take.fileName) }
    func fileURL(_ take: Take) -> URL { AppStore.fileURL(take) }

    init() {
        if let data = try? Data(contentsOf: AppStore.stateURL),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            scripts = saved.scripts
            currentScriptID = saved.currentScriptID
            takes = saved.takes
            customRetouch = saved.customRetouch
            preset = saved.preset
            settings = saved.settings
            takeLabel = saved.takeLabel
        } else {
            scripts = [Script.sample]
            currentScriptID = Script.sample.id
        }
        takes = takes.filter { FileManager.default.fileExists(atPath: AppStore.fileURL($0).path) }
        folderName = "BestTake"
        ready = true
    }

    private func persist(immediately: Bool = false) {
        guard ready else { return }
        saveWork?.cancel()
        let snapshot = Saved(scripts: scripts, currentScriptID: currentScriptID, takes: takes,
                             customRetouch: customRetouch, preset: preset, settings: settings, takeLabel: takeLabel)
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: AppStore.stateURL, options: .atomic)
            }
        }
        saveWork = work
        if immediately {
            saveQueue.sync { work.perform() }
        } else {
            saveQueue.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
    }

    // MARK: Scripts

    var currentScript: Script? {
        scripts.first { $0.id == currentScriptID } ?? scripts.first
    }

    func pick(_ script: Script) {
        currentScriptID = script.id
        takeLabel = script.title.trimmingCharacters(in: .whitespaces).isEmpty ? "take" : script.title
    }

    func pasteScript() {
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            banner = "Nothing to paste. Copy your script first."
            return
        }
        let firstLine = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Script"
        let script = Script(title: String(firstLine.prefix(40)), body: raw)
        scripts.insert(script, at: 0)
        pick(script)
        banner = "Script pasted"
    }

    func save(_ script: Script) {
        var s = script
        if s.title.trimmingCharacters(in: .whitespaces).isEmpty {
            let firstLine = s.body.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Untitled"
            s.title = String(firstLine.prefix(40))
        }
        s.updated = Date()
        if let i = scripts.firstIndex(where: { $0.id == s.id }) {
            scripts[i] = s
        } else {
            scripts.insert(s, at: 0)
            pick(s)
        }
    }

    func deleteScript(_ id: UUID) {
        scripts.removeAll { $0.id == id }
        if currentScriptID == id { currentScriptID = scripts.first?.id }
    }

    // MARK: Retouch

    var activeRetouch: RetouchSettings { preset.values ?? customRetouch }

    func setRetouch(_ key: RetouchKey, _ value: Double) {
        var r = activeRetouch
        r[key] = value
        customRetouch = r
        if preset != .custom { preset = .custom }
    }

    // MARK: Takes

    func addDraft(url: URL, duration: Double, label: String) -> Take {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        let take = Take(fileName: url.lastPathComponent, label: label, date: Date(), duration: duration, bytes: bytes)
        takes.insert(take, at: 0)
        return take
    }

    func setInBatch(_ id: UUID, _ inBatch: Bool) {
        guard let index = takes.firstIndex(where: { $0.id == id }), !takes[index].sent else { return }
        takes[index].inBatch = inBatch ? true : nil
    }

    /// Imports only takes explicitly selected by the user.
    func send(_ ids: [UUID], completion: ((Bool) -> Void)? = nil) {
        guard SaveFolder.resolve() != nil else {
            banner = "Choose your BestTake Inbox folder in Settings first."
            completion?(false)
            return
        }
        let items = takes.filter { ids.contains($0.id) && !$0.sent && !sendingIDs.contains($0.id) }
        guard !items.isEmpty else {
            completion?(false)
            return
        }
        sendingIDs.formUnion(items.map(\.id))
        DispatchQueue.global(qos: .userInitiated).async {
            var done: [UUID] = []
            var failure: String?
            for take in items {
                do {
                    try SaveFolder.copy(AppStore.fileURL(take), named: take.fileName)
                    done.append(take.id)
                } catch {
                    failure = error.localizedDescription
                }
            }
            DispatchQueue.main.async {
                let sent = Set(done)
                if !sent.isEmpty {
                    self.takes = self.takes.map { take in
                        guard sent.contains(take.id) else { return take }
                        var result = take
                        result.sent = true
                        result.inBatch = nil
                        return result
                    }
                }
                self.sendingIDs.subtract(items.map(\.id))
                let folder = self.folderName ?? "BestTake Inbox"
                if let failure {
                    self.banner = "Couldn't save to \(folder): \(failure)"
                } else {
                    self.banner = done.count == 1 ? "Saved to \(folder)" : "\(done.count) takes saved to \(folder)"
                }
                completion?(failure == nil)
            }
        }
    }

    /// Photo mode: saves the picture straight to the Photos app.
    func savePhoto(_ image: CGImage) {
        guard let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.95) else { banner = "Couldn't take the photo."; return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self.banner = "Allow BestTake to add to Photos in the iPhone Settings app." }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }) { ok, _ in
                DispatchQueue.main.async { self.banner = ok ? "Photo saved to Photos" : "Couldn't save the photo to Photos." }
            }
        }
    }

    func saveToPhotos(_ ids: [UUID], quiet: Bool = false) {
        let urls = takes.filter { ids.contains($0.id) }.map { AppStore.fileURL($0) }
        guard !urls.isEmpty else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self.banner = "Allow BestTake to add to Photos in the iPhone Settings app." }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                for url in urls { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            }) { ok, _ in
                DispatchQueue.main.async {
                    if !ok { self.banner = "Couldn't save to Photos." }
                    else if !quiet { self.banner = urls.count == 1 ? "Saved to Photos" : "\(urls.count) takes saved to Photos" }
                }
            }
        }
    }

    /// Removes takes from this phone only. Copies already in BestTake Inbox stay.
    func delete(_ ids: [UUID]) {
        let deletable = Set(ids).subtracting(sendingIDs)
        for take in takes where deletable.contains(take.id) {
            try? FileManager.default.removeItem(at: AppStore.fileURL(take))
        }
        takes.removeAll { deletable.contains($0.id) }
    }

    // MARK: Save folder

    func setFolder(_ url: URL) {
        do {
            try SaveFolder.store(url)
            folderName = url.lastPathComponent
            if url.lastPathComponent != "BestTake Inbox" {
                banner = "Saved. Heads up: BestTake watches a folder named “BestTake Inbox”."
            } else {
                banner = "BestTake Inbox is ready"
            }
        } catch {
            banner = "Couldn't use that folder. \(error.localizedDescription)"
        }
    }
}

#endif
