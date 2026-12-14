import SwiftUI
import UniformTypeIdentifiers

/// Products & settings (artifact: the products modal).
struct ProductsSettingsView: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var find = ""
    @State private var draft = BTProduct()
    @State private var adding = false
    @State private var namesText = ""
    @State private var pickingFolder = false
    @State private var folderName = ExportFolder.resolve()?.lastPathComponent

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Products & settings").font(BT.font(18, .bold))
                Spacer()
                Button("Done") { saveNames(); dismiss() }.buttonStyle(BTButtonStyle(kind: .primary))
            }
            .padding(18)
            .overlay(alignment: .bottom) { Rectangle().fill(BT.border).frame(height: 1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TextField("Search your products…", text: $find).btField()
                    VStack(spacing: 6) {
                        if library.settings.products.isEmpty {
                            Text("No products yet. Add your first one below.").font(BT.font(13)).foregroundStyle(BT.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(filtered) { p in productRow(p) }
                    }
                    addForm
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Content folder")
                        HStack {
                            Text(folderName.map { "\($0) › <Brand> › Approved" } ?? "iCloud Drive › BestTake › Exports (default)")
                                .font(BT.font(13)).foregroundStyle(folderName == nil ? BT.muted : BT.text).lineLimit(1)
                            Spacer()
                            if folderName != nil { Button("Reset") { ExportFolder.clear(); folderName = nil }.buttonStyle(BTButtonStyle(small: true)) }
                            Button("Choose") { pickingFolder = true }.buttonStyle(BTButtonStyle(small: true))
                        }
                        Text("Where exports go. Pick your iCloud Drive › Content folder so your TikTok draft uploader finds them.").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Button names to pick from")
                        TextEditor(text: $namesText).font(BT.font(13)).frame(height: 120).scrollContentBackground(.hidden).btField()
                        Text("One per line. Max 30 characters each.").font(BT.font(12)).foregroundStyle(BT.muted)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Video quality")
                        HStack(spacing: 10) {
                            Picker("Resolution", selection: $library.settings.exportHeight) {
                                Text("720 × 1280").tag(1280); Text("1080 × 1920").tag(1920); Text("2160 × 3840 (4K)").tag(3840)
                            }
                            .btField()
                            Picker("Frame rate", selection: $library.settings.exportFPS) {
                                Text("24").tag(24); Text("30").tag(30); Text("60").tag(60)
                            }
                            .btField()
                        }
                    }
                    Text(library.usingICloud ? "Everything is saved in iCloud Drive › BestTake, so your iPhone and Mac share it." : "iCloud is off: products are saved on this device only.")
                        .font(BT.font(12)).foregroundStyle(BT.muted)
                }
                .padding(18)
            }
        }
        .background(BT.panel)
        .foregroundStyle(BT.text)
        .frame(minWidth: isPhone ? nil : 560, minHeight: isPhone ? nil : 640)
        .onAppear { namesText = library.settings.linkNames.joined(separator: "\n") }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r { ExportFolder.set(u); folderName = u.lastPathComponent }
        }
        .preferredColorScheme(.dark)
    }

    private var filtered: [BTProduct] {
        find.isEmpty ? library.settings.products : library.settings.products.filter { "\($0.name) \($0.brand) \($0.shop)".localizedCaseInsensitiveContains(find) }
    }

    private func productRow(_ p: BTProduct) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(BT.font(14, .semibold))
                Text("\(p.brand) · ID \(p.id.isEmpty ? "missing" : p.id)\(p.shop.isEmpty ? "" : " · " + p.shop)").font(BT.font(12)).foregroundStyle(p.id.isEmpty ? BT.amber : BT.muted)
            }
            Spacer()
            Button("Edit") { draft = p; adding = true }.buttonStyle(BTButtonStyle(small: true))
            Button("Delete") { library.settings.products.removeAll { $0.key == p.key } }.buttonStyle(BTButtonStyle(kind: .danger, small: true))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.surface))
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { adding.toggle() } label: {
                Text(adding ? "– Hide" : "+ Add a product").font(BT.font(13, .semibold)).foregroundStyle(BT.accent)
            }
            .buttonStyle(.plain)
            if adding {
                field("Product name", "LeeFar Cutting Mix", $draft.name)
                field("Brand (folder name)", "Leefar", $draft.brand)
                field("Product ID", "From the product's TikTok Shop link", $draft.id)
                field("Shop name", "As it shows in TikTok Shop", $draft.shop)
                field("Link name (max 30)", "LeeFar Cutting Mix", Binding(get: { draft.linkName }, set: { draft.linkName = String($0.prefix(30)) }))
                field("Usual hashtags", "#leefar #cuttingmix", $draft.tags)
                HStack {
                    Spacer()
                    Button("Clear") { draft = BTProduct() }.buttonStyle(BTButtonStyle())
                    Button("Save product") { saveDraft() }.buttonStyle(BTButtonStyle(kind: .primary))
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x18181D)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(BT.border))
    }

    private func field(_ label: String, _ placeholder: String, _ b: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(BT.font(12)).foregroundStyle(BT.muted)
            TextField(placeholder, text: b).btField()
        }
    }

    private func saveDraft() {
        var d = draft
        d.name = d.name.trimmingCharacters(in: .whitespaces)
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
}
