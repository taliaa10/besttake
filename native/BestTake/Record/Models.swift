#if os(iOS)
import Foundation

struct Script: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var body: String
    var updated = Date()

    var wordCount: Int { body.split { $0.isWhitespace }.count }
    /// About 150 words a minute.
    var estSeconds: Int { Int((Double(wordCount) / 2.5).rounded()) }

    static let sample = Script(
        title: "How recording works (sample)",
        body: "Hey! This is a sample script so you can see how the prompter moves. Tap play and the words scroll up slowly near the camera, so your eyes stay close to the lens. Use the minus and plus buttons to change the speed, and the two A buttons to change the text size. Paste your real script from Trakr, hit record, then review your take before saving or sending it."
    )
}

struct Take: Codable, Identifiable, Equatable {
    var id = UUID()
    var fileName: String
    var label: String
    var date: Date
    var duration: Double
    var bytes: Int64
    var sent = false
    var inBatch: Bool? = nil
}

enum RetouchKey: String, CaseIterable, Identifiable, Codable {
    case smooth, brighten, tone, warmth, glow, hd, clean

    var id: String { rawValue }

    var short: String {
        switch self {
        case .smooth: return "Smooth"
        case .brighten: return "Brighten"
        case .tone: return "Tone"
        case .warmth: return "Warmth"
        case .glow: return "Glow"
        case .hd: return "HD"
        case .clean: return "Clean"
        }
    }

    var long: String {
        switch self {
        case .smooth: return "Smooth skin"
        case .brighten: return "Brighten"
        case .tone: return "Even tone"
        case .warmth: return "Warmth"
        case .glow: return "Glow"
        case .hd: return "HD detail"
        case .clean: return "Clean grain"
        }
    }
}

struct RetouchSettings: Codable, Equatable {
    var smooth: Double = 40
    var brighten: Double = 20
    var tone: Double = 15
    var warmth: Double = 10
    var glow: Double = 19
    var hd: Double = 51
    var clean: Double = 60

    subscript(key: RetouchKey) -> Double {
        get {
            switch key {
            case .smooth: return smooth
            case .brighten: return brighten
            case .tone: return tone
            case .warmth: return warmth
            case .glow: return glow
            case .hd: return hd
            case .clean: return clean
            }
        }
        set {
            switch key {
            case .smooth: smooth = newValue
            case .brighten: brighten = newValue
            case .tone: tone = newValue
            case .warmth: warmth = newValue
            case .glow: glow = newValue
            case .hd: hd = newValue
            case .clean: clean = newValue
            }
        }
    }
}

enum RetouchPreset: String, CaseIterable, Identifiable, Codable {
    case off, natural, softGlam, fullGlam, custom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .off: return "Off"
        case .natural: return "Natural"
        case .softGlam: return "Soft glam"
        case .fullGlam: return "Full glam"
        case .custom: return "Custom"
        }
    }

    /// nil means "use the saved custom values".
    var values: RetouchSettings? {
        switch self {
        case .off: return RetouchSettings(smooth: 0, brighten: 0, tone: 0, warmth: 0, glow: 0, hd: 0, clean: 0)
        case .natural: return RetouchSettings(smooth: 25, brighten: 10, tone: 10, warmth: 5, glow: 8, hd: 35, clean: 40)
        case .softGlam: return RetouchSettings(smooth: 40, brighten: 20, tone: 15, warmth: 10, glow: 19, hd: 51, clean: 60)
        case .fullGlam: return RetouchSettings(smooth: 65, brighten: 30, tone: 25, warmth: 15, glow: 35, hd: 45, clean: 60)
        case .custom: return nil
        }
    }
}

struct AppSettings: Codable, Equatable {
    var mirrorSaved = false
    var showCameraInfo = true
    var prompterStartsWithRecord = true
    var saveToPhotos = false
    var countdown = 0
    var prompterSpeed = 1.2
    var prompterFontSize: Double = 34
    var showPrompter = true
    var useFrontCamera = true
    /// Apple's Studio audio mix + loudness, applied a few seconds after each take.
    var studioAudio = true
}

extension AppSettings {
    /// Reads saved settings, filling in defaults for anything added in a newer version,
    /// so updating the app never wipes your scripts or settings.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        self.init()
        mirrorSaved = try c.decodeIfPresent(Bool.self, forKey: .mirrorSaved) ?? d.mirrorSaved
        showCameraInfo = try c.decodeIfPresent(Bool.self, forKey: .showCameraInfo) ?? d.showCameraInfo
        prompterStartsWithRecord = try c.decodeIfPresent(Bool.self, forKey: .prompterStartsWithRecord) ?? d.prompterStartsWithRecord
        saveToPhotos = try c.decodeIfPresent(Bool.self, forKey: .saveToPhotos) ?? d.saveToPhotos
        countdown = try c.decodeIfPresent(Int.self, forKey: .countdown) ?? d.countdown
        prompterSpeed = try c.decodeIfPresent(Double.self, forKey: .prompterSpeed) ?? d.prompterSpeed
        prompterFontSize = try c.decodeIfPresent(Double.self, forKey: .prompterFontSize) ?? d.prompterFontSize
        showPrompter = try c.decodeIfPresent(Bool.self, forKey: .showPrompter) ?? d.showPrompter
        useFrontCamera = try c.decodeIfPresent(Bool.self, forKey: .useFrontCamera) ?? d.useFrontCamera
        studioAudio = try c.decodeIfPresent(Bool.self, forKey: .studioAudio) ?? d.studioAudio
    }
}

enum TakeNaming {
    /// FirstTake_YYYY-MM-DD_HHMMSS_<label>.mp4
    static func fileName(date: Date, label: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        return "BestTake_\(f.string(from: date))_\(clean(label)).mp4"
    }

    /// Letters, numbers, - and _ only. Spaces become dashes. Empty becomes "take".
    static func clean(_ label: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let dashed = label.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "-")
        let kept = String(String.UnicodeScalarView(dashed.unicodeScalars.filter { allowed.contains($0) }))
        let short = String(kept.prefix(40))
        return short.isEmpty ? "take" : short
    }
}

#endif
