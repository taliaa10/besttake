#if os(iOS)
import SwiftUI
import AVKit

enum Thumbs {
    static let cache = NSCache<NSURL, UIImage>()

    static func image(for url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 426)
        guard let cg = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image else {
            return nil
        }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

struct TakeThumb: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(hex: 0x3A2C2F)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .clipped()
        .task(id: url) { image = await Thumbs.image(for: url) }
    }
}

/// Take row (.item with .thumb and .chk), matching the web app.
struct TakeRow: View {
    let take: Take
    let url: URL
    let selected: Bool
    let onToggle: () -> Void
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            TakeThumb(url: url)
                .frame(width: 54, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .onTapGesture(perform: onPlay)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(take.label)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FT.ink)
                        .lineLimit(1)
                    if take.sent {
                        Text("Sent")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(hex: 0x9FE3B6))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x22422F)))
                    }
                }
                Text("\(take.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(formatDuration(take.duration)) · \(String(format: "%.1f MB", Double(take.bytes) / 1_000_000))")
                    .font(.system(size: 13))
                    .foregroundStyle(FT.dim)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)

            ZStack {
                Circle()
                    .strokeBorder(selected ? FT.pink : Color(hex: 0x6B6066), lineWidth: 2)
                    .background(Circle().fill(selected ? FT.pink : Color.clear))
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(FT.onPink)
                }
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
            .onTapGesture(perform: onToggle)
        }
        .padding(12)
        .ftCard(radius: 16, highlighted: selected)
    }
}

struct ReviewTakeView: View {
    let take: Take
    let close: () -> Void
    @EnvironmentObject private var store: AppStore
    @State private var player = AVPlayer()
    @State private var confirmRetake = false
    @State private var isSending = false

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review Take").font(BT.font(24, .bold)).foregroundStyle(FT.ink)
                    Text(take.label).font(BT.font(14)).foregroundStyle(FT.dim).lineLimit(1)
                }
                Spacer()
                Text("\(formatDuration(take.duration)) · \(String(format: "%.1f MB", Double(take.bytes) / 1_000_000))")
                    .font(BT.font(13, .semibold))
                    .foregroundStyle(FT.dim)
                    .monospacedDigit()
            }

            GeometryReader { geometry in
                VideoPlayer(player: player)
                    .frame(width: min(geometry.size.width, geometry.size.height * 9 / 16),
                           height: geometry.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(FT.border) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 8) {
                actionButton("Retake", icon: "arrow.counterclockwise") { confirmRetake = true }
                actionButton("Add to Batch", icon: "square.stack") {
                    store.setInBatch(take.id, true)
                    keepAndClose(message: "Added to Batch")
                }
            }
            HStack(spacing: 8) {
                actionButton("Save Draft", icon: "tray") { keepAndClose(message: "Saved to Drafts") }
                actionButton(isSending ? "Sending…" : "Send to BestTake", icon: "paperplane", primary: true) {
                    player.pause()
                    isSending = true
                    store.send([take.id]) { success in
                        isSending = false
                        if success { keepAndClose() }
                    }
                }
            }
        }
        .disabled(isSending)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FT.bg.ignoresSafeArea())
        .onAppear { player.replaceCurrentItem(with: AVPlayerItem(url: store.fileURL(take))) }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        .confirmationDialog("Discard this take and return to the camera?", isPresented: $confirmRetake,
                            titleVisibility: .visible) {
            Button("Discard and Retake", role: .destructive) {
                player.pause()
                player.replaceCurrentItem(with: nil)
                store.delete([take.id])
                close()
            }
        }
    }

    private func actionButton(_ title: String, icon: String, primary: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(BT.font(14, .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(primary ? FT.onPink : FT.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .padding(.horizontal, 4)
                .background(primary ? FT.pink : FT.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(primary ? Color.clear : FT.border) }
        }
        .buttonStyle(.plain)
    }

    private func keepAndClose(message: String? = nil) {
        player.pause()
        if store.settings.saveToPhotos { store.saveToPhotos([take.id], quiet: true) }
        if let message { store.banner = message }
        close()
    }
}

struct TakesPanel: View {
    enum Section: String, CaseIterable, Identifiable {
        case drafts = "Drafts", batch = "Batch", sent = "Sent"
        var id: Self { self }
    }

    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var onRerecord: (Take) -> Void

    @State private var section: Section = .drafts
    @State private var selected: Set<UUID> = []
    @State private var playing: Take?
    @State private var confirmDelete = false

    private var visibleTakes: [Take] {
        store.takes.filter { take in
            switch section {
            case .drafts: !take.sent && take.inBatch != true
            case .batch: !take.sent && take.inBatch == true
            case .sent: take.sent
            }
        }
    }

    private var sendableIDs: [UUID] {
        guard section != .sent else { return [] }
        return visibleTakes.filter {
            !store.sendingIDs.contains($0.id) && (selected.contains($0.id) || (section == .batch && selected.isEmpty))
        }.map(\.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Your takes").font(.system(size: 19, weight: .bold)).foregroundStyle(FT.ink)
                Spacer()
                Button("Select all") { selected = Set(visibleTakes.map(\.id)) }
                    .buttonStyle(PillButtonStyle(filled: false))
                    .disabled(visibleTakes.isEmpty)
                Button("Done") { dismiss() }.buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 14)

            Picker("Take status", selection: $section) {
                ForEach(Section.allCases) { section in Text(section.rawValue).tag(section) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
            .onChange(of: section) { selected = [] }

            if visibleTakes.isEmpty {
                Spacer()
                Text("No \(section == .sent ? "sent takes" : section.rawValue.lowercased()) yet.")
                    .font(.system(size: 15))
                    .foregroundStyle(FT.dim)
                    .multilineTextAlignment(.center)
                    .padding(28)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(visibleTakes) { take in
                            TakeRow(take: take,
                                    url: store.fileURL(take),
                                    selected: selected.contains(take.id),
                                    onToggle: { toggle(take.id) },
                                    onPlay: { playing = take })
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
                }
            }

            VStack(spacing: 8) {
                if section != .sent {
                    Button {
                        store.send(sendableIDs)
                        selected = []
                    } label: {
                        Text(section == .batch && selected.isEmpty ? "Send Batch to BestTake" : "Send Selected to BestTake")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(FT.onPink)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(FT.pink, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .opacity(sendableIDs.isEmpty ? 0.45 : 1)
                    .disabled(sendableIDs.isEmpty)
                }

                HStack(spacing: 8) {
                    ghostButton("Save to Photos", color: FT.ink) { store.saveToPhotos(Array(selected)) }
                    ghostButton("Delete", color: Color(hex: 0xFF8A9A)) { confirmDelete = true }
                }
                .opacity(selected.isEmpty ? 0.4 : 1)
                .allowsHitTesting(!selected.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .background(FT.sheet)
            .overlay(alignment: .top) { Rectangle().fill(FT.border).frame(height: 1) }
        }
        .fullScreenCover(item: $playing) { take in
            TakePlayer(take: take, onRerecord: { onRerecord(take) })
                .environmentObject(store)
        }
        .confirmationDialog("Delete \(selected.count) take\(selected.count == 1 ? "" : "s") from this phone?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(Array(selected))
                selected = []
            }
        } message: {
            Text("Copies already in BestTake Inbox stay there.")
        }
    }

    private func ghostButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 14).strokeBorder(FT.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
}

struct TakePlayer: View {
    let take: Take
    var onRerecord: () -> Void
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var player = AVPlayer()

    private var currentTake: Take { store.takes.first { $0.id == take.id } ?? take }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(take.label).font(.system(size: 16, weight: .bold)).foregroundStyle(FT.ink)
                Spacer()
                Text("\(formatDuration(take.duration)) · \(String(format: "%.1f MB", Double(take.bytes) / 1_000_000))")
                    .font(.system(size: 13))
                    .foregroundStyle(FT.dim)
            }
            VideoPlayer(player: player)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            HStack(spacing: 8) {
                Button("Close") { player.pause(); dismiss() }.buttonStyle(PillButtonStyle(filled: false))
                Button("Delete") {
                    player.pause()
                    store.delete([take.id])
                    dismiss()
                }
                .buttonStyle(PillButtonStyle(filled: false))
                if !currentTake.sent {
                    Menu("More") {
                        Button("Send to BestTake") { store.send([take.id]) }
                        Button(currentTake.inBatch == true ? "Move to Drafts" : "Add to Batch") {
                            store.setInBatch(take.id, currentTake.inBatch != true)
                            dismiss()
                        }
                    }
                    .buttonStyle(PillButtonStyle(filled: false))
                    .disabled(store.sendingIDs.contains(take.id))
                }
                Spacer()
                Button("Re-record") {
                    player.pause()
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onRerecord() }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .background(Color.black.opacity(0.92).ignoresSafeArea())
        .bannerOverlay()
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: store.fileURL(take)))
            player.play()
        }
        .onDisappear { player.pause() }
    }
}

#endif
