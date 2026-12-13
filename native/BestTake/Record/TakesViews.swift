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

struct TakesPanel: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var onRerecord: (Take) -> Void

    @State private var selected: Set<UUID> = []
    @State private var playing: Take?
    @State private var confirmDelete = false

    private var unsentIDs: [UUID] { store.takes.filter { !$0.sent }.map(\.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Your takes").font(.system(size: 19, weight: .bold)).foregroundStyle(FT.ink)
                Spacer()
                Button("Select new") { selected = Set(unsentIDs) }.buttonStyle(PillButtonStyle(filled: false))
                Button("Done") { dismiss() }.buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 14)

            if store.takes.isEmpty {
                Spacer()
                Text("No takes yet. Record one and it shows up here.")
                    .font(.system(size: 15))
                    .foregroundStyle(FT.dim)
                    .multilineTextAlignment(.center)
                    .padding(28)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.takes) { take in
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
                Button {
                    let ids = selected.isEmpty ? unsentIDs : Array(selected)
                    store.send(ids)
                    selected = []
                } label: {
                    VStack(spacing: 1) {
                        Text(selected.isEmpty ? "Add unsent to projects" : "Send \(selected.count) to BestTake")
                            .font(.system(size: 17, weight: .bold))
                        Text("Adds them to your BestTake projects")
                            .font(.system(size: 12, weight: .medium))
                            .opacity(0.75)
                    }
                    .foregroundStyle(FT.onPink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .background(RoundedRectangle(cornerRadius: 18).fill(FT.pink))
                }
                .buttonStyle(.plain)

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
                if !take.sent {
                    Button("Send") { store.send([take.id]) }.buttonStyle(PillButtonStyle(filled: false))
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
