import SwiftUI
import UniformTypeIdentifiers

/// "Refresh from Trakr" (artifact: trakr.js refreshUI). Trakr only answers while you're signed in
/// to ChatGPT, so you open its feed in your browser, copy the page, and paste it here.
struct TrakrRefreshSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.openURL) private var openURL
    @State private var paste = ""
    @State private var picking = false
    var after: () -> Void = {}

    private func dismiss() { Modals.shared.trakr = false }

    var body: some View {
        BTModalCard(width: 520) {
            BTModalTitle("Refresh from Trakr")
            Text(when).font(BT.font(12)).foregroundStyle(BT.muted)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("1.").font(BT.font(13))
                    Button("Open Trakr's copy feed") { openURL(BTTrakr.feedURL) }.buttonStyle(BTButtonStyle(small: true))
                    Text("opens in your browser, where you're signed in to ChatGPT").font(BT.font(12)).foregroundStyle(BT.muted)
                }
                Text("2.  On that page press ⌘A then ⌘C").font(BT.font(13))
                HStack(spacing: 4) {
                    Text("3.  Paste it here").font(BT.font(13))
                    Text("(or save the page with ⌘S and").font(BT.font(12)).foregroundStyle(BT.muted)
                    Button("choose the file") { picking = true }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline()
                    Text(")").font(BT.font(12)).foregroundStyle(BT.muted)
                }
            }
            TextEditor(text: $paste)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 110).scrollContentBackground(.hidden).btField()
                .overlay(alignment: .topLeading) { if paste.isEmpty { Text("Paste here: {\"items\":[…").font(BT.font(12)).foregroundStyle(BT.dim).padding(10).allowsHitTesting(false) } }
                .onChange(of: paste) { if paste.trimmingCharacters(in: .whitespaces).hasPrefix("{") && paste.contains("\"items\"") { save(paste) } }
            BTModalActions {
                Button("Close") { dismiss() }.buttonStyle(BTButtonStyle())
                Button("Save copy") { save(paste) }.buttonStyle(BTButtonStyle(kind: .primary))
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .plainText, .html, .data]) { r in
            if case .success(let u) = r {
                let s = u.startAccessingSecurityScopedResource(); defer { if s { u.stopAccessingSecurityScopedResource() } }
                if let t = try? String(contentsOf: u, encoding: .utf8) { save(t) }
            }
        }
    }

    private var when: String {
        guard let d = library.settings.trakr else { return "Not connected yet. Do this once now, and again whenever you add copy in Trakr." }
        let m = Int(Date().timeIntervalSince(d.fetchedAt) / 60)
        let ago = m < 1 ? "just now" : m < 60 ? "\(m) min ago" : m < 1440 ? "\(m / 60) h ago" : "\(m / 1440) days ago"
        return "Last refreshed \(ago) · \(d.items.count) pieces of copy"
    }

    private func save(_ text: String) {
        do {
            let t = try BTTrakr.parse(text)
            library.settings.trakr = t
            Toast.shared.show("Saved \(t.items.count) pieces of copy from Trakr")
            dismiss(); after()
        } catch {
            Toast.shared.show(error.localizedDescription)
        }
    }
}

/// Picker popover for one kind of Trakr copy (artifact: Trakr.picker): search, Show all brands, ★ first.
struct TrakrPicker: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    let kind: String
    let brand: String
    let title: String
    var showTitle = true
    let onPick: (BTTrakr.Item) -> Void
    @State private var q = ""
    @State private var allBrands = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if showTitle { Text(title).font(BT.font(14, .bold)) }
                Spacer()
                Button("Refresh") { dismiss(); Modals.shared.showTrakr() }.buttonStyle(.plain).font(BT.font(12)).foregroundStyle(BT.accent).underline()
            }
            TextField("Search your copy", text: $q).btField()
            if !brand.isEmpty { BTCheck(label: "Show all brands", isOn: $allBrands, small: true) }
            ScrollView {
                VStack(spacing: 6) {
                    let rows = (library.settings.trakr?.items(kind, brand: allBrands ? "" : brand) ?? []).filter { q.isEmpty || $0.copyText.localizedCaseInsensitiveContains(q) }
                    if rows.isEmpty {
                        Text(library.settings.trakr == nil ? "No copy saved yet." : "Nothing here for this brand. Try Show all brands.").font(BT.font(12)).foregroundStyle(BT.muted).padding(8)
                    }
                    ForEach(rows) { i in
                        Button { onPick(i); dismiss() } label: {
                            HStack(alignment: .top, spacing: 6) {
                                Text(i.favorite == 1 ? "★" : " ").font(BT.font(12)).foregroundStyle(BT.amber).frame(width: 14)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(i.copyText).font(BT.font(isPhone ? 15 : 13)).foregroundStyle(Color(hex: 0xEDEDF2)).lineLimit(4).multilineTextAlignment(.leading)
                                    Text((i.brands.isEmpty ? "General" : i.brands.joined(separator: ", ")) + (i.blocks.count > 1 ? " · \(i.blocks.count) blocks" : ""))
                                        .font(BT.font(11)).foregroundStyle(BT.muted)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x1B1B21)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: isPhone ? .infinity : 320)
        }
        .padding(isPhone ? 16 : 12)
        .frame(width: isPhone ? nil : 340)
        .background(BT.surface).foregroundStyle(BT.text)
        .btScheme()
        .onAppear { if library.settings.trakr == nil { dismiss(); Modals.shared.showTrakr() } }
    }
}

/// A "From Trakr" button that opens the picker as a popover.
struct TrakrButton: View {
    @EnvironmentObject var library: Library
    let kind: String
    let brand: String
    let title: String
    var small = false
    var label = "From Trakr"
    var pill = false
    let onPick: (BTTrakr.Item) -> Void
    @State private var open = false
    var body: some View {
        Button(label) { open = true }
            .buttonStyle(BTAnyButtonStyle(pill: pill, small: small))
            .btPicker(isPresented: $open, title: title) {
                TrakrPicker(kind: kind, brand: brand, title: title, showTitle: !isPhone, onPick: onPick).environmentObject(library)
            }
    }
}
