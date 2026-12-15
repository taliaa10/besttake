import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Picking several videos on All videos (artifact: psel + pselBar): set the product on all of them at once, or delete them.
@MainActor final class VideoSelect: ObservableObject {
    static let shared = VideoSelect()
    @Published var selecting = false
    @Published var selected: Set<UUID> = []
    var visible: [UUID] = []
    func toggle(_ id: UUID) { if selected.contains(id) { selected.remove(id) } else { selected.insert(id) } }
    func done() { selecting = false; selected = [] }
}

/// Where each video card sits (for drag-a-box selecting on the Mac).
struct CardFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// The floating bar while videos are picked.
struct VideoSelectBar: View {
    @EnvironmentObject var library: Library
    @ObservedObject var vs = VideoSelect.shared
    @State private var confirmDelete = false

    var body: some View {
        let n = vs.selected.count
        let content = Group {
            Text(n > 0 ? "\(n) selected" : (isPhone ? "Tap videos to select them" : "Click videos, or drag a box over them"))
                .font(BT.font(12.5, .semibold)).foregroundStyle(.white).lineLimit(1)
            Button(vs.visible.allSatisfy { vs.selected.contains($0) } && !vs.visible.isEmpty ? "Clear all" : "Select all") {
                if vs.visible.allSatisfy({ vs.selected.contains($0) }) { vs.selected = [] } else { vs.selected = Set(vs.visible) }
            }
            .buttonStyle(BTButtonStyle(small: true))
        }
        let actions = Group {
            // the same searchable picker as Post details: search by name or product ID, paste a TikTok Shop link, recent & most used first
            ProductPicker(selected: nil, placeholder: "Set product…", noneOption: "No product",
                          pick: { setProduct($0.isEmpty ? "__none" : $0) },
                          addNew: { Modals.shared.showProducts(adding: true) })
                .frame(width: isPhone ? nil : 260).disabled(n == 0).opacity(n == 0 ? 0.45 : 1)
            Button("Delete") { confirmDelete = true }.buttonStyle(BTButtonStyle(kind: .danger, small: true)).disabled(n == 0)
            Button("Done") { vs.done() }.buttonStyle(BTButtonStyle(kind: .primary, small: true))
        }
        return Group {
            if isPhone {
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 10) { content }; HStack(spacing: 6) { actions } }
            } else {
                HStack(spacing: 10) { content; actions }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0x1D1D23)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0x3A3A45)))
        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
        .padding(.horizontal, isPhone ? 12 : 0)
        .fixedSize(horizontal: !isPhone, vertical: true)
        .confirmationDialog("Delete \(n) video\(n == 1 ? "" : "s")? Your original files and anything already exported aren't touched.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                for id in vs.selected { if let p = library.projects.first(where: { $0.id == id }) { library.delete(p) } }
                vs.done()
            }
        }
    }

    private func setProduct(_ v: String) {
        guard !v.isEmpty else { return }
        let key: String? = v == "__none" ? nil : v
        var n = 0
        for id in vs.selected {
            guard var q = library.projects.first(where: { $0.id == id }) else { continue }
            q.review.productKey = key
            library.save(q); n += 1
        }
        if let key { library.noteProductUse(key) }
        let name = key.flatMap { k in library.settings.products.first { $0.key == k }?.name }
        Toast.shared.show("\(n) video\(n == 1 ? "" : "s") now \(name.map { "on " + $0 } ?? "with no product")")
    }
}
