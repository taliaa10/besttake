import Foundation

/// Learning from your edits (artifact: learnFrom / tpLearnFrom / learnedSummary / applyLearned).
/// Every video you approve teaches BestTake; it starts changing new cuts after 3. All local math.
struct BTLesson: Codable, Equatable {
    var at = Date()
    var restored: [String] = []        // lines the AI cut that you put back
    var cut: [String] = []             // lines the AI kept that you cut
    var cutWhere: [String] = []        // start · middle · end
    var dStart: [Double] = []
    var dEnd: [Double] = []
    var speed: Double = 1
    var captions = false
}

struct BTTPLesson: Codable, Equatable {
    var at = Date()
    var out: [String] = []             // clips you took out or swapped
    var into: [String] = []            // clips you added
    var kept: [String] = []
    var text: [Double]?                // dx, dy, size ratio
    var speed: Double = 1
}

struct BTLearned: Codable, Equatable {
    var off = false
    var heads: [String: BTLesson] = [:]
    var posts: [String: BTTPLesson] = [:]
}

enum Learning {
    private static func mean(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
    private static func agree(_ a: [Double]) -> Bool { !a.isEmpty && Double(max(a.filter { $0 > 0 }.count, a.filter { $0 < 0 }.count)) / Double(a.count) >= 0.7 }

    /// The words said between a and b in the original video.
    private static func text(_ p: BTProject, _ a: Double, _ b: Double) -> String {
        p.words.filter { !$0.auto && $0.mid >= a && $0.mid < b }.map(\.w).joined(separator: " ")
    }

    /// Called when you approve a video.
    static func learn(from p: BTProject, into s: inout BTLearned) {
        guard !s.off, !p.isDemo else { return }
        if p.kind == .textPost { learnPost(p, &s); return }
        guard !p.baseline.isEmpty else { return }
        var L = BTLesson()
        let dur = p.sourceDuration
        let fin = p.segments.filter { $0.source == nil }
        for f in fin {
            let mid = (f.start + f.end) / 2
            guard let b = p.baseline.first(where: { mid >= $0.start && mid < $0.end }) else { continue }
            let t = text(p, f.start, f.end)
            if f.keep && !b.keep && t.split(separator: " ").count >= 2 { L.restored.append(String(t.prefix(140))) }
            if !f.keep && b.keep && !t.isEmpty { L.cut.append(String(t.prefix(140))); L.cutWhere.append(mid < dur * 0.15 ? "start" : mid > dur * 0.85 ? "end" : "middle") }
            if f.keep && b.keep {
                let ov = min(f.end, b.end) - max(f.start, b.start)
                if ov > 0.5 * (b.end - b.start) {
                    if abs(f.start - b.start) < 1 { L.dStart.append(f.start - b.start) }
                    if abs(f.end - b.end) < 1 { L.dEnd.append(f.end - b.end) }
                }
            }
        }
        let sp = fin.filter(\.keep).map(\.speed).sorted()
        L.speed = sp.isEmpty ? 1 : sp[sp.count / 2]
        L.captions = p.captions.enabled
        s.heads[p.id.uuidString] = L
        trim(&s.heads)
    }

    private static func learnPost(_ p: BTProject, _ s: inout BTLearned) {
        var L = BTTPLesson()
        let base = p.tpBase
        var fin: [String] = []
        for c in Set(p.segments.compactMap(\.clip)) {
            if p.segments.contains(where: { $0.clip == c && $0.keep }) { fin.append(c) } else { L.out.append(c) }
        }
        if let base {
            for id in base.clips where !fin.contains(id) && !L.out.contains(id) { L.out.append(id) }
            for id in fin { if base.clips.contains(id) { L.kept.append(id) } else { L.into.append(id) } }
        } else { L.kept = fin }
        let tx = p.texts.filter { base?.texts.contains($0.id.uuidString) ?? true }
        if !tx.isEmpty {
            let t0 = base?.text ?? [0.5, 0.3, 64]
            L.text = [mean(tx.map { $0.x - t0[0] }), mean(tx.map { $0.y - t0[1] }), mean(tx.map { $0.px / max(1, t0[2]) })]
        }
        let sp = p.segments.filter(\.keep).map(\.speed).sorted()
        L.speed = sp.isEmpty ? 1 : sp[sp.count / 2]
        s.posts[p.id.uuidString] = L
        trim(&s.posts)
    }

    private static func trim<T>(_ d: inout [String: T]) where T: Codable {
        guard d.count > 40 else { return }
        let keys = d.keys.sorted { a, b in
            let da = (d[a] as? BTLesson)?.at ?? (d[a] as? BTTPLesson)?.at ?? .distantPast
            let db = (d[b] as? BTLesson)?.at ?? (d[b] as? BTTPLesson)?.at ?? .distantPast
            return da > db
        }
        for k in keys.dropFirst(40) { d.removeValue(forKey: k) }
    }

    // MARK: Talking heads

    struct Heads { var n = 0; var trimStart = 0.0; var trimEnd = 0.0; var speed = 0.0; var captions = false; var restored = 0; var cut = 0; var cutsStart = 0 }

    static func heads(_ s: BTLearned) -> Heads {
        let L = Array(s.heads.values), n = L.count
        var h = Heads(n: n)
        let dS = L.flatMap(\.dStart), dE = L.flatMap(\.dEnd)
        if n >= 3 && dS.count >= 5 && abs(mean(dS)) >= 0.03 { h.trimStart = max(-0.3, min(0.3, mean(dS))) }
        if n >= 3 && dS.count >= 5 && abs(mean(dE)) >= 0.03 { h.trimEnd = max(-0.3, min(0.3, mean(dE))) }
        var counts: [Double: Int] = [:]; for l in L { counts[l.speed, default: 0] += 1 }
        if let top = counts.max(by: { $0.value < $1.value }), n >= 3, Double(top.value) / Double(n) >= 0.7, top.key != 1 { h.speed = top.key }
        h.captions = n >= 3 && Double(L.filter(\.captions).count) / Double(n) >= 0.7
        h.restored = L.flatMap(\.restored).count; h.cut = L.flatMap(\.cut).count
        h.cutsStart = L.flatMap(\.cutWhere).filter { $0 == "start" }.count
        return h
    }

    /// After an AI cut: your usual edge trims, speed and captions.
    static func apply(to p: inout BTProject, _ s: BTLearned) {
        guard !s.off else { return }
        let m = heads(s)
        var segs = p.segments
        if m.trimStart != 0 || m.trimEnd != 0 {
            for i in segs.indices where segs[i].keep {
                if m.trimStart != 0, i > 0, !segs[i - 1].keep {
                    let t = min(segs[i].end - 0.15, max(segs[i - 1].start + 0.02, segs[i].start + m.trimStart)); segs[i - 1].end = t; segs[i].start = t
                }
                if m.trimEnd != 0, i + 1 < segs.count, !segs[i + 1].keep {
                    let t = max(segs[i].start + 0.15, min(segs[i + 1].end - 0.02, segs[i].end + m.trimEnd)); segs[i + 1].start = t; segs[i].end = t
                }
            }
        }
        if m.speed != 0 { for i in segs.indices where segs[i].keep { segs[i].speed = m.speed } }
        p.segments = segs
        if m.captions { p.captions.enabled = true }
    }

    // MARK: Text posts

    struct Posts { var n = 0; var avoid = Set<String>(); var scores: [String: (out: Int, into: Int, kept: Int)] = [:]; var text: [Double]?; var speed = 0.0
        func weight(_ id: String) -> Double { guard let s = scores[id] else { return 1 }; return max(0.2, (1 + Double(s.into) * 1.5 + Double(s.kept) * 0.3) / Double(1 + s.out)) }
    }

    static func posts(_ s: BTLearned) -> Posts {
        let L = Array(s.posts.values), n = L.count
        var m = Posts(n: n)
        for l in L {
            for id in l.out { m.scores[id, default: (0, 0, 0)].out += 1 }
            for id in l.into { m.scores[id, default: (0, 0, 0)].into += 1 }
            for id in l.kept { m.scores[id, default: (0, 0, 0)].kept += 1 }
        }
        m.avoid = Set(m.scores.filter { $0.value.out >= 2 && $0.value.out > $0.value.into + $0.value.kept }.map(\.key))
        let T = L.compactMap(\.text)
        if T.count >= 3 {
            let dx = T.map { $0[0] }, dy = T.map { $0[1] }, sr = T.map { $0[2] - 1 }
            let t = [abs(mean(dx)) >= 0.02 && agree(dx) ? max(-0.3, min(0.3, mean(dx))) : 0,
                     abs(mean(dy)) >= 0.02 && agree(dy) ? max(-0.4, min(0.5, mean(dy))) : 0,
                     abs(mean(sr)) >= 0.05 && agree(sr) ? max(0.6, min(1.6, 1 + mean(sr))) : 1]
            if t[0] != 0 || t[1] != 0 || t[2] != 1 { m.text = t }
        }
        var counts: [Double: Int] = [:]; for l in L { counts[l.speed, default: 0] += 1 }
        if let top = counts.max(by: { $0.value < $1.value }), n >= 3, Double(top.value) / Double(n) >= 0.7, top.key != 1 { m.speed = top.key }
        return m
    }

    /// The lines shown in Products & settings › Learning.
    static func summary(_ s: BTLearned) -> [String] {
        var out: [String] = []
        let h = heads(s)
        if h.n == 0 { out.append("Talking heads: nothing yet. Every video you approve teaches it: lines you restore or cut, how you trim clip edges, your speed and captions.") }
        else {
            out.append("Talking heads: learned from \(h.n) approved video\(h.n > 1 ? "s" : "")\(h.n < 3 ? " (it starts changing new cuts after 3)" : "").")
            if h.restored > 0 { out.append("You put back \(h.restored) line\(h.restored > 1 ? "s" : "") the AI cut.") }
            if h.cut > 0 { out.append("You cut \(h.cut) line\(h.cut > 1 ? "s" : "") the AI kept\(h.cutsStart >= 2 ? ", often the chatter before your script starts" : "").") }
            if h.trimStart != 0 || h.trimEnd != 0 {
                var parts: [String] = []
                if h.trimStart != 0 { parts.append((h.trimStart > 0 ? "trims " : "adds ") + String(format: "%.2fs at the start", abs(h.trimStart))) }
                if h.trimEnd != 0 { parts.append((h.trimEnd < 0 ? "trims " : "adds ") + String(format: "%.2fs at the end", abs(h.trimEnd))) }
                out.append("Clip edges: " + parts.joined(separator: ", ") + ".")
            } else { out.append("Clip edges: no steady pattern yet, so it leaves them as the AI cuts them.") }
            if h.speed != 0 { out.append("Speed: starts every video at \(EditorModel.speedLabel(h.speed)).") }
            if h.captions { out.append("Captions: turned on by default.") }
        }
        let m = posts(s)
        if m.n == 0 { out.append("Text posts: nothing yet. Every text post you approve teaches it: clips you swap or delete, where you move the text and how big, and speed.") }
        else {
            out.append("Text posts: learned from \(m.n) approved post\(m.n > 1 ? "s" : "")\(m.n < 3 ? " (it starts changing new posts after 3)" : "").")
            if !m.avoid.isEmpty { out.append("Skipping \(m.avoid.count) clip\(m.avoid.count > 1 ? "s" : "") you keep taking out.") }
            let liked = m.scores.filter { $0.value.into >= 2 }.count
            if liked > 0 { out.append("Picking \(liked) clip\(liked > 1 ? "s" : "") you keep adding more often.") }
            if let t = m.text {
                var p: [String] = []
                if t[1] != 0 { p.append(t[1] < 0 ? "higher" : "lower") }
                if t[0] != 0 { p.append(t[0] < 0 ? "more left" : "more right") }
                if t[2] != 1 { p.append("\(Int((t[2] * 100).rounded()))% size") }
                out.append("Text: puts it " + p.joined(separator: ", ") + ".")
            }
            if m.speed != 0 { out.append("Speed: starts every post at \(EditorModel.speedLabel(m.speed)).") }
        }
        return out
    }
}

/// What BestTake made for a text post, so learning can tell what you changed (artifact: tpBase).
struct BTTPBase: Codable, Equatable {
    var clips: [String]
    var texts: [String]
    var text: [Double]                 // x, y, size it started with
}
