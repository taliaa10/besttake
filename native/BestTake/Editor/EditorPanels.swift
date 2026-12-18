import SwiftUI
import UniformTypeIdentifiers

/// .field input: 38 tall, #16161B, 14pt, amber border when something's missing.
struct BTInput: ViewModifier {
    var warn = false
    var multiline = false
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(BT.font(14))
            .foregroundStyle(BT.text)
            .padding(.horizontal, 10)
            .padding(.vertical, multiline ? 10 : 0)
            .frame(minHeight: 38, alignment: multiline ? .topLeading : .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x16161B)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(warn ? BT.amber.opacity(0.75) : BT.border2, lineWidth: 1))
    }
}
extension View { func btInput(warn: Bool = false, multiline: Bool = false) -> some View { modifier(BTInput(warn: warn, multiline: multiline)) } }

/// The amber "not filled in" line under a field (warnings only, nothing is blocked).
struct FieldWarn: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text("⚠ " + text).font(BT.font(11.5)).foregroundStyle(BT.amber) }
}

// MARK: - Details

/// POST DETAILS (artifact: detailsForm): product, button name, caption, sound, campaign hashtags.
struct DetailsPanel: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    @State private var showProducts = false
    @State private var writing = false

    var body: some View {
        if isPhone { phoneForm } else { macForm }
    }

    // MARK: iPhone: grouped cards like Contacts / Settings, the field name is the placeholder

    private var phoneForm: some View {
        let product = library.product(for: m.p)
        let r = m.p.review
        let def = product.map { String(($0.linkName.isEmpty ? $0.name : $0.linkName).prefix(30)) } ?? ""
        return VStack(alignment: .leading, spacing: 8) {
            Text(r.approved ? "Approved" : (product == nil ? "Needs a product" : "Ready to approve"))
                .font(BT.font(13, .semibold)).foregroundStyle(r.approved ? BT.green : (product == nil ? BT.amber : BT.muted))
                .padding(.leading, 4).padding(.bottom, 2)

            BTFormGroup {
                ProductPicker(selected: r.productKey, warn: product == nil, row: true) { key in
                    m.editDetails { $0.productKey = key }
                    library.noteProductUse(key)
                    m.objectWillChange.send()
                } addNew: { Modals.shared.showProducts(adding: true) }
            }
            BTFormNote(product.map { "ID \($0.id.isEmpty ? "missing" : $0.id)\($0.shop.isEmpty ? "" : " · " + $0.shop) · exports to \($0.brand)/Approved" }, warn: product == nil ? "No product picked" : nil)

            BTFormGroup {
                HStack(spacing: 8) {
                    TextField(def.isEmpty ? "Button name" : "Button name (default: \(def))", text: binding(\.linkName, max: 30))
                    if !r.linkName.isEmpty {
                        Text("\(r.linkName.count)/30").font(BT.font(13)).foregroundStyle(BT.muted).monospacedDigit()
                        Button { m.editDetails { $0.linkName = "" }; m.objectWillChange.send() } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(BT.muted.opacity(0.6))
                        }
                        .buttonStyle(.plain).accessibilityLabel("Clear button name")
                    }
                }
                .btFormRow()
                BTFormDivider()
                HStack {
                    TrakrButton(kind: "button", brand: product?.brand ?? "", title: "Button text from Trakr", pill: true) { it in
                        m.editDetails { $0.linkName = String(it.copyText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
                        m.objectWillChange.send()
                    }
                    Spacer()
                }
                .padding(.vertical, 10)
            }
            BTFormNote(nil, warn: r.linkName.trimmingCharacters(in: .whitespaces).isEmpty ? "No button name" + (def.isEmpty ? "" : " · it’ll use “\(def)”") : nil)

            BTFormGroup {
                TextField("Caption", text: binding(\.caption), axis: .vertical)
                    .lineLimit(3...8).font(BT.font(17)).padding(.vertical, 14)
                BTFormDivider()
                HStack(spacing: 8) {
                    Button(writing ? "Writing…" : "Write from transcript") { writeCaption() }
                        .buttonStyle(BTPillButton()).disabled(m.p.words.isEmpty || writing)
                    TrakrButton(kind: "caption", brand: product?.brand ?? "", title: "Captions from Trakr", pill: true) { it in
                        m.editDetails { $0.caption = it.copyText.trimmingCharacters(in: .whitespacesAndNewlines) }
                        m.objectWillChange.send()
                    }
                    Spacer()
                }
                .padding(.vertical, 10)
            }
            BTFormNote(r.caption.isEmpty ? "Leave it empty and one gets written from what you said." : nil, warn: nil)

            BTFormGroup {
                HStack(spacing: 8) {
                    TextField("Sound to add in TikTok", text: binding(\.soundNote))
                    if let s = library.settings.tpSounds.first(where: { $0.name == r.soundNote }), let u = URL(string: s.url.isEmpty ? s.video : s.url), u.scheme == "https" {
                        Link(destination: u) { Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(BT.accent) }
                    }
                    SoundNoteMenu(current: r.soundNote) { s in
                        m.editDetails { $0.soundNote = s.name }
                        library.settings.tpSoundLast[s.id] = Date()
                        m.objectWillChange.send()
                    }
                }
                .btFormRow()
            }
            BTFormNote("In TikTok: tap Add sound → Favorites → this one, before you post.", warn: r.soundNote.trimmingCharacters(in: .whitespaces).isEmpty ? "No sound picked" : nil)

            BTFormGroup {
                TextField("Campaign hashtags", text: binding(\.hashtags)).btFormRow()
            }
            BTFormNote("The product's usual hashtags get added too.", warn: nil)
            muteWarning
        }
        .padding(.top, 4)
    }

    // MARK: Mac: the collapsible panel (same as the artifact)

    private var macForm: some View {
        let product = library.product(for: m.p)
        let r = m.p.review
        return BTCollapse(title: "Post details", state: r.approved ? "Approved" : (product == nil ? "Needs product" : "Ready"),
                   stateColor: r.approved ? Color(hex: 0x7FE0B5) : (product == nil ? BT.amber : BT.muted)) {
            VStack(alignment: .leading, spacing: 16) {
                field("Product") {
                    ProductPicker(selected: r.productKey, warn: product == nil) { key in
                        m.editDetails { $0.productKey = key }
                        library.noteProductUse(key)
                        m.objectWillChange.send()
                    } addNew: { Modals.shared.showProducts(adding: true) }
                    if let product {
                        Text("ID \(product.id.isEmpty ? "missing" : product.id)\(product.shop.isEmpty ? "" : " · " + product.shop) · exports to \(product.brand)/Approved")
                            .font(BT.font(12)).foregroundStyle(BT.muted)
                    } else { FieldWarn("No product picked") }
                }
                field("Button name") {
                    let def = product.map { String(($0.linkName.isEmpty ? $0.name : $0.linkName).prefix(30)) } ?? ""
                    HStack(spacing: 6) {
                        HStack(spacing: 0) {
                            TextField(def.isEmpty ? "Type button text or pick from Trakr" : "Default: \(def)", text: binding(\.linkName, max: 30))
                            if !r.linkName.isEmpty {
                                Button { m.editDetails { $0.linkName = "" }; m.objectWillChange.send() } label: {
                                    Text("×").font(.system(size: 16)).foregroundStyle(Color(hex: 0x8A8A99)).frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain).help("Clear (use the default)").accessibilityLabel("Clear button name")
                            }
                        }
                        .btInput(warn: r.linkName.isEmpty)
                        TrakrButton(kind: "button", brand: product?.brand ?? "", title: "Button text from Trakr", small: true) { it in
                            m.editDetails { $0.linkName = String(it.copyText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
                            m.objectWillChange.send()
                        }
                    }
                    HStack {
                        if r.linkName.trimmingCharacters(in: .whitespaces).isEmpty {
                            FieldWarn("No button name" + (def.isEmpty ? "" : " · it’ll use “\(def)”"))
                        }
                        Spacer()
                        Text("\(r.linkName.count) / 30").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                }
                field("Caption") {
                    TextField("Leave blank and one gets written from what you said", text: binding(\.caption), axis: .vertical)
                        .lineLimit(4...8).btInput(warn: r.caption.isEmpty, multiline: true)
                    HStack(spacing: 8) {
                        Button(writing ? "Writing…" : "Write from transcript") { writeCaption() }.buttonStyle(BTButtonStyle(small: true)).disabled(m.p.words.isEmpty || writing)
                        TrakrButton(kind: "caption", brand: product?.brand ?? "", title: "Captions from Trakr", small: true) { it in
                            m.editDetails { $0.caption = it.copyText.trimmingCharacters(in: .whitespacesAndNewlines) }
                            m.objectWillChange.send()
                        }
                    }
                    if r.caption.trimmingCharacters(in: .whitespaces).isEmpty { FieldWarn("No caption yet · type one or pick From Trakr") }
                }
                field("Sound to add in TikTok") {
                    HStack(spacing: 6) {
                        TextField("e.g. Dance For You x Kiss it Better · bry", text: binding(\.soundNote)).btInput(warn: r.soundNote.isEmpty)
                        SoundNoteMenu(current: r.soundNote) { s in
                            m.editDetails { $0.soundNote = s.name }
                            library.settings.tpSoundLast[s.id] = Date()
                            m.objectWillChange.send()
                        }
                        if let s = library.settings.tpSounds.first(where: { $0.name == r.soundNote }), let u = URL(string: s.url.isEmpty ? s.video : s.url), u.scheme == "https" {
                            Link("↗", destination: u).buttonStyle(BTButtonStyle(small: true)).help(s.url.isEmpty ? "Open the video that used it" : "Open the sound on TikTok")
                        }
                    }
                    Text("In TikTok: tap Add sound → Favorites → this one, before you post.").font(BT.font(12)).foregroundStyle(BT.muted)
                    if r.soundNote.trimmingCharacters(in: .whitespaces).isEmpty { FieldWarn("No sound picked") }
                }
                field("Campaign hashtags") {
                    TextField("#campaigntag #another", text: binding(\.hashtags)).btInput()
                    Text("The product's usual hashtags get added too.").font(BT.font(12)).foregroundStyle(BT.muted)
                    if r.hashtags.trimmingCharacters(in: .whitespaces).isEmpty { FieldWarn("No campaign hashtags (only the product’s usual ones go on)") }
                }
                muteWarning
            }
        }

    }

    /// Text posts: clips that still have their own sound (could be music from another video).
    @ViewBuilder private var muteWarning: some View {
        if m.p.kind == .textPost && !m.p.review.muteAll {
            let loud = m.p.segments.filter { $0.keep && !$0.muted }
            if !loud.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("⚠ \(loud.count == 1 ? "1 clip still has its sound" : "\(loud.count) clips still have their sound"): \(loud.map { ($0.text ?? "clip").components(separatedBy: " · ")[0] }.joined(separator: ", ")). It could be music from another video.")
                        .font(BT.font(12)).foregroundStyle(BT.amber)
                    Button("Mute all clip sound") { m.edit { $0.review.muteAll = true }; Toast.shared.show("Clip sound off (sounds you add in TikTok still play)") }
                        .buttonStyle(BTButtonStyle(small: true))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x3A2A12).opacity(0.5)))
            }
        }
    }

    /// A caption from what you said (artifact: Write from transcript): the first sentence, cleaned up.
    private func writeCaption() {
        let spoken = m.p.words.filter { !$0.auto && m.outTime($0.mid) != nil }.map(\.w)
        guard !spoken.isEmpty else { return }
        var line = spoken.prefix(22).joined(separator: " ")
        if let dot = line.firstIndex(where: { ".!?".contains($0) }) { line = String(line[...dot]) }
        m.editDetails { $0.caption = line.prefix(1).uppercased() + line.dropFirst() }
        m.objectWillChange.send()
    }

    private func binding(_ kp: WritableKeyPath<BTReview, String>, max: Int = 5000) -> Binding<String> {
        Binding(get: { m.p.review[keyPath: kp] }, set: { v in m.editDetails { $0[keyPath: kp] = String(v.prefix(max)) }; m.objectWillChange.send() })
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) { Eyebrow(label); c() }
    }
}

/// The searchable product picker (artifact: .prpick + .prpop): recent & most used first, then by brand.
struct ProductPicker: View {
    @EnvironmentObject var library: Library
    let selected: String?
    var warn = false
    var placeholder: String? = nil     // e.g. "Set product…" on the select-videos bar
    var noneOption: String? = nil      // adds a "No product" row (picks "")
    var row = false                    // iPhone settings-row look: label left, value right, chevron
    let pick: (String) -> Void
    let addNew: () -> Void
    @State private var open = false
    @State private var q = ""

    var body: some View {
        let pr = library.settings.products.first { $0.key == selected }
        Button { open.toggle() } label: {
            if row {
                HStack(spacing: 8) {
                    Text("Product").foregroundStyle(BT.text)
                    Spacer(minLength: 12)
                    Text(pr?.name ?? "Choose").foregroundStyle(pr == nil ? BT.amber : BT.muted).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(BT.muted.opacity(0.7))
                }
                .font(BT.font(17)).frame(minHeight: 52).contentShape(Rectangle())
            } else {
            HStack(spacing: 8) {
                Text(pr?.name ?? placeholder ?? (library.settings.products.isEmpty ? "No products yet" : "Pick a product…"))
                    .foregroundStyle(pr == nil ? BT.muted : BT.text).lineLimit(1)
                Spacer(minLength: 4)
                if let pr { Text(pr.brand).font(BT.font(11)).foregroundStyle(BT.text.opacity(0.6)).lineLimit(1) }
                Text("▾").font(BT.font(11)).foregroundStyle(BT.text.opacity(0.5))
            }
            .font(BT.font(14))
            .padding(.horizontal, 10).frame(minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x1B1B20)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(warn ? BT.amber.opacity(0.75) : Color(hex: 0x2C2C33), lineWidth: 1))
            .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .btPicker(isPresented: $open, title: "Product") { pop }
    }

    private func score(_ p: BTProduct) -> Int {
        (library.settings.productUse[p.key] ?? 0) + library.projects.filter { $0.review.productKey == p.key && !$0.isDemo }.count
    }

    private var pop: some View {
        let words = q.lowercased().split(separator: " ").map(String.init)
        let all = library.settings.products.sorted { ($0.brand, $0.name) < ($1.brand, $1.name) }
        let match = all.filter { p in let hay = "\(p.name) \(p.brand) \(p.tags) \(p.id)".lowercased(); return words.allSatisfy { hay.contains($0) } }
        let top = words.isEmpty ? Array(all.filter { score($0) > 0 }.sorted { score($0) > score($1) }.prefix(6)) : []
        let rest = words.isEmpty ? all.filter { p in !top.contains(p) } : match.sorted { score($0) > score($1) }
        return VStack(alignment: .leading, spacing: 6) {
            TextField("Search, or paste a TikTok Shop link…", text: $q).btField()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let none = noneOption, words.isEmpty {
                        Button { pick(""); open = false } label: {
                            Text(none).font(BT.font(isPhone ? 15 : 13)).foregroundStyle(BT.muted)
                                .padding(.horizontal, 8).padding(.vertical, isPhone ? 11 : 6)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if !top.isEmpty { head("Recent & most used"); ForEach(top) { row($0, sub: $0.brand) } }
                    ForEach(Array(rest.enumerated()), id: \.element.key) { _, p in
                        if words.isEmpty && p.brand != brandBefore(p, in: rest) { head(p.brand) }
                        row(p, sub: words.isEmpty ? p.shop : p.brand)
                    }
                    if match.isEmpty && !words.isEmpty {
                        if let id = Self.linkID(q), let hit = all.first(where: { $0.id == id }) { row(hit, sub: "\(hit.brand) · already in your products · …\(id.suffix(4))") }
                        else { Text("No match").font(BT.font(12)).foregroundStyle(BT.muted).padding(8) }
                    }
                    Rectangle().fill(Color(hex: 0x2A2A31)).frame(height: 1).padding(.top, 4)
                    Button { open = false; addNew() } label: { Text("+ Add a new product…").font(BT.font(12.5)).foregroundStyle(Color(hex: 0x9FC3FF)).padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                }
            }
            .frame(maxHeight: isPhone ? .infinity : 320)
        }
        .padding(isPhone ? 14 : 6)
        .frame(width: isPhone ? nil : 300)
        .background(Color(hex: 0x17171B))
        .btScheme()
    }

    private func brandBefore(_ p: BTProduct, in list: [BTProduct]) -> String? {
        guard let i = list.firstIndex(of: p), i > 0 else { return nil }
        return list[i - 1].brand
    }

    static func linkID(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 15 && t.count <= 22 && t.allSatisfy(\.isNumber) { return t }
        guard let r = t.range(of: #"/(\d{15,22})(?:[/?#]|$)"#, options: .regularExpression) else { return nil }
        return String(t[r]).filter(\.isNumber)
    }

    private func head(_ t: String) -> some View {
        Text(t.uppercased()).font(BT.font(10)).tracking(0.8).foregroundStyle(BT.text.opacity(0.5)).padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 3)
    }

    private func row(_ p: BTProduct, sub: String) -> some View {
        Button { pick(p.key); open = false } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if p.key == selected { Text("✓").foregroundStyle(Color(hex: 0x7EE2A8)) }
                    Text(p.name).lineLimit(1)
                }
                .font(BT.font(isPhone ? 15 : 13))
                if !sub.isEmpty { Text(sub).font(BT.font(isPhone ? 12.5 : 11)).foregroundStyle(BT.text.opacity(0.55)).lineLimit(1) }
            }
            .padding(.horizontal, 8).padding(.vertical, isPhone ? 11 : 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(p.key == selected ? Color(hex: 0x25252C) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// ▾ next to the sound field: your TikTok sounds, longest-unused first (artifact: sndpop).
struct SoundNoteMenu: View {
    @EnvironmentObject var library: Library
    let current: String
    let pick: (BTTikTokSound) -> Void
    @State private var open = false
    var body: some View {
        Group {
            if isPhone {
                Button { open.toggle() } label: {
                    Image(systemName: "music.note.list").font(.system(size: 15, weight: .semibold)).foregroundStyle(BT.accent)
                        .frame(width: 34, height: 34).background(Circle().fill(BT.accent.opacity(0.14)))
                }
                .buttonStyle(.plain)
            } else {
                Button("▾") { open.toggle() }.buttonStyle(BTButtonStyle(small: true))
            }
        }
            .help("Pick from your sounds")
            .accessibilityLabel("Pick from your sounds")
            .btPicker(isPresented: $open, title: "Sound to add in TikTok") {
                let last = library.settings.tpSoundLast
                let sorted = library.settings.tpSounds.sorted { (last[$0.id] ?? .distantPast) < (last[$1.id] ?? .distantPast) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(sorted) { s in
                            Button { pick(s); open = false } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).font(BT.font(isPhone ? 15 : 13)).foregroundStyle(BT.text)
                                    Text([s.note, Self.ago(last[s.id])].filter { !$0.isEmpty }.joined(separator: " · ")).font(BT.font(isPhone ? 12.5 : 11)).foregroundStyle(BT.muted)
                                }
                                .padding(.horizontal, 10).padding(.vertical, isPhone ? 11 : 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(s.name == current ? Color(hex: 0x25252C) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(isPhone ? 10 : 6)
                }
                .frame(width: isPhone ? nil : 340).frame(maxHeight: isPhone ? .infinity : 360)
                .background(Color(hex: 0x17171B))
                .btScheme()
            }
    }
    static func ago(_ d: Date?) -> String {
        guard let d else { return "not used yet" }
        let n = Int(Date().timeIntervalSince(d) / 86400)
        return n <= 0 ? "used today" : n == 1 ? "used yesterday" : "used \(n) days ago"
    }
}

/// Products & settings as a sheet (from "+ Add a new product…").
struct ProductsSheet: View {
    @EnvironmentObject var library: Library
    var body: some View { EmptyView() }
}

// MARK: - Text

/// TEXT & IMAGES (artifact: textSec).
struct TextPanel: View {
    @ObservedObject var m: EditorModel
    var showInspector = false
    @State private var pickingImage = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Text & images")
            Button { m.addText() } label: { Label("Add text", systemImage: "textformat") }.buttonStyle(BTButtonStyle(full: true))
            Button { pickingImage = true } label: { Label("Add image", systemImage: "photo") }.buttonStyle(BTButtonStyle(full: true))
            StickerMenu(m: m, full: true)
            Text("Click a text or picture on the video or timeline to change its style, size and colors in the panel on the right.")
                .font(BT.font(12)).foregroundStyle(BT.muted).padding(.top, 6)
            if showInspector {
                if m.selectedText != nil { TextInspector(m: m) }
                if m.selectedImage != nil { ImageInspector(m: m) }
                if m.selectedSticker != nil { StickerInspector(m: m) }
            }
        }
        .fileImporter(isPresented: $pickingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
            if case .success(let urls) = r, let u = urls.first { m.addImage(u) }
        }
    }
}

/// "Add animated sticker" (artifact: the ☆ timeline button).
struct StickerMenu: View {
    @ObservedObject var m: EditorModel
    var full = false
    var icon = false
    var body: some View {
        Menu {
            ForEach(BTSticker.specs, id: \.kind) { sp in Button(sp.name) { m.addSticker(sp.kind) } }
        } label: {
            if icon {
                Image(systemName: "star").font(.system(size: 14, weight: .medium)).foregroundStyle(BT.text).frame(width: 30, height: 28).contentShape(Rectangle())
            } else {
                Label("Add animated sticker", systemImage: "star").font(BT.font(13, .medium)).foregroundStyle(BT.text)
                    .frame(maxWidth: full ? .infinity : nil).frame(height: 34).padding(.horizontal, 13)
                    .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(BT.border2))
                    .contentShape(Rectangle())
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("Add animated sticker")
    }
}

/// The selected text's settings (artifact: props panel for a text).
struct TextInspector: View {
    @ObservedObject var m: EditorModel

    var body: some View {
        if let id = m.selectedText, let t = m.p.texts.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow("Text")
                    TextField("Text", text: Binding(get: { t.text }, set: { v in m.updateText(id) { $0.text = v } }), axis: .vertical)
                        .lineLimit(2...6).btInput(multiline: true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow("Style")
                    StyleChips(current: t.style) { pr in
                        m.updateText(id) { $0.style = pr.style; $0.textColor = pr.color; if let bg = pr.bg { $0.boxColor = bg } }
                    }
                }
                BTSliderRow(label: "Size", value: "\(Int(t.px)) px", v: Binding(get: { t.px }, set: { v in m.updateText(id) { $0.size = v.rounded() } }), range: 16...240, step: 1)
                HStack(spacing: 16) {
                    BTColorWell(label: "Text color", hex: Binding(get: { t.textColor }, set: { v in m.updateText(id) { $0.textColor = v } }))
                    if t.style == "box" || t.style == "soft" {
                        BTColorWell(label: "Box color", hex: Binding(get: { t.boxColor.count > 7 ? "#FFFFFF" : t.boxColor }, set: { v in m.updateText(id) { $0.boxColor = v } }))
                    }
                }
                RotationRow(value: t.rotation) { v in m.updateText(id) { $0.rotation = v } }
                Text("Drag it on the video to move it. Drag its ends on the timeline to change timing.").font(BT.font(12)).foregroundStyle(BT.muted)
                Button("Delete") { m.deleteText(id) }.buttonStyle(BTButtonStyle(kind: .danger, full: true))
            }
        }
    }
}

/// The 5 TikTok text looks (artifact: presetChips / .tstyle): 44×36, purple gradient, "Aa" drawn in each style.
struct StyleChips: View {
    let current: String
    let pick: (BTTextOverlay.Preset) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(BTTextOverlay.presets, id: \.style) { p in
                Button { pick(p) } label: {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(LinearGradient(colors: [Color(hex: 0x6B5A8E), Color(hex: 0x3D3550)], startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1)))
                        .overlay(sample(p))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(current == p.style ? BT.accent : Color(hex: 0x2E2E38), lineWidth: 1.5))
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(.plain)
                .help(p.name)
                .accessibilityLabel("\(p.name) text style")
                .accessibilityAddTraits(current == p.style ? .isSelected : [])
            }
        }
    }

    private func sample(_ p: BTTextOverlay.Preset) -> some View { Self.sample(p, size: 14) }

    @ViewBuilder static func sample(_ p: BTTextOverlay.Preset, size: CGFloat) -> some View {
        let base = Text("Aa").font(BTFonts.video(size))
        switch p.style {
        case "outline": TikTokText(text: "Aa", size: size, color: .white, outline: true)
        case "box": base.foregroundStyle(Color.black).padding(.horizontal, 5).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 4).fill(Color.white))
        case "soft": base.foregroundStyle(Color.white).padding(.horizontal, 5).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.5)))
        case "shadow": base.foregroundStyle(Color.white).shadow(color: .black.opacity(0.65), radius: 2, y: 1)
        default: base.foregroundStyle(Color.white)
        }
    }
}

// MARK: - Frame

/// FRAME: Fill 9:16 / Fit (bars).
struct FramePanel: View {
    @ObservedObject var m: EditorModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Frame")
            HStack(spacing: 8) {
                frameBtn("Fill 9:16", on: m.p.fill) { m.setFill(true) }
                frameBtn("Fit (bars)", on: !m.p.fill) { m.setFill(false) }
            }
        }
    }
    private func frameBtn(_ t: String, on: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(BT.font(13, .medium)).foregroundStyle(on ? BT.accent : BT.text)
                .frame(maxWidth: .infinity).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(BT.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? BT.accent : BT.border2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Clip

/// Right panel (Mac) / Speed sheet (iPhone): CLIP buttons + SPEED.
struct ClipInspector: View {
    @ObservedObject var m: EditorModel
    static let speeds: [Double] = [0.5, 0.75, 1, 1.1, 1.2, 1.25, 1.3, 1.4, 1.5, 1.75, 2]

    var body: some View {
        let t = m.target
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Clip")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                Button { m.split() } label: { Label("Split", systemImage: "scissors") }.buttonStyle(BTButtonStyle(small: true, full: true))
                Button { m.toggleCut() } label: { Label("Cut / restore", systemImage: "trash") }.buttonStyle(BTButtonStyle(small: true, full: true))
                Button { m.flip() } label: { Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }.buttonStyle(BTButtonStyle(small: true, full: true))
                Button { m.toggleMute() } label: { Label(t?.muted == true ? "Unmute clip" : "Mute clip", systemImage: t?.muted == true ? "speaker.slash" : "speaker.wave.1") }
                    .buttonStyle(BTButtonStyle(small: true, full: true))
            }
            BTCollapse(title: "Speed", state: EditorModel.speedLabel(t?.speed ?? 1)) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("This clip: \(EditorModel.speedLabel(t?.speed ?? 1))").font(BT.font(12)).foregroundStyle(BT.muted)
                    WrapLayout(spacing: 4) {
                        ForEach(Self.speeds, id: \.self) { v in
                            let on = abs((t?.speed ?? 1) - v) < 0.001
                            Button(EditorModel.speedLabel(v)) { m.setSpeed(v) }
                                .buttonStyle(.plain)
                                .font(BT.font(11, on ? .semibold : .regular))
                                .foregroundStyle(on ? BT.onAccent : BT.text)
                                .padding(.horizontal, 8).frame(height: 26)
                                .background(RoundedRectangle(cornerRadius: 6).fill(on ? BT.accent : Color(hex: 0x25252B)))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? BT.accent : BT.border2))
                        }
                    }
                    BTSliderRow(label: "Custom", value: String(format: "%.2fx", t?.speed ?? 1),
                                v: Binding(get: { t?.speed ?? 1 }, set: { m.setSpeed(($0 * 20).rounded() / 20) }), range: 0.5...2)
                    Button("Apply this speed to all clips") { m.applySpeedToAll() }.buttonStyle(BTButtonStyle(full: true))
                    Text("Your voice keeps its normal pitch at any speed.").font(BT.font(12)).foregroundStyle(BT.muted)
                }
            }
            Text("Click a clip, text, picture or sound to edit it here. Speed and clip tools below work on the clip under the playhead.")
                .font(BT.font(12)).foregroundStyle(BT.muted).padding(.top, 8)
        }
    }
}

/// The selected sticker: color, size, rotation, delete.
struct StickerInspector: View {
    @ObservedObject var m: EditorModel
    var body: some View {
        if let id = m.selectedSticker, let s = m.p.stickers.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 14) {
                Text(s.spec.name).font(BT.font(13, .semibold))
                BTColorWell(label: "Color", hex: Binding(get: { s.color }, set: { v in m.updateSticker(id) { $0.color = v } }))
                BTSliderRow(label: "Size", value: "\(Int(s.w * 100))%", v: Binding(get: { s.w }, set: { v in m.updateSticker(id) { $0.w = v } }), range: 0.05...0.9)
                RotationRow(value: s.rotation) { v in m.updateSticker(id) { $0.rotation = v } }
                Text("Drag it on the video to move it. Drag its ends on the timeline to change timing.").font(BT.font(12)).foregroundStyle(BT.muted)
                Button("Delete") { m.deleteSticker(id) }.buttonStyle(BTButtonStyle(kind: .danger, full: true))
            }
        }
    }
}
