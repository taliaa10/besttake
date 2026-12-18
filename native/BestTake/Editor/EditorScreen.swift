import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

enum ClipPick: String, Identifiable { case add, replace; var id: String { rawValue } }

enum EditorTab: String, CaseIterable, Identifiable {
    case details = "Details", text = "Text", copy = "Copy", sounds = "Sounds", captions = "Captions"
    case quick = "Quick", frame = "Frame", transcript = "Transcript"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .details: return "bag"
        case .text: return "textformat"
        case .copy: return "doc.on.doc"
        case .sounds: return "music.note"
        case .captions: return "captions.bubble"
        case .quick: return "bolt"
        case .frame: return "rectangle.portrait"
        case .transcript: return "text.alignleft"
        }
    }
}

/// The editor (artifact: #editor). Mac = CapCut-style desktop layout A; iPhone = the phone layout.
struct EditorScreen: View {
    @EnvironmentObject var library: Library
    @StateObject private var m: EditorModel
    let close: () -> Void
    let openNext: (UUID) -> Void

    init(project: BTProject, close: @escaping () -> Void, openNext: @escaping (UUID) -> Void) {
        _m = StateObject(wrappedValue: EditorModel(project: project))
        self.close = close
        self.openNext = openNext
    }

    var body: some View {
        Group {
            #if os(iOS)
            PhoneEditor(m: m, close: close, approveExit: approveExit)
            #else
            MacEditor(m: m, close: close, approveExit: approveExit)
            #endif
        }
        .btModal(isPresented: Binding(get: { m.exporting || m.exportedURL != nil || m.exportError != nil }, set: { if !$0 { m.exportedURL = nil; m.exportError = nil } }), dismissOnTap: false) {
            ExportSheet(m: m)
        }
        .onDisappear { m.player.pause() }
    }

    private func approveExit() {
        if !m.p.review.approved { guard m.approve() else { return } }
        if let next = m.nextReview {
            let left = library.projects.filter { $0.stage == .review }.count
            Toast.shared.show("Approved ✓ \(left <= 1 ? "Last one to review" : "\(left) left to review")")
            openNext(next.id)
        } else {
            Toast.shared.show("All approved ✓ Export the batch when you’re ready.")
            close()
        }
    }
}

// MARK: - Mac
#if os(macOS)

struct MacEditor: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    let close: () -> Void
    let approveExit: () -> Void
    @State private var tab: EditorTab = .details
    @State private var tiktokView = false
    @State private var previewZoom = 1.0
    @State private var tlZoom = 1.0
    @State private var showKeys = false
    @State private var picker: ClipPick?
    @State private var pickingImage = false
    @State private var saveClips = false
    @AppStorage("bt-hover") private var hoverPreview = true   // on by default, remembered (artifact: bt-hover)
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                rail
                ScrollViewReader { proxy in ScrollView { leftPanel.padding(16) }.environment(\.panelScroll, proxy) }
                    .frame(width: 300).background(BT.panel)
                    .overlay(alignment: .trailing) { Rectangle().fill(BT.border).frame(width: 1) }
                VStack(spacing: 10) {
                    PreviewStage(m: m, tiktokView: tiktokView, zoom: previewZoom).padding(.top, 8)
                    playerBar.padding(.bottom, 8)
                }
                .frame(maxWidth: .infinity)
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { m.selectNone() })
                ScrollView { rightPanel.padding(16) }
                    .frame(width: 300).background(BT.panel)
                    .overlay(alignment: .leading) { Rectangle().fill(BT.border).frame(width: 1) }
            }
            timeline
        }
        .background(BT.bg)
        .onAppear { keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in handleKey(e) ? nil : e } }
        .onDisappear { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }
        .btModal(isPresented: $showKeys) { KeysSheet(close: { showKeys = false }) }
        .btModal(isPresented: $saveClips, dismissOnTap: false) { SaveClipsSheet(m: m, close: { saveClips = false }) }
        .btModal(item: $picker) { k in
            ClipPickerSheet(title: k == .add ? "Add a clip" : "Replace the clip with…", close: { picker = nil }) { c in k == .add ? m.addClip(c) : m.replaceClip(c) }
                .environmentObject(library)
        }
        .fileImporter(isPresented: $pickingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
            if case .success(let urls) = r, let u = urls.first { m.addImage(u) }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: close) { Image(systemName: "chevron.left") }.buttonStyle(BTButtonStyle()).help("Back to projects")
            TextField("Project name", text: Binding(get: { m.p.name }, set: { m.p.name = $0; m.saveQuietly() }))
                .textFieldStyle(.plain).font(BT.font(14, .semibold))
                .padding(.horizontal, 8).frame(width: 230, height: 28)
                .background(RoundedRectangle(cornerRadius: 6).stroke(BT.border2))
            Rectangle().fill(BT.border).frame(width: 1, height: 48)
            Eyebrow("Cut")
            Text(btTime(m.p.sourceDuration)).font(.system(size: 13, design: .monospaced))
            Text("→").foregroundStyle(BT.muted)
            Text(btTime(m.p.cutDuration)).font(.system(size: 13, design: .monospaced)).foregroundStyle(BT.accent)
            BTCheck(label: "Overlap", isOn: Binding(get: { m.p.overlapAudio }, set: { v in m.edit { $0.overlapAudio = v } }))
                .help("Blend the sound a little across each cut")
            Button("Report") { report() }.buttonStyle(.plain).font(BT.font(13)).foregroundStyle(BT.accent).underline()
                .help("Something cut wrong? Save a report for Claude")
            Button { saveClips = true } label: {
                Label("Save to my clips", systemImage: "bookmark")
            }
            .buttonStyle(BTButtonStyle(small: true))
            .help("Save clips with your edits (no text) to your clip library: Shift/⌘-click clips on the timeline to pick which")
            Button { m.askRecut() } label: {
                Label(m.recutting ? "Re-cutting… \(Int(m.recutProgress * 100))%" : "Re-cut", systemImage: "arrow.clockwise")
            }
            .buttonStyle(BTButtonStyle(small: true)).disabled(m.recutting)
            .help("Cut the video again from the full original (⇧R)")
            Spacer()
            BTIconButton(systemName: "arrow.uturn.backward", help: "Undo (Cmd+Z)") { m.undo() }.disabled(!m.canUndo)
            BTIconButton(systemName: "arrow.uturn.forward", help: "Redo (Shift+Cmd+Z)") { m.redo() }.disabled(!m.canRedo)
            Button(approveExitTitle, action: approveExit).buttonStyle(BTButtonStyle(small: true)).help("Approve and go back to your videos (⌘↩)")
            Button { _ = m.approve() } label: { Label(m.p.review.approved ? "Approved" : "Approve", systemImage: "checkmark") }
                .buttonStyle(BTButtonStyle(small: true)).help("Product, caption and approve")
            Button { m.export() } label: { Label("Export", systemImage: "square.and.arrow.down") }
                .buttonStyle(BTButtonStyle(kind: .primary, small: true)).help("Export 9:16 MP4")
        }
        .padding(.leading, 76).padding(.trailing, 12)
        .frame(height: 48)
        .background(BT.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(BT.border).frame(height: 1) }
    }

    private var approveExitTitle: String {
        let n = library.projects.filter { $0.id != m.p.id && $0.stage == .review }.count
        return n > 0 ? "Approve & next (\(n))" : "Approve & exit"
    }

    private var rail: some View {
        VStack(spacing: 2) {
            ForEach(EditorTab.allCases) { t in
                Button { tab = t } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon).font(.system(size: 17))
                        Text(t.rawValue).font(BT.font(10, .medium))
                    }
                    .foregroundStyle(tab == t ? BT.accent : BT.muted)
                    .frame(width: 56, height: 52)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tab == t ? BT.surface2 : .clear))
                    .overlay(alignment: .topTrailing) {
                        if t == .details { Circle().fill(library.product(for: m.p) == nil ? BT.amber : BT.green).frame(width: 7, height: 7).padding(5) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
        .frame(width: 68)
        .background(BT.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(BT.border).frame(width: 1) }
    }

    @ViewBuilder private var leftPanel: some View {
        switch tab {
        case .details: DetailsPanel(m: m)
        case .text: TextPanel(m: m)
        case .copy: CopyPanel(m: m)
        case .sounds: SoundsPanel(m: m)
        case .captions: CaptionsPanel(m: m)
        case .quick: QuickPanel(m: m)
        case .frame: FramePanel(m: m)
        case .transcript: TranscriptPanel(m: m)
        }
    }

    @ViewBuilder private var rightPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(m.selectedText != nil ? "Text" : m.selectedImage != nil ? "Picture" : m.selectedSticker != nil ? "Sticker" : m.selectedSound != nil ? "Sound" : "Clip").font(BT.font(14, .bold))
                Text(m.selectedText != nil || m.selectedImage != nil || m.selectedSound != nil || m.selectedSticker != nil ? "" : (m.selectedSeg != nil ? "selected clip" : "clip under the playhead")).font(BT.font(12)).foregroundStyle(BT.muted)
            }
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(BT.border).frame(height: 1) }
            if m.selectedText != nil { TextInspector(m: m) }
            else if m.selectedImage != nil { ImageInspector(m: m) }
            else if m.selectedSticker != nil { StickerInspector(m: m) }
            else if m.selectedSound != nil { SoundInspector(m: m) }
            else { ClipInspector(m: m) }
        }
    }

    private var playerBar: some View {
        HStack(spacing: 14) {
            Button { m.togglePlay() } label: { Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 13)) }
                .buttonStyle(.plain).help("Play / pause (Space)")
            Text("\(btTime(m.time, tenths: true)) / \(btTime(m.total, tenths: true))").font(BT.font(12)).monospacedDigit().foregroundStyle(BT.muted)
            BTCheck(label: "Skip cuts", isOn: Binding(get: { m.skipCuts }, set: { m.setSkipCuts($0) })).help("Skip cuts on / off (X)")
            HStack(spacing: 4) {
                Button("−") { previewZoom = max(0.5, previewZoom - 0.25) }.buttonStyle(BTButtonStyle(small: true)).help("Zoom the player out (⇧−)")
                Text("\(Int(previewZoom * 100))%").font(BT.font(12)).frame(width: 46, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(BT.surface)).overlay(RoundedRectangle(cornerRadius: 6).stroke(BT.border2))
                    .onTapGesture { previewZoom = 1 }
                Button("+") { previewZoom = min(2, previewZoom + 0.25) }.buttonStyle(BTButtonStyle(small: true)).help("Zoom the player in (⇧+)")
            }
            Button { tiktokView.toggle() } label: { Label("TikTok view", systemImage: "iphone") }
                .buttonStyle(BTButtonStyle(kind: tiktokView ? .primary : .normal, small: true))
                .help("Preview how the post looks in the TikTok app (not exported)")
        }
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Eyebrow("Timeline")
                Text("\(btTime(m.time, tenths: true)) / \(btTime(m.total, tenths: true))").font(BT.font(13, .bold)).monospacedDigit().frame(minWidth: 112, alignment: .leading).padding(.horizontal, 6)
                BTIconButton(systemName: "scissors", help: "Split at playhead") { m.split() }
                BTIconButton(systemName: "trash", help: "Cut / restore clip (Delete)") { m.toggleCut() }
                BTIconButton(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Flip clip (mirror)") { m.flip() }
                BTIconButton(systemName: "textformat", help: "Add text") { m.addText() }
                BTIconButton(systemName: "photo", help: "Add image") { pickingImage = true }
                if m.p.kind == .textPost {
                    BTIconButton(systemName: "plus.rectangle.on.rectangle", help: "Add a clip from any section (Product demo, B-roll…)") { picker = .add }
                    BTIconButton(systemName: "rectangle.2.swap", help: "Replace the selected clip with one from any section") { picker = .replace }
                }
                StickerMenu(m: m, icon: true)
                Rectangle().fill(BT.border2).frame(width: 1, height: 18).padding(.horizontal, 4)
                BTIconButton(systemName: "eye", help: (hoverPreview ? "Hover preview: on" : "Hover preview: off") + " (O)", on: hoverPreview) { hoverPreview.toggle(); if !hoverPreview { m.peek(nil) } }
                Rectangle().fill(BT.border2).frame(width: 1, height: 18).padding(.horizontal, 4)
                BTIconButton(systemName: "arrow.uturn.backward", help: "Undo (Cmd+Z)") { m.undo() }
                BTIconButton(systemName: "arrow.uturn.forward", help: "Redo (Shift+Cmd+Z)") { m.redo() }
                BTIconButton(systemName: "plus.square.on.square", help: "Duplicate what's selected (⌘D)") { m.duplicateSelected() }
                BTIconButton(systemName: "arrow.clockwise", help: "Re-cut from the full video (⇧R)") { m.askRecut() }
                BTIconButton(systemName: "keyboard", help: "Keyboard shortcuts (?)") { showKeys = true }
                Spacer()
                Text("Zoom").font(BT.font(12)).foregroundStyle(BT.muted)
                BTRange(v: $tlZoom, range: 1...16).frame(width: 140)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            TimelineView(m: m, zoom: tlZoom, hoverPreview: hoverPreview, setZoom: { tlZoom = min(16, $0) })
        }
        .frame(height: 236)
        .background(BT.panel)
        .overlay(alignment: .top) { Rectangle().fill(BT.border).frame(height: 1) }
    }

    /// Keyboard shortcuts (artifact: SHORTCUTS). Ignored while you type in a field.
    private func handleKey(_ e: NSEvent) -> Bool {
        if let r = NSApp.keyWindow?.firstResponder, r is NSText || r is NSTextView { return false }
        if showKeys { return false }
        let k = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 49: m.togglePlay(); return true                                 // space
        case 123: m.stepFrame(-1, big: shift); return true                   // ←
        case 124: m.stepFrame(1, big: shift); return true                    // →
        case 126: m.jumpEdit(-1); return true                                // ↑
        case 125: m.jumpEdit(1); return true                                 // ↓
        case 51, 117:                                                        // delete
            if let id = m.selectedText { m.deleteText(id) } else if let id = m.selectedImage { m.deleteImage(id) }
            else if let id = m.selectedSticker { m.deleteSticker(id) } else if let id = m.selectedSound { m.deleteSound(id) } else { m.toggleCut() }
            return true
        case 36 where cmd: if shift { approveExit() } else { approveExit() }; return true
        default: break
        }
        if cmd {
            switch k {
            case "z": shift ? m.redo() : m.undo(); return true
            case "e": m.export(); return true
            case "d": m.duplicateSelected(); return true
            default: return false
            }
        }
        if shift, let n = Int(e.characters ?? "").flatMap({ $0 }) ?? ["!": 1, "@": 2, "#": 3, "$": 4, "%": 5, "^": 6, "&": 7, "*": 8][e.characters ?? ""] {
            let tabs: [EditorTab] = [.details, .text, .sounds, .captions, .quick, .frame, .transcript, .copy]
            if n >= 1 && n <= 8 { tab = tabs[n - 1]; return true }
        }
        switch k {
        case "h": m.seek(0)
        case "s": m.split()
        case "q": m.splitAndCut(left: true)
        case "w": m.splitAndCut(left: false)
        case "f": m.flip()
        case "m": m.toggleMute()
        case "[": m.speedStep(-1)
        case "]": m.speedStep(1)
        case "t": m.addText(); tab = .text
        case "i": pickingImage = true
        case "k": m.addSticker("arrow")
        case "c": if m.p.kind == .textPost { picker = shift ? .replace : .add } else { Toast.shared.show("Adding clips works on text posts") }
        case "p": m.quick(.punch, scale: 1.15)
        case "z": m.quick(.zoom, scale: 1.15)
        case "u": m.quick(.push, scale: 1.15)
        case "x": m.setSkipCuts(!m.skipCuts)
        case "v": tiktokView.toggle()
        case "o": hoverPreview.toggle()
        case "=", "+": if shift { previewZoom = min(2, previewZoom + 0.25) } else { tlZoom = min(16, tlZoom * 1.5) }
        case "-", "_": if shift { previewZoom = max(0.5, previewZoom - 0.25) } else { tlZoom = max(1, tlZoom / 1.5) }
        case ")": previewZoom = 1
        case "r" where shift: m.askRecut()
        case "?", "/": showKeys = true
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            let list = Library.starterSounds
            if let n = Int(k), n <= list.count { m.addSound(list[n - 1]) }
        default: return false
        }
        return true
    }

    private func report() {
        let url = Library.shared.folder(m.p).appendingPathComponent("report-\(Int(Date().timeIntervalSince1970)).json")
        if let data = try? JSONEncoder().encode(m.p) { try? data.write(to: url) }
        Toast.shared.show("Report saved in the project folder for Claude")
    }
}

struct KeysSheet: View {
    var close: () -> Void = {}
    static let rows: [(String, String, String)] = [
        ("Play and move", "Space", "Play / pause"), ("Play and move", "← / →", "Back / forward one frame (hold ⇧ for 1 second)"),
        ("Play and move", "↑ / ↓", "Previous / next edit point (cuts, text, stickers, sounds, effects)"), ("Play and move", "H", "Go to the start"),
        ("Edit", "S", "Split at the playhead"), ("Edit", "Q", "Split and delete everything to the left"), ("Edit", "W", "Split and delete everything to the right"),
        ("Edit", "Delete", "Cut / restore the clip, or delete what’s selected"), ("Edit", "F", "Flip (mirror) the clip"), ("Edit", "M", "Mute / unmute the clip"),
        ("Edit", "[ / ]", "Slower / faster (the clip under the playhead)"), ("Edit", "⌘Z / ⇧⌘Z", "Undo / redo"),
        ("Add", "T", "Add text"), ("Add", "I", "Add a picture"), ("Add", "K", "Add an animated sticker"), ("Add", "1–9", "Add that starter sound at the playhead"),
        ("Add", "C", "Add a clip from any section (text posts)"), ("Add", "⇧C", "Replace the selected clip with one from any section (text posts)"),
        ("Quick actions", "P", "Punch in (medium) on the clip"), ("Quick actions", "Z", "Quick zoom (medium) at the playhead"), ("Quick actions", "U", "Slow push (medium) on the clip"),
        ("Panels", "⇧1", "Details"), ("Panels", "⇧2", "Text"), ("Panels", "⇧3", "Sounds"), ("Panels", "⇧4", "Captions"), ("Panels", "⇧5", "Quick actions"),
        ("Panels", "⇧6", "Frame"), ("Panels", "⇧7", "Transcript"), ("Panels", "⇧8", "Copy vault (post text & CTAs)"),
        ("View", "X", "Skip cuts on / off"), ("View", "V", "TikTok view on / off"), ("View", "O", "Hover preview on / off"),
        ("View", "= / −", "Zoom the timeline in / out"), ("View", "⇧+ / ⇧−", "Zoom the player in / out"), ("View", "⇧0", "Player back to full view"),
        ("Post", "⌘↩", "Approve & next"), ("Post", "⇧⌘↩", "Approve & exit (back to your videos)"), ("Post", "⌘E", "Export"), ("Post", "⇧R", "Re-run the AI cut"),
        ("Help", "?", "Show these shortcuts"),
    ]
    var body: some View {
        BTModalCard(width: 520) {
            BTModalTitle("Keyboard shortcuts")
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(Self.rows.enumerated()), id: \.offset) { i, r in
                        if i == 0 || Self.rows[i - 1].0 != r.0 { Eyebrow(r.0).padding(.top, i == 0 ? 0 : 10) }
                        HStack(alignment: .firstTextBaseline) {
                            Text(r.1).font(BT.font(12, .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5).fill(BT.surface2)).frame(width: 92, alignment: .leading)
                            Text(r.2).font(BT.font(13))
                        }
                    }
                }
            }
            .frame(maxHeight: 520)
            BTModalActions { Button("Done") { close() }.buttonStyle(BTButtonStyle(kind: .primary)) }
        }
    }
}

#endif

// MARK: - iPhone
#if os(iOS)

/// Full-screen preview: the video at phone size, so you see it the way it'll look on TikTok.
/// Tap to play / pause. TikTok view puts TikTok's buttons on top. Nothing here is exported.
struct FullScreenPlayer: View {
    @ObservedObject var m: EditorModel
    @Binding var tiktokView: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var chrome = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PreviewStage(m: m, tiktokView: tiktokView, fullScreen: true)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { m.togglePlay(); withAnimation { chrome = !m.playing } }
            if chrome || !m.playing {
                VStack {
                    HStack {
                        Button { m.player.pause(); dismiss() } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 16, weight: .semibold))
                                .frame(width: 40, height: 40).background(Circle().fill(Color.black.opacity(0.45)))
                        }
                        .accessibilityLabel("Exit full screen")
                        Spacer()
                        Button { tiktokView.toggle() } label: {
                            Label("TikTok view", systemImage: "iphone").font(BT.font(13, .semibold))
                                .padding(.horizontal, 12).frame(height: 34)
                                .background(Capsule().fill(tiktokView ? BT.accent : Color.black.opacity(0.45)))
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 8)
                    Spacer()
                    if !m.playing {
                        Image(systemName: "play.fill").font(.system(size: 34)).frame(width: 76, height: 76)
                            .background(Circle().fill(Color.black.opacity(0.45))).allowsHitTesting(false)
                    }
                    Spacer()
                    // scrub bar
                    VStack(spacing: 4) {
                        BTRange(v: Binding(get: { m.time }, set: { m.seek($0) }), range: 0...max(0.1, m.total))
                        HStack { Text(btTime(m.time)); Spacer(); Text(btTime(m.total)) }.font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(.horizontal, 20).padding(.bottom, 14)
                }
                .foregroundStyle(.white)
                .transition(.opacity)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { if !m.playing { m.togglePlay(); chrome = false } }
        .onDisappear { m.player.pause() }
    }
}

struct EditID: Identifiable { let id: UUID }

enum PhoneSheet: String, Identifiable {
    case details, speed, text, sounds, captions, quick, frame, transcript, image, copy
    var id: String { rawValue }
}

struct PhoneEditor: View {
    @ObservedObject var m: EditorModel
    @EnvironmentObject var library: Library
    let close: () -> Void
    let approveExit: () -> Void
    @State private var sheet: PhoneSheet?
    @State private var tiktokView = false
    @State private var picker: ClipPick?
    @State private var pickingImage = false
    @State private var saveClips = false
    @State private var fullScreen = false
    @State private var phoneZoom = 1.0
    @State private var editingText: UUID?

    var body: some View {
        VStack(spacing: 0) {
            // .mobbar
            ZStack {
                Text(m.p.name).font(BT.font(15, .semibold)).lineLimit(1).padding(.horizontal, 140)
                HStack(spacing: 8) {
                    Button { m.player.pause(); m.saveQuietly(); close() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                        .buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel("Back to projects")
                    Spacer()
                    Button { m.export() } label: { Text("Export").font(BT.font(15, .semibold)).padding(.horizontal, 8).frame(height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(BT.accent)
                    Button(m.p.review.approved ? "Approved" : "Approve") { if m.approve() { approveExit() } }.buttonStyle(BTButtonStyle(kind: .primary, small: true))
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(BT.bg)
            .overlay(alignment: .bottom) { Rectangle().fill(BT.border).frame(height: 1) }
            .zIndex(2)   // always on top: the video can't swallow taps meant for Back / Export / Approve

            PreviewStage(m: m, tiktokView: tiktokView).padding(.vertical, 8).clipped().contentShape(Rectangle())

            // control row (Cut AI): expand · TikTok view — play — undo · redo · Details
            HStack(spacing: 0) {
                mic("arrow.up.left.and.arrow.down.right", "Play full screen") { m.selectNone(); fullScreen = true }
                mic("iphone", "TikTok view", on: tiktokView) { tiktokView.toggle() }
                Spacer(minLength: 8)
                Button { m.togglePlay() } label: { Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 28)).frame(width: 72, height: 56).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel(m.playing ? "Pause" : "Play")
                Spacer(minLength: 8)
                mic("arrow.uturn.backward", "Undo") { m.undo() }
                mic("arrow.uturn.forward", "Redo") { m.redo() }
                Button { sheet = .details } label: {
                    HStack(spacing: 5) {
                        Circle().fill(library.product(for: m.p) == nil ? BT.amber : Color(hex: 0x7FE0B5)).frame(width: 7, height: 7)
                        Text("Details").font(BT.font(12, .semibold)).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 11).frame(height: 30)
                    .background(Capsule().fill(Color(hex: 0x1B1B21))).overlay(Capsule().stroke(Color(hex: 0x34343F)))
                    .foregroundStyle(Color(hex: 0xEDEDF2))
                    .fixedSize()
                }
                .buttonStyle(.plain).accessibilityLabel("Post details")
                .padding(.leading, 4)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)

            TimelineView(m: m, zoom: phoneZoom, compact: true, setZoom: { phoneZoom = $0 })
                .frame(height: 196)
                .background(BT.panel)
                .overlay(alignment: .top) { Rectangle().fill(BT.border).frame(height: 1) }

            tools
        }
        .background(BT.bg.contentShape(Rectangle()).onTapGesture { m.selectNone() })
        .sheet(isPresented: $saveClips) { SaveClipsSheet(m: m, close: { saveClips = false }).presentationDetents([.large]) }
        .sheet(item: $sheet) { s in
            VStack(spacing: 0) {
                // iPhone sheet header like Contacts: title in the middle, a round glass ✓ on the right
                ZStack {
                    Text(title(s)).font(BT.font(17, .semibold))
                    HStack {
                        Spacer()
                        Button { sheet = nil } label: {
                            Image(systemName: "checkmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(BT.text)
                                .frame(width: 44, height: 44).btGlassCircle()
                        }
                        .buttonStyle(.plain).accessibilityLabel("Done")
                    }
                }
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 8)
                ScrollViewReader { proxy in ScrollView { sheetContent(s).padding(.horizontal, 18).padding(.bottom, 34) }.environment(\.panelScroll, proxy) }
            }
            .foregroundStyle(BT.text)
            .environmentObject(library)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            // no custom color: iOS 26's own Liquid Glass sheet, like Contacts
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))   // the video stays usable above it
            .presentationCornerRadius(22)
            .btScheme()
        }
        .fullScreenCover(item: Binding(get: { editingText.map { EditID(id: $0) } }, set: { editingText = $0?.id })) { e in
            PhoneTextEditor(m: m, id: e.id) { editingText = nil }
        }
        .btModal(item: $picker) { k in
            ClipPickerSheet(title: k == .add ? "Add a clip" : "Replace the clip with…", close: { picker = nil }) { c in k == .add ? m.addClip(c) : m.replaceClip(c) }
                .environmentObject(library)
        }
        .fileImporter(isPresented: $pickingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
            if case .success(let urls) = r, let u = urls.first { m.addImage(u); sheet = .image }
        }
        .fullScreenCover(isPresented: $fullScreen) { FullScreenPlayer(m: m, tiktokView: $tiktokView) }
        .onChange(of: m.selectedSound) { if m.selectedSound != nil { sheet = .sounds } }
        .onChange(of: m.selectedText) { if let id = m.selectedText, sheet == nil, editingText == nil { editingText = id } }
        .onChange(of: m.selectedSticker) { if m.selectedSticker != nil && sheet == nil { sheet = .text } }
    }

    private func mic(_ name: String, _ label: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 20)).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(on ? BT.accent : Color(hex: 0xEDEDF2)).accessibilityLabel(label)
    }

    private func title(_ s: PhoneSheet) -> String {
        switch s {
        case .details: return "Post details"
        case .speed: return "Speed"
        case .text: return "Stickers & pictures"
        case .image: return "Picture"
        case .sounds: return "Sounds"
        case .captions: return "Captions"
        case .quick: return "Quick actions"
        case .frame: return "Frame"
        case .transcript: return "Transcript"
        case .copy: return "Copy vault"
        }
    }

    /// .mobtools: one scrollable row of tools (mobile.js), with the artifact's separators.
    private var tools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                tool("Split", "scissors") { m.split() }
                tool("Cut", "trash") { m.toggleCut() }
                tool("Flip", "arrow.left.and.right.righttriangle.left.righttriangle.right") { m.flip() }
                tool(m.p.review.muteAll ? "Unmute" : "Mute", m.p.review.muteAll ? "speaker.slash" : "speaker.wave.1") { m.edit { $0.review.muteAll.toggle() } }
                tool("Speed", "gauge.with.dots.needle.33percent", on: sheet == .speed) { sheet = .speed }
                sep
                tool("Add text", "textformat") { m.addText(); editingText = m.selectedText }
                tool("Edit text", "pencil.line") {
                    let id = m.selectedText ?? m.p.texts.first { m.time >= $0.start && m.time <= $0.end }?.id ?? m.p.texts.first?.id
                    if let id { editingText = id } else { Toast.shared.show("No text yet. Tap Add text") }
                }
                tool("Image", "photo") { pickingImage = true }
                tool("Sticker", "star") { sheet = .text }
                tool("Sounds", "music.note", on: sheet == .sounds) { sheet = .sounds }
                tool("Captions", "captions.bubble", on: sheet == .captions) { sheet = .captions }
                sep
                tool("Quick", "bolt", on: sheet == .quick) { sheet = .quick }
                tool("Frame", "rectangle.portrait", on: sheet == .frame) { sheet = .frame }
                tool("Transcript", "text.alignleft", on: sheet == .transcript) { sheet = .transcript }
                tool("Re-cut", "arrow.clockwise") { m.askRecut() }
                tool("Duplicate", "plus.square.on.square") { m.duplicateSelected() }
                tool("Save clips", "bookmark") { saveClips = true }
                if m.p.kind == .textPost {
                    tool("Add clip", "plus.rectangle.on.rectangle") { picker = .add }
                    tool("Replace", "rectangle.2.swap") { picker = .replace }
                }
                tool("Copy", "doc.on.doc", on: sheet == .copy) { sheet = .copy }
                tool("Details", "bag", on: sheet == .details) { sheet = .details }
            }
            .padding(.horizontal, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8).padding(.bottom, 20)
        .background(Color(hex: 0x0F0F12))
        .overlay(alignment: .top) { Rectangle().fill(BT.border).frame(height: 1) }
    }

    private var sep: some View { Rectangle().fill(Color(hex: 0x2A2A33)).frame(width: 1).padding(.horizontal, 4).padding(.top, 10).padding(.bottom, 18) }

    private func tool(_ label: String, _ icon: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19)).frame(height: 22)
                Text(label).font(BT.font(10.5)).lineLimit(1)
            }
            .foregroundStyle(on ? BT.accent : Color(hex: 0xD6D6DE))
            .frame(width: 58).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func sheetContent(_ s: PhoneSheet) -> some View {
        switch s {
        case .details: DetailsPanel(m: m)
        case .speed: ClipInspector(m: m)
        case .text: TextPanel(m: m, showInspector: true)
        case .frame: FramePanel(m: m)
        case .image: ImageInspector(m: m)
        case .sounds: SoundsPanel(m: m)
        case .captions: CaptionsPanel(m: m)
        case .quick: QuickPanel(m: m)
        case .transcript: TranscriptPanel(m: m)
        case .copy: CopyPanel(m: m)
        }
    }
}

#endif

// MARK: - Export

struct ExportSheet: View {
    @ObservedObject var m: EditorModel
    @Environment(\.openURL) private var openURL
    @State private var inspect: [String]?
    @State private var sizeLine = ""

    var body: some View {
        BTModalCard {
            BTModalTitle(title)
            Text(label).font(BT.font(14)).foregroundStyle(BT.muted).fixedSize(horizontal: false, vertical: true)
            BTBar(value: m.exportedURL != nil ? 1 : m.exportProgress)
            if let inspect {
                VStack(alignment: .leading, spacing: 4) { ForEach(inspect, id: \.self) { Text($0).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Color(hex: 0xC9C9D3)) } }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x0D0D10)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(BT.border))
            }
            if let url = m.exportedURL {
                // .ex-actions
                HStack(spacing: 8) {
                    #if os(macOS)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(BTButtonStyle(kind: .primary))
                    #else
                    ShareLink(item: url) { Text("Save MP4") }.buttonStyle(BTButtonStyle(kind: .primary))
                    #endif
                    Button("Quality inspector") { if inspect == nil { Task { inspect = await QualityInspector.lines(url) } } else { inspect = nil } }.buttonStyle(BTButtonStyle())
                    Button("Done") { m.exportedURL = nil; inspect = nil }.buttonStyle(BTButtonStyle())
                }
            } else if m.exportError != nil {
                BTModalActions { Button("Close") { m.exportError = nil }.buttonStyle(BTButtonStyle()) }
            } else {
                BTModalActions { Button("Cancel") { m.cancelExport() }.buttonStyle(BTButtonStyle()) }
            }
        }
        .task(id: m.exportedURL) {
            guard let url = m.exportedURL else { sizeLine = ""; return }
            let lines = await QualityInspector.lines(url)
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            let video = lines.first { $0.hasPrefix("Video") }?.replacingOccurrences(of: "Video     ", with: "") ?? ""
            let parts = video.components(separatedBy: " · ")
            sizeLine = ([url.lastPathComponent] + parts.dropFirst().prefix(2).map { $0.replacingOccurrences(of: " × ", with: "×").replacingOccurrences(of: ".00 fps", with: " fps") } + [String(format: "%.1f MB", Double(bytes) / 1_000_000)]).joined(separator: " · ")
        }
    }

    private var title: String {
        if m.exportError != nil { return "Export failed" }
        guard let url = m.exportedURL else { return "Exporting" }
        let brandDir = url.deletingLastPathComponent().deletingLastPathComponent()
        return "Saved to \(brandDir.lastPathComponent) › Approved"
    }

    private var label: String {
        if let e = m.exportError { return e }
        if m.exportedURL != nil { return sizeLine.isEmpty ? "Saved." : sizeLine }
        return m.exportLabel
    }
}

/// Quality inspector (artifact: Inspector): what's actually in the exported file.
enum QualityInspector {
    static func lines(_ url: URL) async -> [String] {
        let a = AVURLAsset(url: url)
        var out: [String] = []
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let dur = (try? await a.load(.duration)).map(CMTimeGetSeconds) ?? 0
        out.append(String(format: "File      %.1f MB · %.1fs", Double(bytes) / 1_048_576, dur))
        if let v = try? await a.loadTracks(withMediaType: .video).first {
            let size = (try? await v.load(.naturalSize)) ?? .zero
            let fps = (try? await v.load(.nominalFrameRate)) ?? 0
            let rate = (try? await v.load(.estimatedDataRate)) ?? 0
            let fmt = (try? await v.load(.formatDescriptions))?.first.map { CMFormatDescriptionGetMediaSubType($0) }
            let codec = fmt.map { t in String(bytes: [UInt8(t >> 24 & 255), UInt8(t >> 16 & 255), UInt8(t >> 8 & 255), UInt8(t & 255)], encoding: .ascii) ?? "?" } ?? "?"
            out.append(String(format: "Video     %@ · %d × %d · %.2f fps · %.1f Mbps", codec, Int(size.width), Int(size.height), fps, Double(rate) / 1_000_000))
        }
        if let au = try? await a.loadTracks(withMediaType: .audio).first {
            let rate = (try? await au.load(.estimatedDataRate)) ?? 0
            out.append(String(format: "Audio     AAC · %d kbps", Int(rate / 1000)))
        } else { out.append("Audio     none") }
        out.append(size9x16(out) ? "Shape     9:16 ✓ (TikTok full screen)" : "Shape     not 9:16")
        return out
    }
    private static func size9x16(_ l: [String]) -> Bool { l.contains { $0.contains("1080 × 1920") || $0.contains("2160 × 3840") || $0.contains("720 × 1280") } }
}
