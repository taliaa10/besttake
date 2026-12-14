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
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        let x = BTSettings()
        products = v(.products, x.products); usualHashtags = v(.usualHashtags, ""); linkNames = v(.linkNames, x.linkNames)
        productUse = v(.productUse, [:]); sounds = v(.sounds, []); favoriteSounds = v(.favoriteSounds, []); copyVault = v(.copyVault, "")
        tiktokSounds = v(.tiktokSounds, []); exportHeight = v(.exportHeight, 1920); exportFPS = v(.exportFPS, 30)
    }
    var products: [BTProduct] = []
    var usualHashtags: String = ""
    var linkNames: [String] = ["Shop now", "Tap to shop", "Get yours here", "Grab it here", "Shop the deal",
                               "Limited time deal", "My daily go-to", "What I use every day"]
    var productUse: [String: Int] = [:]
    var sounds: [BTSoundItem] = []
    var favoriteSounds: [String] = []
    var copyVault: String = ""            // Trakr copy: pasted post text, captions, buttons, CTAs
    var tiktokSounds: [String] = []       // "Sound to add in TikTok" names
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
    var source: String?               // nil = the project's own video; else a file in BestTake/Clips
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
    var rotation: Double = 0

    init(text: String = "Text", start: Double = 0, end: Double = 3) { self.text = text; self.start = start; self.end = end }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        id = v(.id, UUID()); text = v(.text, ""); start = v(.start, 0); end = v(.end, 3); x = v(.x, 0.5); y = v(.y, 0.3)
        size = v(.size, 1); textColor = v(.textColor, "#111114"); boxColor = v(.boxColor, "#FFFFFF"); rotation = v(.rotation, 0)
    }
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
    var isDemo = false
    var status: String = "ready"      // "cutting" while the AI cut runs · "error"
    var progress: Double = 0
    var error: String?
    var segments: [BTSegment] = []
    var baseline: [BTSegment] = []    // what the AI cut, before your edits
    var words: [BTWord] = []
    var waveform: [Float] = []        // peaks, 50 per second
    var cut = CutSettings()
    var texts: [BTTextOverlay] = []
    var images: [BTImageOverlay] = []
    var sounds: [BTPlacedSound] = []
    var effects: [BTEffect] = []
    var captions = BTCaptions()
    var fill = true                   // Fill 9:16 vs Fit (bars)
    var overlapAudio = true
    var review = BTReview()

    init(name: String, sourceFile: String) { self.name = name; self.sourceFile = sourceFile }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        id = v(.id, UUID()); name = v(.name, "Untitled"); created = v(.created, Date()); updated = v(.updated, Date())
        kind = v(.kind, .talkingHead); sourceFile = v(.sourceFile, "source.mov"); sourceDuration = v(.sourceDuration, 0)
        fromPhone = v(.fromPhone, false); isDemo = v(.isDemo, false); status = v(.status, "ready"); progress = v(.progress, 0); error = v(.error, nil)
        segments = v(.segments, []); baseline = v(.baseline, []); words = v(.words, []); waveform = v(.waveform, [])
        cut = v(.cut, CutSettings()); texts = v(.texts, []); images = v(.images, []); sounds = v(.sounds, []); effects = v(.effects, [])
        captions = v(.captions, BTCaptions()); fill = v(.fill, true); overlapAudio = v(.overlapAudio, true); review = v(.review, BTReview())
    }

    var stage: BTStage {
        if status != "ready" { return .editing }
        if review.exported { return .exported }
        if review.approved { return .approved }
        return .review
    }
    var cutDuration: Double { segments.filter(\.keep).reduce(0) { $0 + $1.playDuration } }
}

/// Captions (artifact: DEFAULT_CAPTIONS = { enabled:false, size:66, color:'#FFFFFF', y:0.7, words:3, upper:false }).
struct BTCaptions: Codable, Equatable {
    var enabled = false
    var size: Double = 66             // px on a 1080-wide frame
    var color = "#FFFFFF"
    var y: Double = 0.7
    var words = 3
    var upper = false
}

/// A picture or sticker on the video.
struct BTImageOverlay: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: String                  // in the project folder
    var start: Double = 0
    var end: Double = 3
    var x: Double = 0.5
    var y: Double = 0.45
    var width: Double = 0.5           // fraction of the frame width
    var rotation: Double = 0
}

/// A sound placed on the Sounds lane (artifact: P.sounds).
struct BTPlacedSound: Codable, Identifiable, Equatable {
    var id = UUID()
    var soundID: String
    var name: String
    var at: Double                    // output time
    var duration: Double
    var volume: Double = 1            // 0–1.5
    var duck = false                  // lower my voice under it
    var fadeIn: Double = 0
    var fadeOut: Double = 0
}

/// A sound in your library.
struct BTSoundItem: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var file: String                  // in BestTake/Sounds (or bundled for the starter pack)
    var duration: Double
    var starter = false
}

/// Quick actions on a clip (artifact: punch in, quick zoom, slow push).
struct BTEffect: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case punch, zoom, push }
    var id = UUID()
    var kind: Kind
    var segmentID: UUID
    var scale: Double                 // Small 1.08 · Medium 1.15 · Large 1.25
    var zoomOut = false
    var at: Double = 0                // quick zoom: seconds into the clip where it snaps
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
