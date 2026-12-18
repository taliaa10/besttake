#if os(iOS)
import SwiftUI

enum HomeSheet: String, Identifiable {
    case takes, settings
    var id: String { rawValue }
}

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    var startFilming: () -> Void

    @State private var sheet: HomeSheet?
    @State private var editing: Script?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    HStack(spacing: 0) {
                        Text("Record").foregroundStyle(FT.ink)
                    }
                    .font(BT.font(26, .bold))
                    Spacer()
                    CircleIconButton(systemName: "slider.horizontal.3", size: 40) { sheet = .settings }
                }

                Button(action: startFilming) {
                    HStack(spacing: 10) {
                        Image(systemName: "record.circle").font(.system(size: 20, weight: .semibold))
                        Text("Start filming").font(BT.font(17, .bold))
                    }
                        .foregroundStyle(FT.onPink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(RoundedRectangle(cornerRadius: 14).fill(FT.pink))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                                takesCard

                HStack(spacing: 8) {
                    Text("Scripts").font(BT.font(16, .bold)).foregroundStyle(FT.ink)
                    Spacer()
                    Button("Paste from Trakr") { store.pasteScript() }.buttonStyle(PillButtonStyle(filled: false, size: 13))
                    Button("+ New") { editing = Script(title: "", body: "") }.buttonStyle(PillButtonStyle(filled: false, size: 13))
                }
                .padding(.top, 4)

                Text("Tap a script to film with it. To add one from Trakr, tap Copy all text on its Full Script box, then Paste from Trakr here.")
                    .font(BT.font(12.5))
                    .foregroundStyle(FT.dim)

                VStack(spacing: 10) {
                    ForEach(store.scripts) { script in
                        ScriptRow(script: script,
                                  selected: script.id == store.currentScript?.id,
                                  onEdit: { editing = script })
                            .onTapGesture {
                                store.pick(script)
                                startFilming()
                            }
                    }
                }

                Text("App updated \(appBuildStamp)")
                    .font(BT.font(12))
                    .foregroundStyle(FT.dim)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 14)
            .padding(.top, 20)
            .padding(.bottom, 110)   // room for BestTake's bottom bar
        }
        .background(BTBackdrop())   // same glow + glass look as the rest of the app
        .sheet(item: $sheet) { which in
            sheetContent(which)
                .environmentObject(store)
                .presentationBackground(FT.sheet)
                .presentationCornerRadius(24)
                .presentationDragIndicator(.visible)
                .bannerOverlay()
        }
        .sheet(item: $editing) { script in
            ScriptEditor(script: script).environmentObject(store)
        }
    }

    @ViewBuilder private func sheetContent(_ which: HomeSheet) -> some View {
        switch which {
        case .takes:
            TakesPanel(onRerecord: { take in
                store.takeLabel = take.label
                sheet = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { startFilming() }
            })
        case .settings:
            SettingsPanel()
        }
    }

    private var takesCard: some View {
        let unsent = store.takes.filter { !$0.sent }.count
        let title = store.takes.isEmpty ? "No takes yet" : (unsent == 0 ? "All takes sent" : "\(unsent) not sent yet")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(BT.font(16, .bold)).foregroundStyle(FT.ink)
                Text("\(store.takes.count) saved on this phone")
                    .font(BT.font(13))
                    .foregroundStyle(FT.dim)
            }
            Spacer()
            Button("View") { sheet = .takes }.buttonStyle(PillButtonStyle())
        }
        .padding(16)
        .ftCard()
    }

    private var folderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose your BestTake Inbox").font(BT.font(16, .bold)).foregroundStyle(FT.ink)
            Text("Choose where to send takes when you’re ready.")
                .font(BT.font(13))
                .foregroundStyle(FT.dim)
            FolderPickerButton(title: "Choose folder")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ftCard(highlighted: true)
    }
}

#endif
