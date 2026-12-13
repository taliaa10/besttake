import Foundation

/// A product from "Products & settings" (same fields as the artifact's settings.products).
struct BTProduct: Codable, Identifiable, Hashable {
    var key: String = UUID().uuidString
    var name: String = ""
    var brand: String = ""
    var id: String = ""        // TikTok Shop product ID
    var shop: String = ""
    var linkName: String = ""  // default button name (max 30)
    var tags: String = ""      // usual hashtags
    var identity: String { key }
}

/// Synced settings (artifact: SETTINGS_DEFAULT + Products & settings).
struct BTSettings: Codable, Equatable {
    var products: [BTProduct] = []
    var usualHashtags: String = ""
    var linkNames: [String] = ["Shop now", "Tap to shop", "Get yours here", "Grab it here", "Shop the deal",
                               "Limited time deal", "My daily go-to", "What I use every day"]
    var productUse: [String: Int] = [:]
    var exportHeight: Int = 1920          // Resolution: 1080×1920 (or 720×1280, 2160×3840)
    var exportFPS: Int = 30
}

/// One piece of the source video on the timeline (artifact: p.segments, with keep/muted/speed).
struct BTSegment: Codable, Identifiable, Equatable {
    var id = UUID()
    var start: Double
    var end: Double
    var keep = true
    var muted = false
    var speed: Double = 1
    var flipped = false
    var duration: Double { max(0, end - start) }
    var playDuration: Double { duration / max(speed, 0.1) }
}

/// Text on the video (artifact: p.overlays of type text).
struct BTTextOverlay: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String = "Text"
    var start: Double = 0      // output (cut) time
    var end: Double = 3
    var x: Double = 0.5        // 0–1 center
    var y: Double = 0.3
    var size: Double = 1       // Small 0.8 · Medium 1 · Large 1.3
    var textColor: String = "#111114"
    var boxColor: String = "#FFFFFF"
}

/// Post details (artifact: p.review).
struct BTReview: Codable, Equatable {
    var productKey: String?
    var linkName: String = ""
    var caption: String = ""
    var soundNote: String = ""
    var hashtags: String = ""
    var approved = false
    var approvedAt: Date?
    var exported = false
    var archived = false
    var muteAll = false
}

enum BTStage: String, Codable { case editing, review, approved, exported }
enum BTKind: String, Codable { case talkingHead, textPost }

struct BTProject: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var created = Date()
    var updated = Date()
    var kind: BTKind = .talkingHead
    var sourceFile: String            // file name inside the project folder
    var sourceDuration: Double = 0
    var fromPhone = false
    var status: String = "ready"      // "cutting" while the AI cut runs
    var segments: [BTSegment] = []
    var texts: [BTTextOverlay] = []
    var fill = true                   // Fill 9:16 vs Fit (bars)
    var overlapAudio = true
    var review = BTReview()

    var stage: BTStage {
        if status != "ready" { return .editing }
        if review.exported { return .exported }
        if review.approved { return .approved }
        return .review
    }
    var cutDuration: Double { segments.filter(\.keep).reduce(0) { $0 + $1.playDuration } }
}

/// Text posts library: sections of clips (artifact: textposts.js sections).
struct BTClipSection: Codable, Identifiable, Equatable {
    var id = UUID()
    var key: String = ""       // frameworks pull from sections by key (before / reveal / broll)
    var name: String
    var hint: String
    var colorHex: UInt32
}

struct BTLibraryClip: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: String
    var sectionID: UUID?
    var productKey: String?
    var starred = false
    var duration: Double = 0
    var added = Date()
}

struct BTTextLibrary: Codable, Equatable {
    var sections: [BTClipSection] = BTTextLibrary.defaultSections
    var clips: [BTLibraryClip] = []

    static let defaultSections: [BTClipSection] = [
        BTClipSection(key: "before", name: "Before (hooks)", hint: "Bloated, before skin, before body", colorHex: 0xFFC27A),
        BTClipSection(key: "reveal", name: "Reveal", hint: "Face, body, outfit after", colorHex: 0xFF6F96),
        BTClipSection(key: "broll", name: "Product B-roll", hint: "Product shots to end on", colorHex: 0x7FE0B5),
    ]
}

/// Text post formulas, ported 1:1 from the artifact's FRAMEWORKS (Resources/frameworks.json).
struct BTFramework: Codable, Identifiable, Hashable {
    struct Slot: Codable, Hashable {
        var name: String
        var section: String
        var shot: String?
        var hint: String?
        var lines: [String]
    }
    var id: String
    var name: String
    var color: String?
    var note: String?
    var captions: [String]?
    var slots: [Slot]

    static let all: [BTFramework] = {
        guard let url = Bundle.main.url(forResource: "frameworks", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([BTFramework].self, from: data) else { return [] }
        return list
    }()

    /// Fill-ins: {celeb} {event} {weeks} {holiday}
    static let fills: [(key: String, label: String, opts: [String])] = [
        ("celeb", "Celeb", ["Cardi B", "the Kardashians", "Hailey Bieber"]),
        ("event", "Trip", ["trip", "cruise", "vacation", "girls trip", "birthday trip", "wedding"]),
        ("weeks", "When", ["3 weeks", "6 weeks", "2 weeks", "a month"]),
        ("holiday", "Holiday", ["Christmas", "the holidays", "New Year's", "Thanksgiving", "the weekend", "my birthday"]),
    ]
}
