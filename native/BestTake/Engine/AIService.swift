import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The AI steps of the cut, the same two the web app asks Claude for:
///  1. fix words the speech-to-text misheard ("expolate" → "exfoliate"), word for word so timing never moves;
///  2. choose which numbered pieces of speech to KEEP so the video is one clean pass of the script.
/// Order: Claude (your API key) → Apple Intelligence on this device (if on and available) → nothing (the rules do it).
enum AIService {
    static let claudeModel = "claude-sonnet-5-5"

    // MARK: API key (Keychain, never in the code or the synced settings)

    private static let service = "com.mslialove.besttake.anthropic"

    static var apiKey: String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        let k = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return k.isEmpty ? nil : k
    }

    static func setAPIKey(_ key: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static var appleAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) { return SystemLanguageModel.default.availability == .available }
        #endif
        return false
    }

    // MARK: Asking a model

    enum Source: String { case claude, apple }

    /// Sends one prompt. Tries Claude, then Apple Intelligence (short prompts only), returns the reply text.
    static func ask(_ prompt: String, offlineOK: Bool, maxTokens: Int = 4000) async -> (String, Source)? {
        if let key = apiKey, let text = try? await claude(prompt, key: key, maxTokens: maxTokens) { return (text, .claude) }
        if offlineOK, prompt.count < 9000, let text = await apple(prompt) { return (text, .apple) }
        return nil
    }

    private static func claude(_ prompt: String, key: String, maxTokens: Int) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = ["model": claudeModel, "max_tokens": maxTokens,
                                   "messages": [["role": "user", "content": prompt]]]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = obj["content"] as? [[String: Any]] else {
            lastError = String(data: data, encoding: .utf8).map { String($0.prefix(200)) }
            throw URLError(.badServerResponse)
        }
        lastError = nil
        return content.compactMap { $0["text"] as? String }.joined()
    }

    /// Last Claude error (shown in settings when "Test" fails).
    nonisolated(unsafe) static var lastError: String?

    private static func apple(_ prompt: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else { return nil }
            let session = LanguageModelSession()
            return try? await session.respond(to: prompt).content
        }
        #endif
        return nil
    }

    /// The first JSON object or array in a reply (models sometimes wrap it in ```json fences).
    static func json(_ text: String) -> Any? {
        guard let a = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        let close: Character = text[a] == "{" ? "}" : "]"
        guard let b = text.lastIndex(of: close), a < b else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8))
    }

    /// Quick check for the settings screen.
    static func test() async -> String {
        guard let key = apiKey else { return "No API key saved" }
        do { _ = try await claude("Reply with the word OK.", key: key, maxTokens: 5); return "Claude is connected ✓" }
        catch { return "Couldn't reach Claude: " + (lastError ?? error.localizedDescription) }
    }

    // MARK: 1. Proofread (artifact: claudeFixWords)

    /// Fixes misheard words in place. Returns which model did it, or nil.
    static func fixWords(_ words: inout [BTWord], offlineOK: Bool) async -> Source? {
        guard !words.isEmpty else { return nil }
        let lines = CutEngine.chunksOf(words).map { c in c.idx.map { "\($0):\(words[$0].w)" }.joined(separator: " ") }
        let prompt = """
        This is an automatic speech-to-text transcript of a creator filming a TikTok Shop product video (beauty, skincare, wellness). She repeats lines several times, so the same sentence appears more than once, often heard differently each time. The speech engine mishears words. Each word has its number in front ("12:help").

        Fix the words that are clearly misheard, using the context, the product being talked about, and the other attempts at the same line (if one attempt says "exfoliate" and another says "expolate", both are "exfoliate"; "doleg and skin" is "dull looking skin"; "poorless" is "poreless").

        Rules:
        - One word in, one word out: each fix replaces exactly one numbered word with exactly one word (no spaces). To fix a phrase, fix each of its words.
        - Only fix real mishearings. Do not rephrase, do not fix grammar, do not remove repeats or stumbles, do not change words that are plausibly what she said.
        - If you are not sure, leave the word alone.

        Transcript:
        \(String(lines.joined(separator: "\n").prefix(120000)))

        Reply with only JSON: {"fix":[[13,"exfoliate"],[17,"dull"]]}
        """
        guard let reply = await ask(prompt, offlineOK: offlineOK),
              let obj = json(reply.0) as? [String: Any], let fix = obj["fix"] as? [[Any]] else { return nil }
        let by = reply.1
        for f in fix where f.count == 2 {
            guard let i = (f[0] as? NSNumber)?.intValue, words.indices.contains(i), !words[i].auto,
                  let t0 = f[1] as? String else { continue }
            let t = t0.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.contains(" ") || t.count > 30 || t.lowercased() == words[i].w.lowercased() { continue }
            words[i].w = words[i].w.first?.isUppercase == true ? t.prefix(1).uppercased() + t.dropFirst() : t
        }
        return by
    }

    // MARK: 2. Choose the pieces to keep (artifact: claudeEdit, with its safety net)

    /// Returns word ranges to cut as retakes ([first, last]), or nil if no model answered.
    static func edit(_ words: [BTWord], offlineOK: Bool) async -> (cuts: [[Int]], by: Source)? {
        let chunks = CutEngine.chunksOf(words)
        guard !chunks.isEmpty else { return nil }
        let lines: [String] = chunks.enumerated().map { i, c in
            let gap = i > 0 ? c.start - chunks[i - 1].end : 0
            let text = c.text.prefix(1).uppercased() + c.text.dropFirst()
            return "\(gap > 1.5 ? "\n" : "")[\(c.id)]\(i > 0 && gap < 1.0 ? String(format: " (+%.1fs)", gap) : "") \(text)"
        }
        let prompt = """
        You are the editor for a talking-head TikTok Shop video. The creator recorded her script once through, but she repeats lines many times in a row, restarts mid-sentence, and stumbles. The speech-to-text below is split into numbered pieces, in spoken order. Blank lines mark longer pauses.

        Speech-to-text makes mistakes: attempts at the same line are often written slightly differently ("glass skin" / "glass can", "Dr. G" / "dr gondo", "pores" / "poorless"). Treat pieces that are close in wording or meaning, said near each other, as attempts at the same line.

        Your job: choose the pieces to KEEP so that, read in order, they form ONE complete, clean pass through her whole script:
        1. Work line by line through the script. EVERY line she says must end up in the video exactly once. Losing a line is the worst mistake; keeping an extra repeat is much better than dropping a line.
        2. Two pieces in a row that open with the same words are ALWAYS attempts at the same line, never two different lines: keep one, the fullest and cleanest.
        2b. For a line said several times, keep the single best attempt: complete (finishes the thought), clean, clearest wording. If attempts are equally good, keep the LAST one.
        3. Pieces are split wherever she paused, even briefly, so ONE sentence is often spread over two or three pieces, and the last word or two of a sentence often lands alone in the next piece ("can't make this" / "up"). "(+0.4s)" in front of a piece is the pause before it: a short pause usually means it continues the piece before. Never keep a lone leftover word whose sentence you dropped. Keep all the pieces of the chosen attempt. A kept sentence must never be missing its ending or its beginning.
        4. A garbled or odd-sounding piece right before a clean line that opens the same way is a messed-up attempt at that line: drop the garbled one, keep the clean one.
        4b. Drop false starts (a piece that is just the beginning of a line she then says fully), pure stumbles, and asides to herself ("wait", "let me start over", "you're right").
        5. Never reorder anything.
        6. Before you answer, read your kept pieces in order as the finished video. Every sentence must be complete and make sense. If one stops short, find the piece that finishes it and keep it.

        Pieces:
        \(String(lines.joined(separator: "\n").prefix(120000)))

        Reply with only JSON: {"keep":[0,3,4,...]} listing the piece numbers to keep, in order.
        """
        guard let reply = await ask(prompt, offlineOK: offlineOK),
              let obj = json(reply.0) as? [String: Any], let list = obj["keep"] as? [Any] else { return nil }
        let by = reply.1
        var keep = Set(list.compactMap { ($0 as? NSNumber)?.intValue }.filter { $0 >= 0 && $0 < chunks.count })
        guard !keep.isEmpty else { return nil }

        // Safety net: a dropped piece with real words must be a repeat of something kept nearby.
        let fz: ([String]) -> [String] = { $0.map { String($0.prefix(2)) } }
        for c in chunks where !keep.contains(c.id) {
            if c.toks.count < 3 {
                // a word or two right after a kept piece is almost always the end of that sentence
                let pv = c.id > 0 ? chunks[c.id - 1] : nil, nx = c.id + 1 < chunks.count ? chunks[c.id + 1] : nil
                let tail = pv.map { keep.contains($0.id) && c.start - $0.end < 0.8 } ?? false
                    && !(nx.map { $0.start - c.end < 0.3 && !keep.contains($0.id) } ?? false)
                if tail, let pv, !(Array(pv.toks.suffix(c.toks.count)) == c.toks) { keep.insert(c.id) }
                continue
            }
            // a kept piece that starts mid-sentence needs the piece before it
            if c.id + 1 < chunks.count {
                let nx = chunks[c.id + 1]
                let lower = words[nx.idx[0]].w.first?.isLowercase == true
                if keep.contains(nx.id) && nx.start - c.end < 1.0 && lower && nx.toks.first != c.toks.first
                    && (nx.toks.count < 2 || c.toks.count < 2 || nx.toks[1] != c.toks[1]) { keep.insert(c.id); continue }
            }
            var covered = false
            for k in chunks where keep.contains(k.id) && abs(k.id - c.id) <= 12 {
                let n = Double(c.toks.count)
                if Double(CutEngine.lcs(c.toks, k.toks)) / n >= 0.5 || Double(CutEngine.lcs(fz(c.toks), fz(k.toks))) / n >= 0.5 { covered = true; break }
                if k.id > c.id && k.id - c.id <= 4 && c.toks.count <= k.toks.count + 2 && c.toks.count > 1 && k.toks.count > 1
                    && c.toks[0] == k.toks[0] && c.toks[1] == k.toks[1] { covered = true; break }
            }
            if !covered { keep.insert(c.id) }
        }
        // two kept pieces in a row that open the same way are the same line: keep the fuller one
        var changed = true
        while changed {
            changed = false
            let kept = chunks.filter { keep.contains($0.id) }
            for i in 0..<max(0, kept.count - 1) {
                let a = kept[i], b = kept[i + 1], n = min(3, a.toks.count, b.toks.count)
                if n < 2 || b.start - a.end > 20 { continue }
                if !(0..<n).allSatisfy({ a.toks[$0] == b.toks[$0] }) { continue }
                let short = a.toks.count <= b.toks.count ? a : b, long = short.id == a.id ? b : a
                if Double(CutEngine.lcs(fz(short.toks), fz(long.toks))) / Double(short.toks.count) < 0.7 { continue }
                keep.remove(short.id); changed = true; break
            }
        }
        let cuts = chunks.filter { !keep.contains($0.id) }.map { [$0.idx[0], $0.idx[$0.idx.count - 1]] }
        return (cuts, by)
    }
}
