import SwiftUI
import UniformTypeIdentifiers

/// Products & settings (artifact: #productsModal + showcase.js + the products sheet).
struct ProductsSettingsView: View {
    @EnvironmentObject var library: Library
    var startAdding = false
    private func dismiss() { Modals.shared.products = false }
    @State private var find = ""
    @State private var draft = BTProduct()
    @State private var aiKey = ""
    @State private var hasKey = AIService.apiKey != nil
    @State private var aiStatus = ""
    @State private var adding = false
    @State private var namesText = ""
    @State private var pickingFolder = false
    @State private var folderName = ExportFolder.resolve()?.lastPathComponent
    @State private var importing = false
    @State private var importMsg = ""
    @State private var sheetDoc: CSVDoc?
    @State private var pickingInbox = false
    @State private var pickingUploader = false
    @State private var inboxName = Bookmark.inbox.resolve()?.lastPathComponent
    @State private var uploaderName = Bookmark.uploader.resolve()?.path

    /// AI for the cut: Claude (your Anthropic API key, kept in this device's Keychain), Apple Intelligence as the backup.
    private var aiBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("AI for the cut")
            Text("Claude fixes misheard words and picks your best takes, like the web app. Get a key at console.anthropic.com › API keys. It's saved only in this device's Keychain (add it on each device).")
                .font(BT.font(12)).foregroundStyle(BT.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SecureField(hasKey ? "Key saved · paste a new one to replace it" : "Paste your Claude API key (sk-ant-…)", text: $aiKey).btInput()
                Button("Save") {
                    AIService.setAPIKey(aiKey); aiKey = ""; hasKey = AIService.apiKey != nil
                    aiStatus = hasKey ? "Saved. Testing…" : ""
                    if hasKey { Task { aiStatus = await AIService.test() } }
                }
                .buttonStyle(BTButtonStyle(kind: .primary, small: true)).disabled(aiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if hasKey {
                    Button("Test") { aiStatus = "Testing…"; Task { aiStatus = await AIService.test() } }.buttonStyle(BTButtonStyle(small: true))
                    Button("Remove") { AIService.setAPIKey(nil); hasKey = false; aiStatus = "Key removed" }.buttonStyle(BTButtonStyle(kind: .danger, small: true))
                }
            }
            BTCheck(label: "When Claude can't be reached, use Apple Intelligence on this device", isOn: $library.settings.aiOffline, small: true)
            Text(aiStatus.isEmpty
                 ? (hasKey ? "Claude is on for new cuts and Re-cut." : "No key: cuts use the built-in rules\(AIService.appleAvailable && library.settings.aiOffline ? " + Apple Intelligence" : "").")
                    + (AIService.appleAvailable ? "" : " Apple Intelligence isn't available on this device.")
                 : aiStatus)
                .font(BT.font(12)).foregroundStyle(aiStatus.contains("✓") ? BT.green : BT.muted)
            WhisperRow()
        }
    }

    #if os(iOS)
    @AppStorage(BTAppearance.key) private var appearance = BTAppearance.system.rawValue
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                BTModalTitle("Products & settings")
                Spacer()
                Button("Done") { saveNames(); dismiss() }.buttonStyle(BTButtonStyle(kind: .primary))
            }
            .padding(22).padding(.bottom, -8)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    #if os(iOS)
                    // Light = frosted glass over a pastel wash, Dark = dark glass over a glow, System = follows the phone
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Appearance")
                        BTSeg(options: BTAppearance.allCases.map { ($0.rawValue, $0.label) }, selection: $appearance)
                            .frame(maxWidth: 320)
                    }
                    Rectangle().fill(BT.border).frame(height: 1)
                    #endif
                    // Products: folded away by default so settings aren't one endless list
                    BTCollapse(title: "Products", state: "\(library.settings.products.count)", open: false) {
                    VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        TextField("Search your products…", text: $find).btInput()
                        Button("Sync TikTok showcase") { syncShowcase() }.buttonStyle(BTButtonStyle(kind: .primary, small: true))
                            .help("Pull every product in your TikTok Shop showcase (with IDs)")
                        if !library.settings.products.isEmpty { Text("\(filtered.count) of \(library.settings.products.count)").font(BT.font(12)).foregroundStyle(BT.muted) }
                    }
                    VStack(spacing: 6) {
                        if library.settings.products.isEmpty {
                            Text("No products yet. Press Sync TikTok showcase to pull them all in, or add one: its ID comes from the product’s TikTok Shop link (the long number).")
                                .font(BT.font(12)).foregroundStyle(BT.muted).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(filtered) { p in productRow(p) }
                    }
                    .frame(minHeight: library.settings.products.isEmpty ? 120 : nil, alignment: .top)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Button("Download sheet") { sheetDoc = CSVDoc(text: ProductSheet.csv(library.settings.products)) }.buttonStyle(BTButtonStyle(small: true))
                            Button("Import sheet") { importing = true }.buttonStyle(BTButtonStyle(small: true))
                        }
                        Text(importMsg.isEmpty ? "Add lots of products at once: fill in the sheet, save as CSV, import." : importMsg).font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    }
                    }
                    brandTags
                    Rectangle().fill(BT.border).frame(height: 1)
                    videoQuality
                    addForm
                    Rectangle().fill(BT.border).frame(height: 1)
                    aiBox
                    Rectangle().fill(BT.border).frame(height: 1)
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Content folder")
                        HStack {
                            Text(folderName.map { "\($0) › [brand] › Approved" } ?? "iCloud Drive › BestTake › Exports (default)")
                                .font(.system(size: 13, design: .monospaced)).foregroundStyle(folderName == nil ? BT.muted : BT.text).lineLimit(1)
                            Spacer()
                            if folderName != nil { Button("Reset") { ExportFolder.clear(); folderName = nil }.buttonStyle(BTButtonStyle(small: true)) }
                            Button("Choose") { pickingFolder = true }.buttonStyle(BTButtonStyle(small: true))
                        }
                        Text("Where exports go. Pick your iCloud Drive › Content folder so your TikTok draft uploader finds them.").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    #if os(macOS)
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("TikTok draft uploader")
                        HStack {
                            Text(uploaderName.map { $0.replacingOccurrences(of: NSHomeDirectory().components(separatedBy: "/Library/Containers").first ?? "~", with: "~") } ?? "Not picked yet (usually ~/tiktok-draft-uploader/run.sh)")
                                .font(.system(size: 13, design: .monospaced)).foregroundStyle(uploaderName == nil ? BT.muted : BT.text).lineLimit(1)
                            Spacer()
                            Button("Choose") { pickingUploader = true }.buttonStyle(BTButtonStyle(small: true))
                        }
                        Text("Run uploader hands your approved exports to it, the same way the artifact does.").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("FirstTake inbox")
                        HStack {
                            Text(inboxName.map { "iCloud Drive › \($0)" } ?? "Not picked yet (iCloud Drive › BestTake Inbox)")
                                .font(.system(size: 13, design: .monospaced)).foregroundStyle(inboxName == nil ? BT.muted : BT.text).lineLimit(1)
                            Spacer()
                            if inboxName != nil { Button("Reset") { Bookmark.inbox.clear(); inboxName = nil }.buttonStyle(BTButtonStyle(small: true)) }
                            Button("Choose") { pickingInbox = true }.buttonStyle(BTButtonStyle(small: true))
                        }
                        Text("Takes the FirstTake phone app saves there come in on their own every 30 seconds, then move to Imported.").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    #endif
                    learningBox
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Button names to pick from")
                        TextEditor(text: $namesText).font(BT.font(13)).frame(height: 110).scrollContentBackground(.hidden).btField()
                        Text("One per line. Max 30 characters each.").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Your TikTok handle")
                        TextField("ms.lia_love", text: $library.settings.handle).btInput()
                        Text("Shown in the TikTok view preview.").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    Text(library.usingICloud ? "Everything is saved in iCloud Drive › BestTake, so your iPhone and Mac share it." : "iCloud is off: products are saved on this device only.")
                        .font(BT.font(12)).foregroundStyle(BT.muted)
                }
                .padding(.horizontal, 22).padding(.bottom, 22)
            }
        }
        .frame(width: isPhone ? nil : 640)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(BT.surface))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(BT.border2))
        .foregroundStyle(BT.text)
        .padding(.vertical, 30).padding(.horizontal, isPhone ? 10 : 0)
        .onAppear { namesText = library.settings.linkNames.joined(separator: "\n"); if startAdding { adding = true } }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r { ExportFolder.set(u); folderName = u.lastPathComponent }
        }
        .background(EmptyView().fileImporter(isPresented: $pickingInbox, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r { Bookmark.inbox.set(u); inboxName = u.lastPathComponent; InboxWatcher.shared.check() }
        })
        .background(EmptyView().fileImporter(isPresented: $pickingUploader, allowedContentTypes: [.shellScript, .unixExecutable, .data, .item]) { r in
            if case .success(let u) = r { Bookmark.uploader.set(u); uploaderName = u.path }
        })
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .data]) { r in
            if case .success(let u) = r { importSheet(u) }
        }
        .fileExporter(isPresented: Binding(get: { sheetDoc != nil }, set: { if !$0 { sheetDoc = nil } }), document: sheetDoc, contentType: .commaSeparatedText, defaultFilename: "BestTake products.csv") { r in
            if case .success = r { Toast.shared.show("Saved “BestTake products.csv”") }
        }
        .btScheme()
    }

    // MARK: Video quality

    private var videoQuality: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Video quality").font(BT.font(15, .bold))
            Text("Rendered by Apple’s video engine on your device.").font(BT.font(12)).foregroundStyle(BT.muted)
            HStack(alignment: .top, spacing: 12) {
                labeled("Renderer") { BTSelect(options: [("native", "Apple AVFoundation (best)")], selection: .constant("native")) }
                labeled("Resolution") { BTSelect(options: [(1920, "1080 × 1920"), (3840, "4K · 2160 × 3840")], selection: $library.settings.exportHeight) }
                labeled("Frame rate") { BTSelect(options: [(0, "Match my footage"), (30, "Always 30")], selection: $library.settings.exportFPS) }
            }
            Text("Renders once, straight from your original clips: HEVC/HDR handled, high-quality scaling, Rec.709 color, text drawn at full size, H.264 + AAC. The file it makes is the exact file your uploader sends to TikTok Studio.")
                .font(BT.font(12)).foregroundStyle(BT.muted)
        }
    }

    private func labeled<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(t).font(BT.font(13)).foregroundStyle(BT.muted); c() }.frame(maxWidth: .infinity)
    }

    // MARK: Learning

    private var learningBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("Learning from your edits")
            BTCheck(label: "Learn from what I change before I approve", isOn: Binding(get: { !library.settings.learn.off }, set: { library.settings.learn.off = !$0 }))
            ForEach(Learning.summary(library.settings.learn), id: \.self) { Text($0).font(BT.font(12)).foregroundStyle(BT.muted) }
            Button("Forget what it learned") { library.settings.learn = BTLearned(off: library.settings.learn.off); Toast.shared.show("Forgot everything it learned from your edits") }
                .buttonStyle(BTButtonStyle(kind: .danger, small: true))
        }
    }

    // MARK: Brand hashtags

    @ViewBuilder private var brandTags: some View {
        let brands = Array(Set(library.settings.products.map(\.brand).filter { !$0.isEmpty })).sorted()
        if !brands.isEmpty {
            BTCollapse(title: "Brand hashtags", state: "\(brands.count) brand\(brands.count == 1 ? "" : "s")", open: false) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Added to every video for that brand.").font(BT.font(12)).foregroundStyle(BT.muted)
                ForEach(brands, id: \.self) { b in
                    HStack(spacing: 10) {
                        Text(b).font(BT.font(13)).frame(width: 140, alignment: .leading)
                        TextField("#brandtag", text: Binding(get: { library.settings.brandTags[b] ?? "" }, set: { library.settings.brandTags[b] = $0 })).btField()
                    }
                }
            }
            }
        }
    }

    // MARK: Products

    private var filtered: [BTProduct] {
        let words = find.lowercased().split(separator: " ")
        return library.settings.products
            .filter { p in let hay = "\(p.name) \(p.brand) \(p.shop) \(p.tags) \(p.id)".lowercased(); return words.allSatisfy { hay.contains($0) } }
            .sorted { ($0.brand, $0.name) < ($1.brand, $1.name) }
    }

    private func productRow(_ p: BTProduct) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(BT.font(14, .semibold))
                Text("\(p.brand) · ID \(p.id.isEmpty ? "missing" : "…" + p.id.suffix(4))\(p.shop.isEmpty ? "" : " · " + p.shop)\(p.linkName.isEmpty ? "" : " · “\(p.linkName)”")")
                    .font(BT.font(12)).foregroundStyle(p.id.isEmpty ? BT.amber : BT.muted).lineLimit(1)
            }
            Spacer()
            if !p.id.isEmpty, let u = URL(string: "https://www.tiktok.com/shop/pdp/" + p.id.filter(\.isNumber)) {
                Link("↗", destination: u).buttonStyle(BTButtonStyle(small: true)).help("Open in TikTok Shop")
            }
            Button("Edit") { draft = p; adding = true }.buttonStyle(BTButtonStyle(small: true))
            Button("Delete") { library.settings.products.removeAll { $0.key == p.key } }.buttonStyle(BTButtonStyle(kind: .danger, small: true))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(adding ? "– Hide" : "+ Add a product") { adding.toggle() }.buttonStyle(BTButtonStyle(small: true))
            if adding {
                let cols = isPhone ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 12), GridItem(.flexible())]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 12) {
                    field("Product name", "LeeFar Cutting Mix", $draft.name)
                    field("Brand (folder name)", "Leefar", $draft.brand)
                    field("Product ID", "From the product's TikTok Shop link", Binding(get: { draft.id }, set: { v in
                        draft.id = ProductPicker.linkID(v) ?? v.filter(\.isNumber)
                    }))
                    field("Shop name", "As it shows in TikTok Shop", $draft.shop)
                    field("Link name (max 30)", "LeeFar Cutting Mix", Binding(get: { draft.linkName }, set: { draft.linkName = String($0.prefix(30)) }))
                    field("Usual hashtags", "#leefar #cuttingmix", $draft.tags)
                }
                Text("Paste a TikTok Shop link into Product ID and the number is pulled out for you.").font(BT.font(12)).foregroundStyle(BT.muted)
                HStack {
                    Spacer()
                    Button("Clear") { draft = BTProduct() }.buttonStyle(BTButtonStyle())
                    Button("Save product") { saveDraft() }.buttonStyle(BTButtonStyle(kind: .primary))
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func field(_ label: String, _ placeholder: String, _ b: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(BT.font(13)).foregroundStyle(BT.muted)
            TextField(placeholder, text: b).btInput()
        }
    }

    private func saveDraft() {
        var d = draft
        d.name = d.name.trimmingCharacters(in: .whitespaces)
        d.brand = d.brand.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
        if d.brand.isEmpty { d.brand = d.name.components(separatedBy: " ").first ?? d.name }
        if let i = library.settings.products.firstIndex(where: { $0.key == d.key }) { library.settings.products[i] = d }
        else { library.settings.products.append(d) }
        Toast.shared.show("Saved \(d.name)")
        draft = BTProduct()
    }

    private func saveNames() {
        let names = namesText.split(whereSeparator: \.isNewline).map { String($0.trimmingCharacters(in: .whitespaces).prefix(30)) }.filter { !$0.isEmpty }
        if !names.isEmpty && names != library.settings.linkNames { library.settings.linkNames = names }
    }

    /// The artifact pulls your showcase through the BMC Coach connection in Claude, which a native app can't reach.
    private func syncShowcase() {
        Toast.shared.show("Showcase sync runs through BMC Coach in Claude. In the BestTake artifact: Sync TikTok showcase → Download sheet, then Import sheet here.")
    }

    private func importSheet(_ u: URL) {
        let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        if ["xlsx", "xls", "numbers"].contains(u.pathExtension.lowercased()) { importMsg = "Save the sheet as CSV first (File › Export › CSV), then import that."; return }
        guard let text = try? String(contentsOf: u, encoding: .utf8) else { importMsg = "Couldn't read that file. Save the sheet as CSV and try again."; return }
        let r = ProductSheet.merge(text, into: &library.settings.products)
        importMsg = "Added \(r.added), updated \(r.updated)" + (r.skipped.isEmpty ? "." : ", skipped \(r.skipped.count). " + r.skipped.prefix(4).joined(separator: "; "))
        Toast.shared.show("Added \(r.added), updated \(r.updated)")
    }
}

/// The products sheet (artifact: SHEET_COLS, parseCSV, downloadProductSheet, importProductSheet).
enum ProductSheet {
    static let cols = ["Product name", "Brand", "Product ID", "Shop name", "Button name", "Usual hashtags"]

    static func cell(_ v: String) -> String { v.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v }

    static func csv(_ products: [BTProduct]) -> String {
        var rows = [cols]
        if products.isEmpty { rows.append(["EXAMPLE (delete this row) LeeFar Cutting Mix", "Leefar", "1732441717126369927", "LeeFar US", "Shop now", "#leefar #cuttingmix"]) }
        for p in products { rows.append([p.name, p.brand, p.id, p.shop, p.linkName, p.tags]) }
        // long IDs as ="…" so Excel/Numbers don't turn them into 1.73E+18
        return "\u{FEFF}" + rows.enumerated().map { n, r in r.enumerated().map { k, v in (n > 0 && k == 2 && !v.isEmpty) ? "=\"\(v)\"" : cell(v) }.joined(separator: ",") }.joined(separator: "\r\n")
    }

    static func parse(_ raw: String) -> [[String]] {
        let text = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        let first = text.split(separator: "\n").first.map(String.init) ?? ""
        let commas = first.filter { $0 == "," }.count
        let sep: Character = first.filter { $0 == "\t" }.count > commas ? "\t" : first.filter { $0 == ";" }.count > commas ? ";" : ","
        var rows: [[String]] = [], row: [String] = [], cell = "", q = false
        var it = Array(text), i = 0
        while i < it.count {
            let c = it[i]
            if q { if c == "\"" && i + 1 < it.count && it[i + 1] == "\"" { cell.append("\""); i += 1 } else if c == "\"" { q = false } else { cell.append(c) }; i += 1; continue }
            if c == "\"" { q = true }
            else if c == sep { row.append(cell); cell = "" }
            else if c == "\n" || c == "\r" || c == "\r\n" { row.append(cell); rows.append(row); row = []; cell = "" }
            else { cell.append(c) }
            i += 1
        }
        it.removeAll()
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows.filter { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    static func merge(_ text: String, into products: inout [BTProduct]) -> (added: Int, updated: Int, skipped: [String]) {
        let rows = parse(text)
        guard rows.count >= 2 else { return (0, 0, ["That sheet has no product rows."]) }
        let head = rows[0].map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func col(_ pattern: String, _ dflt: Int) -> Int { head.firstIndex { $0.range(of: pattern, options: .regularExpression) != nil } ?? dflt }
        let c = (name: col("product\\s*name|^name$", 0), brand: col("brand", 1), id: col("id", 2), shop: col("shop", 3), link: col("button|link", 4), tags: col("hashtag|tags?", 5))
        var added = 0, updated = 0, skipped: [String] = []
        for (r, row) in rows.enumerated().dropFirst() {
            func get(_ k: Int) -> String { k < row.count ? row[k].trimmingCharacters(in: .whitespaces) : "" }
            let name = get(c.name), brand = get(c.brand).replacingOccurrences(of: "/", with: "-")
            if name.lowercased().hasPrefix("example") { continue }
            var id = get(c.id).replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "\"", with: "")
            if id.range(of: "e\\+?\\d+$", options: [.regularExpression, .caseInsensitive]) != nil { skipped.append("row \(r + 1): ID got turned into a number (\(id))"); continue }
            id = id.filter(\.isNumber)
            if name.isEmpty && id.isEmpty { continue }
            if name.isEmpty || brand.isEmpty || id.isEmpty { skipped.append("row \(r + 1): needs product name, brand and ID"); continue }
            let tags = get(c.tags).split(whereSeparator: { $0 == " " || $0 == "," }).map { $0.hasPrefix("#") ? String($0) : "#" + $0 }.joined(separator: " ")
            let link = String((get(c.link).isEmpty ? name : get(c.link)).prefix(30))
            if let i = products.firstIndex(where: { $0.id == id }) {
                products[i].name = name; products[i].brand = brand; products[i].shop = get(c.shop); products[i].linkName = link; products[i].tags = tags; updated += 1
            } else {
                products.append(BTProduct(name: name, brand: brand, id: id, shop: get(c.shop), linkName: link, tags: tags)); added += 1
            }
        }
        return (added, updated, skipped)
    }
}

struct CSVDoc: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

/// Speech-to-text status: is Whisper on this device yet?
struct WhisperRow: View {
    @ObservedObject var ws = WhisperStatus.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Speech-to-text").font(BT.font(13, .semibold))
                Spacer()
                switch ws.state {
                case .ready:
                    Text("Whisper ready ✓").font(BT.font(12, .semibold)).foregroundStyle(BT.green)
                case .downloading(let f):
                    Text("Downloading Whisper… \(Int((f * 100).rounded()))%").font(BT.font(12)).foregroundStyle(BT.text)
                case .preparing where !ws.idle:
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Getting Whisper ready…").font(BT.font(12)) }
                case .preparing:
                    Button("Load Whisper") { start() }.buttonStyle(BTButtonStyle(small: true))
                case .notDownloaded:
                    Button("Download Whisper") { start() }.buttonStyle(BTButtonStyle(kind: .primary, small: true))
                case .failed:
                    Button("Try again") { start() }.buttonStyle(BTButtonStyle(small: true))
                }
            }
            if case .downloading(let f) = ws.state {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(BT.surface2)
                        Capsule().fill(BT.accent).frame(width: max(4, g.size.width * f))
                    }
                }
                .frame(height: 5)
            }
            Text(note).font(BT.font(12)).foregroundStyle(BT.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(BT.border))
    }

    private var note: String {
        switch ws.state {
        case .ready: return "Cuts use Whisper on this device: the most accurate words and timings. Free and private."
        case .downloading: return "One-time download. Keep BestTake open (plugged in is best). Cuts use Apple's speech-to-text until it's done."
        case .preparing: return ws.idle ? "Downloaded. It loads by itself a few seconds after you open the app." : "First time only: your device gets the model ready. Later it loads in seconds."
        case .notDownloaded: return "Using Apple's speech-to-text for now. Whisper is more accurate; it downloads once and then works offline."
        case .failed(let m): return "Couldn't get Whisper ready (\(m)). Cuts use Apple's speech-to-text for now."
        }
    }
    private func start() { Task { await WhisperTranscriber.shared.warmUp() } }
}
