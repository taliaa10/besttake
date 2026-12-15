import Foundation

/// One recognized word (artifact: p.words). `auto` = an um/uh found from the audio, not the recognizer.
struct BTWord: Codable, Equatable {
    var w: String
    var start: Double
    var end: Double
    var auto = false
    var mid: Double { (start + end) / 2 }
}

struct CutSettings: Codable, Equatable {
    var bestTake = true
    var removeSilence = true
    var removeFillers = true
    var aggressiveFillers = false
    var minSilence = 0.12
    var padding = 0.04
    var overlapAudio = true
}

/// BestTake's AI cut, ported 1:1 from the artifact's engine.js:
/// best take (earlier attempts of a restarted line are cut, the best one kept),
/// dead air (silences cut, with breathing room), fillers (um / uh cut).
enum CutEngine {
    static let fillers: Set<String> = ["um", "umm", "uhm", "uh", "uhh", "er", "erm", "hmm", "hm", "mm", "mmm", "ah", "ahh", "eh"]
    static let restartCues = ["start over", "let me start", "let me redo", "redo that", "one more time", "try that again",
                              "take two", "hold on", "wait wait", "scratch that", "cut that", "do that again", "from the top"]

    static func norm(_ w: String) -> String {
        String(w.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" }.map(Character.init))
    }

    // MARK: prepare: tighten word ends with the loudness envelope (100/s), find unrecognized ums

    static func prepare(_ raw: [BTWord], env: [Float]) -> [BTWord] {
        var words = raw.map { BTWord(w: $0.w.lowercased(), start: $0.start, end: $0.end) }
        let sorted = env.sorted()
        func q(_ p: Double) -> Float { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(p * Double(sorted.count)))] }
        let floor = q(0.1), loud = q(0.9)
        let thr = floor + 0.12 * (loud - floor)
        func at(_ t: Double) -> Float { let i = Int(t * 100); return i >= 0 && i < env.count ? env[i] : 0 }
        for i in words.indices {
            var e = words[i].start + 0.1
            var t = words[i].start + 0.08
            while t <= words[i].end { if at(t) >= thr { e = t + 0.05 }; t += 0.01 }
            words[i].end = max(words[i].start + 0.08, min(words[i].end, e))
        }
        var out: [BTWord] = []
        for i in words.indices {
            out.append(words[i])
            guard i + 1 < words.count, !env.isEmpty else { continue }
            let a = words[i], b = words[i + 1]
            if b.start - a.end < 0.3 { continue }
            var runStart: Double?
            var t = a.end + 0.05
            while t <= b.start - 0.04 {
                let on = at(t) >= thr * 1.3
                if on && runStart == nil { runStart = t }
                if (!on || t + 0.01 > b.start - 0.04), let rs = runStart {
                    if t - rs >= 0.14 { out.append(BTWord(w: "um", start: rs, end: t, auto: true)) }
                    runStart = nil
                }
                t += 0.01
            }
        }
        var prevEnd = -9.0
        for i in out.indices where !out[i].auto {
            if out[i].w == "i" { out[i].w = "I" } else if out[i].w.hasPrefix("i'") { out[i].w = "I" + out[i].w.dropFirst() }
            if out[i].start - prevEnd > 0.7 { out[i].w = out[i].w.prefix(1).uppercased() + out[i].w.dropFirst() }
            prevEnd = out[i].end
        }
        return out.sorted { $0.start < $1.start }
    }

    // MARK: phrases + takes

    static func lcs(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: b.count + 1), cur = prev
        for i in 1...a.count {
            for j in 1...b.count { cur[j] = a[i - 1] == b[j - 1] ? prev[j - 1] + 1 : max(prev[j], cur[j - 1]) }
            prev = cur
        }
        return prev[b.count]
    }

    static func isRetake(_ a: [String], _ b: [String]) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a.count == 1 { return b.count > 1 && a[0] == b[0] }
        let head = Array(b.prefix(a.count + 2))
        if Double(lcs(a, head)) / Double(a.count) < (a.count <= 4 ? 0.75 : 0.6) { return false }
        let b3 = b.prefix(3)
        return b3.contains(a[0]) || (a.count > 1 && b3.contains(a[1]))
    }

    static func similar(_ a: [String], _ b: [String]) -> Bool {
        if isRetake(a, b) || isRetake(b, a) { return true }
        return min(a.count, b.count) >= 2 && Double(lcs(a, b)) / Double(max(a.count, b.count)) >= 0.55
    }

    static func isCue(_ toks: [String]) -> Bool {
        let s = toks.joined(separator: " ")
        return toks.count <= 7 && restartCues.contains { s.contains($0) }
    }

    struct Phrase { var idx: [Int]; var restart: Bool; var toks: [String]; var start: Double; var end: Double }

    static func phrasesOf(_ words: [BTWord]) -> [Phrase] {
        var phrases: [[Int]] = []
        var cur: [Int] = []
        var prev: Int?
        for (i, w) in words.enumerated() {
            let n = norm(w.w)
            if w.auto || fillers.contains(n) || n.isEmpty { continue }
            if !cur.isEmpty, let p = prev, w.start - words[p].end > 0.45 { phrases.append(cur); cur = [] }
            cur.append(i); prev = i
        }
        if !cur.isEmpty { phrases.append(cur) }
        var split: [[Int]] = []
        var restarted = Set<Int>()
        for p in phrases {
            let t = p.map { norm(words[$0].w) }
            var s0 = 0
            var k = s0 + 2
            while k < p.count - 1 {
                let a = Array(t[s0..<min(t.count, s0 + 3)]), b = Array(t[k..<min(t.count, k + 3)])
                let m1 = a.count > 0 && b.count > 0 && a[0] == b[0] && lcs(a, b) >= 2
                let m2 = a.count > 2 && b.count > 2 && a[1] == b[1] && a[2] == b[2]
                if b.count >= 2 && (m1 || m2) {
                    split.append(Array(p[s0..<k])); s0 = k; k = s0 + 1; restarted.insert(p[s0])
                }
                k += 1
            }
            split.append(Array(p[s0...]))
        }
        return split.filter { !$0.isEmpty }.map { idx in
            Phrase(idx: idx, restart: restarted.contains(idx[0]), toks: idx.map { norm(words[$0].w) },
                   start: words[idx[0]].start, end: words[idx[idx.count - 1]].end)
        }
    }

    struct Take { var phrases: [Int]; var start: Double; var end: Double; var text: String; var toks: [String]; var score = 0.0; var fillers = 0; var stutters = 0; var complete = 1.0 }
    struct Group { var takes: [Take]; var best = 0 }

    static func takeGroups(_ words: [BTWord]) -> (groups: [Group], phrases: [Phrase], cue: [Bool]) {
        let ph = phrasesOf(words)
        let cue = ph.map { isCue($0.toks) }
        let real = ph.indices.filter { !cue[$0] }
        var groups: [Group] = []
        var r = 0
        while r < real.count {
            var found: Int?
            for k in (r + 1)..<min(r + 4, real.count) {
                if similar(ph[real[r]].toks, ph[real[k]].toks) || (k == r + 1 && ph[real[k]].restart) { found = k; break }
            }
            guard let f = found else { r += 1; continue }
            let L = f - r
            var takes: [[Int]] = [Array(real[r..<f])]
            var next = f
            while next < real.count {
                let block = Array(real[next..<min(real.count, next + L)])
                let pairs = block.enumerated().map { x, pi in similar(ph[x < takes[0].count ? takes[0][x] : takes[0][0]].toks, ph[pi].toks) }
                let lastFirst = takes[takes.count - 1][0]
                let restartOk = L == 1 && ph[block[0]].restart && (real.firstIndex(of: lastFirst).map { $0 + 1 < real.count && real[$0 + 1] == block[0] } ?? false)
                if !restartOk && !similar(ph[lastFirst].toks, ph[block[0]].toks) && !similar(ph[takes[0][0]].toks, ph[block[0]].toks) { break }
                if L > 1 && pairs.filter({ $0 }).count < Int((Double(L) / 2).rounded(.up)) { break }
                takes.append(block); next += block.count
            }
            if takes.count >= 2 {
                let t = takes.map { b -> Take in
                    let ws = b.flatMap { ph[$0].idx }
                    return Take(phrases: b, start: ph[b[0]].start, end: ph[b[b.count - 1]].end,
                                text: ws.map { words[$0].w }.joined(separator: " "), toks: b.flatMap { ph[$0].toks })
                }
                groups.append(Group(takes: t))
                r = next
            } else { r += 1 }
        }
        return (groups, ph, cue)
    }

    /// Scores each take: finished the line, clean delivery (no ums / stumbles / long gaps), pacing.
    static func score(_ groups: inout [Group], _ words: [BTWord]) {
        var rates: [Double] = []
        for g in groups { for t in g.takes { rates.append(Double(t.toks.count) / max(0.3, t.end - t.start)) } }
        rates.sort()
        let medRate = rates.isEmpty ? 2.5 : rates[rates.count / 2]
        func clean(_ tk: [String]) -> [String] { tk.enumerated().filter { $0.offset == 0 || $0.element != tk[$0.offset - 1] }.map(\.element) }
        for gi in groups.indices {
            let ref = groups[gi].takes.map { clean($0.toks) }.max { $0.count < $1.count } ?? []
            for ti in groups[gi].takes.indices {
                var t = groups[gi].takes[ti]
                let inside = words.filter { $0.mid >= t.start - 0.05 && $0.mid <= t.end + 0.05 }
                let fill = inside.filter { $0.auto || fillers.contains(norm($0.w)) }.count
                let sp = inside.filter { !$0.auto && !fillers.contains(norm($0.w)) }
                var stutters = 0, gaps = 0
                if sp.count > 1 { for i in 1..<sp.count {
                    if norm(sp[i].w) == norm(sp[i - 1].w) { stutters += 1 }
                    if sp[i].start - sp[i - 1].end > 0.8 { gaps += 1 }
                } }
                let complete = ref.isEmpty ? 1 : Double(lcs(clean(t.toks), ref)) / Double(ref.count)
                let rate = Double(t.toks.count) / max(0.3, t.end - t.start)
                let paceOff = min(1, abs(rate - medRate) / medRate)
                t.score = 100 * complete - 8 * Double(fill) - 6 * Double(stutters) - 5 * Double(gaps) - 15 * paceOff + (ti == groups[gi].takes.count - 1 ? 4 : 0)
                t.fillers = fill; t.stutters = stutters; t.complete = complete
                groups[gi].takes[ti] = t
            }
            groups[gi].best = groups[gi].takes.indices.max { groups[gi].takes[$0].score < groups[gi].takes[$1].score } ?? 0
        }
    }

    enum Tag { case filler, retake }

    static func tag(_ words: [BTWord], _ s: CutSettings, ai: [[Int]]? = nil) -> [Tag?] {
        var fill = fillers
        if s.aggressiveFillers { fill.insert("like") }
        var tags: [Tag?] = words.map { (s.removeFillers && ($0.auto || fill.contains(norm($0.w)))) ? .filler : nil }
        guard s.bestTake else { return tags }
        // The AI chose the exact words to cut (artifact: ai.cuts, exact): use those, plus spoken restart cues.
        if let ai, !ai.isEmpty {
            for r in ai where r.count == 2 {
                let a = max(0, r[0]), b = min(words.count - 1, r[1])
                if a <= b { for i in a...b { tags[i] = .retake } }
            }
            let ph = phrasesOf(words)
            for p in ph where isCue(p.toks) { for i in p.idx { tags[i] = .retake } }
            return tags
        }
        var (groups, phrases, cue) = takeGroups(words)
        score(&groups, words)
        for (pi, p) in phrases.enumerated() where cue[pi] { for i in p.idx { tags[i] = .retake } }
        for g in groups {
            for (ti, t) in g.takes.enumerated() where ti != g.best {
                for (i, w) in words.enumerated() where w.mid >= t.start - 0.01 && w.mid <= t.end + 0.01 { tags[i] = .retake }
            }
        }
        return tags
    }

    // MARK: tighten: cut everything between words that isn't speech (wave = peaks, 50/s)

    static func tighten(_ segs: [BTSegment], wave: [Float], words: [BTWord], s: CutSettings, voice: [UInt8]) -> [BTSegment] {
        let spoken = words.filter { !$0.auto }
        guard s.removeSilence, !spoken.isEmpty, wave.count >= 10 else { return segs }
        let R = 50.0, n = wave.count
        var sm = [Float](repeating: 0, count: n)
        for i in 0..<n { var a: Float = 0, c: Float = 0; for k in (i - 1)...(i + 1) where k >= 0 && k < n { a += wave[k]; c += 1 }; sm[i] = a / c }
        let sorted = sm.sorted()
        func q(_ p: Double) -> Float { sorted[min(sorted.count - 1, Int(p * Double(sorted.count)))] }
        let floor = q(0.1), loud = q(0.92)
        if loud - floor < 0.04 { return segs }
        let thr = floor + 0.1 * (loud - floor)
        var islands: [(Double, Double)] = []
        var st: Int?
        for i in 0...n {
            let on = i < n && sm[i] >= thr
            if on && st == nil { st = i }
            if !on, let s0 = st { islands.append((Double(s0) / R, Double(i) / R)); st = nil }
        }
        var joined: [(Double, Double)] = []
        for (a, b) in islands {
            if let last = joined.last, a - last.1 < 0.12 { joined[joined.count - 1].1 = b } else { joined.append((a, b)) }
        }
        var midOf: [Int: Double] = [:]
        for (wi, w) in spoken.enumerated() {
            var m = w.mid
            if !joined.contains(where: { m >= $0.0 && m <= $0.1 }) {
                var best: (Double, Double)?; var bd = 0.4
                for (a, b) in joined { let d = m < a ? a - m : m - b; if d < bd { bd = d; best = (a, b) } }
                if let best { m = min(best.1, max(best.0, m)) }
            }
            midOf[wi] = m
        }
        let LEAD = 0.07, TAIL = 0.16, PAD = 0.03, NEAR = 0.3
        let V = voice, hasV = V.count > 10
        func voiceStart(_ t0: Double, _ t1: Double) -> Double? {
            var i = max(0, Int((t0 * R).rounded()))
            while i <= Int((t1 * R).rounded()) && i + 1 < V.count { if V[i] != 0 && V[i + 1] != 0 { return Double(i) / R }; i += 1 }
            return nil
        }
        func voiceEnd(_ t: Double) -> Double? {
            guard !V.isEmpty else { return nil }
            var i = min(V.count - 1, Int((t * R).rounded())); let lim = Int(((t - 0.6) * R).rounded())
            while i > lim && i > 0 && V[i] == 0 { i -= 1 }
            if V[max(0, i)] == 0 { return nil }
            let top = min(V.count - 1, Int(((t + 0.4) * R).rounded()))
            while i < top && ((i + 1 < V.count && V[i + 1] != 0) || (i + 2 < V.count && V[i + 2] != 0)) { i += 1 }
            return Double(i + 1) / R
        }
        func onset(_ t: Double) -> Double {
            var bi = -1; var br = 0.25 * (loud - floor)
            var i = max(1, Int(((t - 0.1) * R).rounded()))
            while i <= min(n - 2, Int(((t + 0.12) * R).rounded())) {
                let rise = max(sm[i + 1], sm[i]) - sm[i - 1]
                if rise > br { br = rise; bi = i }
                i += 1
            }
            return bi < 0 ? t : min(t + 0.05, max(t - 0.1, Double(bi) / R))
        }
        var out: [BTSegment] = []
        for g in segs {
            if !g.keep || g.reason == "unheard" { out.append(g); continue }
            let wsIdx = spoken.indices.filter { spoken[$0].mid >= g.start && spoken[$0].mid < g.end }
            var spans: [(Double, Double)] = []
            for (ia, ib) in joined {
                let a0 = max(ia, g.start), b0 = min(ib, g.end)
                if b0 - a0 < 0.04 { continue }
                let hit = wsIdx.filter { spoken[$0].end + NEAR > a0 && spoken[$0].start - NEAR < b0 }
                if hit.isEmpty { continue }
                let first = hit.map { spoken[$0].start }.min()!, last = hit.map { spoken[$0].end }.max()!
                var a = max(a0, onset(first) - LEAD) - PAD, b = min(b0, last + TAIL) + PAD
                if hasV {
                    let vs = voiceStart(first - 0.15, min(first + 0.6, last)), ve = voiceEnd(last)
                    let ov = s.overlapAudio
                    if let vs { a = max(a, max(a0, vs - (ov ? 0.04 : 0.09)) - PAD) }
                    // the end of a clip: let the last word finish ("toner", not "tone"). The quiet end of a word
                    // can dip under the loudness line, so follow the voice itself, plus a little room
                    let tail = ov ? 0.12 : 0.16
                    if let ve { b = min(max(b0, ve + tail) + PAD, max(b, ve + tail + PAD), max(ve + (ov ? 0.16 : 0.24), last - 0.15) + PAD) }
                }
                spans.append((max(g.start, a), min(g.end, b)))
            }
            spans = spans.filter { sp in sp.1 - sp.0 >= 0.25 || wsIdx.contains { let m = midOf[$0] ?? 0; return m >= sp.0 && m <= sp.1 } }
            var keep: [(Double, Double)] = []
            for (a, b) in spans.sorted(by: { $0.0 < $1.0 }) {
                let prev = wsIdx.map { spoken[$0] }.filter { $0.end <= a + 0.05 }.max { $0.end < $1.end }
                if let l = keep.last, a - l.1 < 0.1 || naturalPause(a - l.1, after: prev) { keep[keep.count - 1].1 = max(l.1, b) } else { keep.append((a, b)) }
            }
            if keep.isEmpty { var c = g; c.keep = false; c.reason = "silence"; out.append(c); continue }
            var t = g.start
            for (a0, b) in keep {
                var a = max(a0, t)
                if b - a < 0.12 { continue }
                if a - t > 0.02 { var c = seg(g, t, a, keep: false); c.reason = "silence"; out.append(c) } else { a = t }
                out.append(seg(g, a, b, keep: true))
                t = b
            }
            if g.end - t > 0.001 { var c = seg(g, t, g.end, keep: false); c.reason = "silence"; out.append(c) }
        }
        var merged: [BTSegment] = []
        for g in out {
            if let last = merged.last, !last.keep, !g.keep { merged[merged.count - 1].end = g.end; if last.reason == "silence" { merged[merged.count - 1].reason = g.reason } }
            else { merged.append(g) }
        }
        return merged
    }

    private static func seg(_ g: BTSegment, _ a: Double, _ b: Double, keep: Bool) -> BTSegment {
        var s = g; s.id = UUID(); s.start = (a * 1000).rounded() / 1000; s.end = (b * 1000).rounded() / 1000; s.keep = keep; return s
    }

    /// A short breath between words is part of how you talk, not dead air: cutting 0.1 s out of
    /// "dirt, oil, sebum" makes a list sound choppy. Pauses under 0.25 s always stay, and after a
    /// comma (a list, a clause) pauses up to 0.6 s stay.
    static func naturalPause(_ gap: Double, after w: BTWord?) -> Bool {
        if gap < 0.25 { return true }
        guard let t = w?.w.trimmingCharacters(in: .whitespaces), let last = t.last else { return false }
        return gap < 0.6 && [",", ";", ":"].contains(last)
    }

    // MARK: build

    static func build(words raw: [BTWord], duration: Double, s: CutSettings, wave: [Float], voice: [UInt8], ai: [[Int]]? = nil) -> [BTSegment] {
        let words = raw.sorted { $0.start < $1.start }
        guard duration > 0 else { return [] }
        if words.isEmpty { return tighten([BTSegment(start: 0, end: duration)], wave: wave, words: words, s: s, voice: voice) }
        let tags = tag(words, s, ai: ai)
        let pad = s.padding, minSil = s.minSilence
        var iv: [(Double, Double)] = []
        var lastKept: Int?
        for (i, w) in words.enumerated() {
            if tags[i] != nil { continue }
            let prevEnd = i > 0 ? words[i - 1].end : 0, nextStart = i + 1 < words.count ? words[i + 1].start : duration
            let st = max(0, w.start - min(pad, max(0, (w.start - prevEnd) / 2)))
            // speech-to-text often stamps a word's end a little early: leave room, the tighten step trims to where the voice stops
            let en = min(duration, w.end + min(max(pad, 0.3), max(0, (nextStart - w.end) / 2)))
            let contiguous = lastKept == i - 1
            let gap = lastKept.map { w.start - words[$0].end }
            if !iv.isEmpty && contiguous && (!s.removeSilence || (gap ?? 0) <= minSil || naturalPause(gap ?? 0, after: lastKept.map { words[$0] })) { iv[iv.count - 1].1 = max(iv[iv.count - 1].1, en) }
            else { iv.append((st, en)) }
            lastKept = i
        }
        if !s.removeSilence && !iv.isEmpty { iv[0].0 = 0; iv[iv.count - 1].1 = duration }
        // safety net: you're clearly talking but there are no words (speech-to-text missed it): never cut that as dead air
        let unheard = AudioAnalysis.unheard(words, voice: voice, duration: duration)
        if !unheard.isEmpty {
            iv = (iv + unheard).sorted { $0.0 < $1.0 }
            var m: [(Double, Double)] = []
            for x in iv { if let l = m.last, x.0 <= l.1 { m[m.count - 1].1 = max(l.1, x.1) } else { m.append(x) } }
            iv = m
        }
        // why a stretch was cut (artifact: reason): retake › filler › silence
        func why(_ a: Double, _ b: Double) -> String {
            let inside = words.indices.filter { words[$0].mid >= a && words[$0].mid < b }.map { tags[$0] }
            return inside.contains(.retake) ? "retake" : inside.contains(.filler) ? "filler" : "silence"
        }
        var segs: [BTSegment] = []
        var t = 0.0
        for (a0, b) in iv {
            var a = a0
            if a - t > 0.04 { segs.append(BTSegment(start: t, end: a, keep: false, reason: why(t, a))) }
            else if !segs.isEmpty { segs[segs.count - 1].end = a } else { a = 0 }
            segs.append(BTSegment(start: a, end: b))
            t = b
        }
        if duration - t > 0.04 { segs.append(BTSegment(start: t, end: duration, keep: false, reason: why(t, duration))) }
        else if !segs.isEmpty { segs[segs.count - 1].end = duration }
        if segs.isEmpty { segs.append(BTSegment(start: 0, end: duration, keep: false)) }
        for i in segs.indices where segs[i].keep && unheard.contains(where: { $0.0 < segs[i].end && $0.1 > segs[i].start })
            && !words.contains(where: { $0.mid >= segs[i].start && $0.mid < segs[i].end }) { segs[i].reason = "unheard" }
        return tighten(segs, wave: wave, words: words, s: s, voice: voice)
    }

    // MARK: chunks for the AI (artifact: Engine.chunksOf)

    struct Chunk { var id: Int; var idx: [Int]; var toks: [String]; var start: Double; var end: Double; var text: String }

    /// Numbered pieces of speech for the AI. A lowercase piece right after a short pause rejoins the
    /// one before it; a line said again with no stop in between is split into a new piece.
    static func chunksOf(_ words: [BTWord]) -> [Chunk] {
        struct P { var idx: [Int]; var toks: [String]; var start: Double; var end: Double; var heads: [[String]] }
        var ph: [P] = []
        for p in phrasesOf(words) {
            let w0 = words[p.idx[0]].w
            let lower = w0.first.map { $0.isLowercase } ?? false
            if var prev = ph.last {
                let again = prev.heads.contains { h in h.first == p.toks.first && (p.toks.count < 2 || (h.count > 1 && h[1] == p.toks[1])) }
                if !p.restart && !again && lower && p.start - prev.end < 0.9 {
                    prev.idx += p.idx; prev.toks += p.toks; prev.end = p.end; prev.heads.append(Array(p.toks.prefix(2)))
                    ph[ph.count - 1] = prev
                    continue
                }
            }
            ph.append(P(idx: p.idx, toks: p.toks, start: p.start, end: p.end, heads: [Array(p.toks.prefix(2))]))
        }
        var fin: [(idx: [Int], toks: [String])] = []
        for p in ph {
            var s0 = 0
            var k = 2
            while k + 1 < p.toks.count {
                let third = (s0 + 2 < p.toks.count && k + 2 < p.toks.count) ? p.toks[k + 2] == p.toks[s0 + 2] : true
                if k - s0 >= 2 && p.toks[k] == p.toks[s0] && p.toks[k + 1] == p.toks[s0 + 1] && third {
                    fin.append((Array(p.idx[s0..<k]), Array(p.toks[s0..<k]))); s0 = k
                }
                k += 1
            }
            fin.append((Array(p.idx[s0...]), Array(p.toks[s0...])))
        }
        return fin.enumerated().filter { !$0.element.idx.isEmpty }.enumerated().map { n, e in
            let (idx, toks) = e.element
            return Chunk(id: n, idx: idx, toks: toks, start: words[idx[0]].start, end: words[idx[idx.count - 1]].end,
                         text: idx.map { words[$0].w }.joined(separator: " "))
        }
    }
}
