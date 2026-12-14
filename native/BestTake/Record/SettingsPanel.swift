#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct SettingsPanel: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Settings").font(.system(size: 19, weight: .bold)).foregroundStyle(FT.ink)
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(PillButtonStyle())
                }
                .padding(.bottom, 14)

                row("Save folder", "BestTake projects (iCloud)") { EmptyView() }
                row("Studio audio", "Apple's Studio mix like the Camera app: clearer, louder voice, less room noise. Adds a few seconds after each take.") {
                    Seg(options: [(true, "On"), (false, "Off")], selection: $store.settings.studioAudio)
                }
                row("Also save to Photos", nil) {
                    Seg(options: [(false, "Off"), (true, "On")], selection: $store.settings.saveToPhotos)
                }
                row("Mirror saved video", "Off = text reads normally, like the iPhone camera") {
                    Seg(options: [(false, "Off"), (true, "On")], selection: $store.settings.mirrorSaved)
                }
                row("Show camera info", nil) {
                    Seg(options: [(true, "On"), (false, "Off")], selection: $store.settings.showCameraInfo)
                }
                row("Prompter starts when you record", nil) {
                    Seg(options: [(true, "On"), (false, "Off")], selection: $store.settings.prompterStartsWithRecord)
                }
                row("Countdown", nil) {
                    Seg(options: [(0, "Off"), (3, "3s"), (5, "5s"), (10, "10s")], selection: $store.settings.countdown)
                }

                Text("Records 1080×1920 at up to 60 fps (HEVC, about \(Recorder.videoBitRate / 1_000_000) Mbps, AAC 48 kHz stereo). Each take stays on this phone and is copied to your BestTake Inbox automatically.")
                    .font(.system(size: 13))
                    .foregroundStyle(FT.dim)
                    .padding(.top, 14)
                Text("App updated \(appBuildStamp)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(FT.pink)
                    .padding(.top, 8)
            }
            .padding(18)
        }
    }

    private func row<Trailing: View>(_ title: String, _ subtitle: String?, @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(FT.border).frame(height: 1)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15)).foregroundStyle(FT.ink)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 13)).foregroundStyle(FT.dim)
                    }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .frame(minHeight: 52)
            .padding(.vertical, 6)
        }
    }
}

/// Opens the Files picker so you can choose iCloud Drive › BestTake Inbox once.
struct FolderPickerButton: View {
    @EnvironmentObject var store: AppStore
    var title: String
    var filled = true
    @State private var picking = false

    var body: some View {
        Button(title) { picking = true }
            .buttonStyle(PillButtonStyle(filled: filled))
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType.folder]) { result in
                if case .success(let url) = result {
                    store.setFolder(url)
                }
            }
    }
}

#endif
