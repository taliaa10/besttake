#if os(iOS)
import SwiftUI

/// Script row (.item): 12 padding, 15pt title, 13pt meta, 44pt edit button.
struct ScriptRow: View {
    let script: Script
    let selected: Bool
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(script.title.isEmpty ? "Untitled" : script.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FT.ink)
                    .lineLimit(1)
                Text("\(script.wordCount) words · ≈ \(script.estSeconds)s")
                    .font(.system(size: 13))
                    .foregroundStyle(FT.dim)
            }
            Spacer(minLength: 8)
            CircleIconButton(systemName: "pencil", size: 44, action: onEdit)
        }
        .padding(12)
        .ftCard(radius: 16, highlighted: selected)
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// Scripts sheet used on the camera screen.
struct ScriptsPanel: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Script?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Scripts").font(.system(size: 19, weight: .bold)).foregroundStyle(FT.ink)
                Spacer()
                Button("Paste") { store.pasteScript() }.buttonStyle(PillButtonStyle(filled: false))
                Button("+ New") { editing = Script(title: "", body: "") }.buttonStyle(PillButtonStyle(filled: false))
                Button("Done") { dismiss() }.buttonStyle(PillButtonStyle())
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.scripts) { script in
                        ScriptRow(script: script,
                                  selected: script.id == store.currentScript?.id,
                                  onEdit: { editing = script })
                            .onTapGesture {
                                store.pick(script)
                                dismiss()
                            }
                    }
                }
                .padding(.bottom, 20)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 22)
        .sheet(item: $editing) { script in
            ScriptEditor(script: script).environmentObject(store)
        }
    }
}

struct ScriptEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var script: Script
    @State private var confirmDelete = false

    init(script: Script) {
        _script = State(initialValue: script)
    }

    private var isNew: Bool { !store.scripts.contains { $0.id == script.id } }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("Title").font(.system(size: 13, weight: .semibold)).foregroundStyle(FT.dim)
                TextField("Title", text: $script.title)
                    .font(.system(size: 16))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .ftCard(radius: 14)
                    .padding(.bottom, 8)
                Text("Script").font(.system(size: 13, weight: .semibold)).foregroundStyle(FT.dim)
                TextEditor(text: $script.body)
                    .font(.system(size: 16))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .ftCard(radius: 14)
                HStack {
                    Text("\(script.wordCount) words · ≈ \(script.estSeconds)s")
                        .font(.system(size: 13))
                        .foregroundStyle(FT.dim)
                    Spacer()
                    if !isNew {
                        Button("Delete script", role: .destructive) { confirmDelete = true }
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .padding(.top, 6)
            }
            .padding(18)
            .background(FT.sheet.ignoresSafeArea())
            .navigationTitle(isNew ? "New script" : "Edit script")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.save(script)
                        dismiss()
                    }
                    .disabled(script.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Delete this script?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.deleteScript(script.id)
                    dismiss()
                }
            }
        }
    }
}

#endif
