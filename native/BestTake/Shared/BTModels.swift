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
        trakr = v(.trakr, nil); handle = v(.handle, "ms.lia_love"); tpStyle = v(.tpStyle, "outline"); fwDaily = v(.fwDaily, [:])
        tpDailyN = v(.tpDailyN, 1); tpDailyProduct = v(.tpDailyProduct, ""); tpDailyBtns = v(.tpDailyBtns, []); tpStarFirst = v(.tpStarFirst, true)
        learn = v(.learn, BTLearned()); renderQuality = v(.renderQuality, "high")
        tpSounds = v(.tpSounds, BTTikTokSound.defaults); tpSoundLast = v(.tpSoundLast, [:]); brandTags = v(.brandTags, [:]); showcaseSyncedAt = v(.showcaseSyncedAt, nil); uploadTest = v(.uploadTest, false)
        dailyGoal = v(.dailyGoal, 0); aiOffline = v(.aiOffline, true)
    }
    var products: [BTProduct] = []
    var usualHashtags: String = ""
    var linkNames: [String] = ["Shop now", "Tap to shop", "Get yours here", "Grab it here", "Shop the deal",
                               "Limited time deal", "My daily go-to", "What I use every day"]
    var productUse: [String: Int] = [:]
    var sounds: [BTSoundItem] = []
    var favoriteSounds: [String] = []
    var copyVault: String = ""            // free-form notes (older)
    var trakr: BTTrakr?                   // Trakr copy vault (artifact: settings.trakr)
    var handle = "ms.lia_love"
    var tpStyle = "outline"               // Text posts text style (remembered)
    var fwDaily: [String: Int] = [:]      // Make today's posts: daily lineup per framework
    var tpDailyN = 1
    var tpDailyProduct = ""
    var tpDailyBtns: [String] = []
    var tpStarFirst = true
    var learn = BTLearned()               // learning from your edits
    var renderQuality = "high"            // high · medium
    var tpSounds: [BTTikTokSound] = BTTikTokSound.defaults   // sounds you add in TikTok (artifact: tpSounds)
    var tpSoundLast: [String: Date] = [:]
    var brandTags: [String: String] = [:]   // hashtags added to every video for a brand
    var showcaseSyncedAt: Date?
    var uploadTest = false                // uploader posts privately with no product
    var aiOffline = true                  // use Apple Intelligence when Claude can't be reached
    var dailyGoal = 0                     // Today: videos to approve a day (0 = not set)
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
    var reason: String?               // why it was cut: retake · filler · silence · manual (artifact: reason)
    var source: String?               // nil = the project's own video; else a file in BestTake/Clips
    var text: String?                 // label on the timeline (a demo / text-post clip name)
    var clip: String?                 // text posts: the library clip this came from (for learning)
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
    var size: Double = 64      // px on a 1080-wide frame (old projects: multiplier < 10)
    var textColor: String = "#111114"
    var boxColor: String = "#FFFFFF"
    var rotation: Double = 0
    var style: String = "box"         // plain · outline · box · soft · shadow (artifact TEXT_PRESETS)
    var align: String = "center"      // left · center · right
    /// Text size in px on a 1080-wide frame (older projects stored a multiplier).
    var px: Double { size < 10 ? size * 47 : size }

    struct Preset { let style, name, color: String; let bg: String? }
    static let presets: [Preset] = [
        Preset(style: "plain", name: "Plain", color: "#FFFFFF", bg: nil), Preset(style: "outline", name: "Outline", color: "#FFFFFF", bg: nil),
        Preset(style: "box", name: "Box", color: "#000000", bg: "#FFFFFF"), Preset(style: "soft", name: "Soft box", color: "#FFFFFF", bg: "#FFFFFF"),
        Preset(style: "shadow", name: "Shadow", color: "#FFFFFF", bg: nil),
    ]

    init(text: String = "Text", start: Double = 0, end: Double = 3, x: Double = 0.5, y: Double = 0.3, size: Double = 64,
         textColor: String = "#111114", boxColor: String = "#FFFFFF", rotation: Double = 0, style: String = "box") {
        self.text = text; self.start = start; self.end = end; self.x = x; self.y = y; self.size = size
        self.textColor = textColor; self.boxColor = boxColor; self.rotation = rotation; self.style = style
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        id = v(.id, UUID()); text = v(.text, ""); start = v(.start, 0); end = v(.end, 3); x = v(.x, 0.5); y = v(.y, 0.3)
        size = v(.size, 64); textColor = v(.textColor, "#111114"); boxColor = v(.boxColor, "#FFFFFF"); rotation = v(.rotation, 0)
        style = v(.style, "box"); align = v(.align, "center")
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
    var exportID: String?             // the note next to the exported video (uploader reads it)
    var exportDir: String?
    var exportBase: String?
    var exportedAt: Date?
    var upload: String?               // waiting · drafted · failed
    var uploadError: String?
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
    var aiCuts: [[Int]]?              // word ranges the AI cut as retakes ([first, last]); nil = rules only
    var aiBy: String?                 // "claude" · "apple" · nil
    var waveform: [Float] = []        // peaks, 50 per second
    var cut = CutSettings()
    var texts: [BTTextOverlay] = []
    var images: [BTImageOverlay] = []
    var stickers: [BTSticker] = []
    var tpBase: BTTPBase?
    var sounds: [BTPlacedSound] = []
    var effects: [BTEffect] = []
    var captions = BTCaptions()
    var fill = false                  // Fit (bars, never crops) vs Fill 9:16 (crops clips that aren't 9:16)
    var frameChosen = false           // you picked Fill/Fit yourself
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
        aiCuts = v(.aiCuts, nil); aiBy = v(.aiBy, nil)
        cut = v(.cut, CutSettings()); texts = v(.texts, []); images = v(.images, []); stickers = v(.stickers, []); tpBase = v(.tpBase, nil); sounds = v(.sounds, []); effects = v(.effects, [])
        captions = v(.captions, BTCaptions()); frameChosen = v(.frameChosen, false); fill = frameChosen ? v(.fill, false) : false; overlapAudio = v(.overlapAudio, true); review = v(.review, BTReview())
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
    enum Kind: String, Codable {
        case punch, zoom, push
        var name: String { self == .punch ? "Punch" : self == .zoom ? "Zoom" : "Push" }
    }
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
    var shot: String?                 // shot type tag (Shot types view)
    var duration: Double = 0
    var added = Date()
    var name: String?                 // clip name (from the web app import)
    var sourceID: String?             // the web app's clip id, so importing twice doesn't duplicate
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

/// Trakr copy vault, saved from Trakr's copy feed (artifact: trakr.js).
struct BTTrakr: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var id: String
        var kind: String              // post_text · cta · caption · button
        var copyText: String
        var favorite: Int = 0
        var brandName: String = ""
        var brandNames: [String] = []
        var updatedAt: String = ""
        var brands: [String] { !brandNames.isEmpty ? brandNames : (brandName.isEmpty || brandName == "General" ? [] : [brandName]) }
        var blocks: [String] { copyText.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    }
    var fetchedAt: Date
    var items: [Item]

    static let feedURL = URL(string: "https://tracker.lia2010.chatgpt.site/api/copy-vault")!

    /// Parses what you copied from the feed page ({"items":[…]}).
    static func parse(_ text: String) throws -> BTTrakr {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let a = t.firstIndex(of: "{"), let b = t.lastIndex(of: "}"), a < b else { throw TrakrError.notCopy }
        guard let data = String(t[a...b]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["items"] as? [[String: Any]] else { throw TrakrError.notCopy }
        let items: [Item] = raw.map { i in
            Item(id: "\(i["id"] ?? UUID().uuidString)", kind: i["kind"] as? String ?? "", copyText: i["copyText"] as? String ?? "",
                 favorite: (i["favorite"] as? Bool ?? false) || (i["favorite"] as? Int ?? 0) != 0 ? 1 : 0,
                 brandName: i["brandName"] as? String ?? "", brandNames: i["brandNames"] as? [String] ?? [], updatedAt: i["updatedAt"] as? String ?? "")
        }
        return BTTrakr(fetchedAt: Date(), items: items)
    }

    enum TrakrError: LocalizedError {
        case notCopy
        var errorDescription: String? { "That doesn’t look like your Trakr copy. Make sure the page shows text starting with {\"items\":" }
    }

    private static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Items of a kind, for a brand (or all brands), favorites first, newest first.
    func items(_ kind: String, brand: String) -> [Item] {
        let b = BTTrakr.norm(brand)
        return items.filter { i in
            i.kind == kind && (b.isEmpty || i.brands.isEmpty || i.brands.contains { n in let x = BTTrakr.norm(n); return x == b || x.contains(b) || b.contains(x) })
        }
        .sorted { ($0.favorite, $0.updatedAt) > ($1.favorite, $1.updatedAt) }
    }

    func kinds() -> (post: String, cta: String) {
        let ks = Set(items.map(\.kind))
        return (ks.first { $0.lowercased().contains("post") } ?? "post_text", ks.first { $0.lowercased().contains("cta") } ?? "cta")
    }
}

/// A TikTok sound you add when you post (BestTake can't download TikTok sounds, so it's a note).
struct BTTikTokSound: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var name: String
    var video: String = ""
    var url: String = ""
    var note: String = ""

    static let defaults: [BTTikTokSound] = [
        .init(id: "bry", name: "Dance For You x Kiss it Better · bry", video: "https://www.tiktok.com/@ms.lia_love/video/7703028289190792462", note: "your 5.2M \"NOT lying\" + 1M \"Thank you\""),
        .init(id: "djdyl", name: "Sound by DJ DYL", video: "https://www.tiktok.com/@ms.lia_love/video/7664055813664705822", note: "your 8.6M July \"back in stock\""),
        .init(id: "botanist", name: "Sound by Botanist213", video: "https://www.tiktok.com/@ms.lia_love/video/7704449551771372831", note: "your 525K \"HYPE\""),
        .init(id: "pwr", name: "Sound by pwr.hungry", video: "https://www.tiktok.com/@ms.lia_love/video/7706273716308610335", note: "your 327K \"pov\""),
        .init(id: "prince", name: "Sound by princemixes", video: "https://www.tiktok.com/@ms.lia_love/video/7715602221957729567", note: "your Thanksgiving post"),
        .init(id: "ive", name: "Sound by Ive ⋆˚࿔", video: "https://www.tiktok.com/@ms.lia_love/video/7713262270859545886", note: "your cruise post"),
        .init(id: "dee", name: "Sound by dee", video: "https://www.tiktok.com/@ms.lia_love/video/7701435819378199839", note: "your car glow-up"),
        .init(id: "loverboy", name: "Loverboy · Mariah Carey", video: "https://www.tiktok.com/@ms.lia_love/video/7711032621949537567", note: "\"ur not fat, ur inflamed\""),
        .init(id: "sasha", name: "tell me what you want · Sasha Keable", video: "https://www.tiktok.com/@ms.lia_love/video/7701516019327700255", note: "runway post"),
    ]
    /// The sound each framework goes with (artifact: FW_SOUND).
    static let forFramework = ["not_lying": "bry", "thank_you": "bry", "hype": "botanist", "pov": "pwr", "stock": "djdyl", "holiday": "prince", "car": "dee", "oneoff": "loverboy", "runway": "sasha"]
}

/// An animated sticker (artifact: overlays of type sticker): arrow · circle · underline · check · sparkle.
struct BTSticker: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: String
    var color: String
    var x: Double = 0.5
    var y: Double = 0.5
    var w: Double
    var rotation: Double = 0
    var start: Double
    var end: Double

    struct Spec { let kind, name, color: String; let aspect, w, intro, period: Double; var shaft = 0.36, head = 0.4 }
    static let specs: [Spec] = [
        Spec(kind: "arrow", name: "Bouncing arrow", color: "#FF2B2B", aspect: 2.5, w: 0.09, intro: 0, period: 0.7, shaft: 0.24, head: 0.32),
        Spec(kind: "circle", name: "Pulse circle", color: "#FF2B2B", aspect: 1, w: 0.36, intro: 0.35, period: 0.9),
        Spec(kind: "underline", name: "Underline", color: "#FF2B2B", aspect: 0.22, w: 0.5, intro: 0.4, period: 0),
        Spec(kind: "check", name: "Check mark", color: "#22C55E", aspect: 0.8, w: 0.2, intro: 0.45, period: 0),
        Spec(kind: "sparkle", name: "Sparkles", color: "#FFE14D", aspect: 1, w: 0.22, intro: 0, period: 1),
    ]
    static func spec(_ k: String) -> Spec { specs.first { $0.kind == k } ?? specs[0] }
    var spec: Spec { Self.spec(kind) }
}

/// Shot types: a second way to sort the same clips (artifact: SHOTS). Tags, so sections never change.
struct BTShot: Identifiable { let id, name: String; let color: UInt32; let hint: String
    static let all: [BTShot] = [
        BTShot(id: "doorway", name: "Doorway shock", color: 0xF97316, hint: "Hand over mouth, regretful look"),
        BTShot(id: "mirror", name: "Hands-on-hips / mirror", color: 0x8B5CF6, hint: "Stomach showing, matching set"),
        BTShot(id: "kitchen_dance", name: "Kitchen dance", color: 0xE8458B, hint: "Swaying, holding it up"),
        BTShot(id: "kitchen_drink", name: "Kitchen drinking / making it", color: 0xFF6F96, hint: "Sipping, stirring, drops"),
        BTShot(id: "broll", name: "Product B-roll", color: 0x7FE0B5, hint: "Dropper, sticks, honey-bear cup"),
        BTShot(id: "car", name: "Car selfie", color: 0x10B981, hint: "Talking to camera in the car"),
        BTShot(id: "runway", name: "Runway / other footage", color: 0x64748B, hint: "Footage that isn’t you"),
    ]
}
