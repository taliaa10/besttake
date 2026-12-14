import SwiftUI
import UniformTypeIdentifiers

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
        .sheet(isPresented: Binding(get: { m.exporting || m.exportedURL != nil }, set: { if !$0 { m.exportedURL = nil } })) {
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

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                rail
                ScrollView { leftPanel.padding(16) }
                    .frame(width: 300).background(BT.panel)
                    .overlay(alignment: .trailing) { Rectangle().fill(BT.border).frame(width: 1) }
                VStack(spacing: 10) {
                    PreviewStage(m: m, tiktokView: tiktokView, zoom: previewZoom).padding(.top, 8)
                    playerBar.padding(.bottom, 8)
                }
                .frame(maxWidth: .infinity)
                ScrollView { rightPanel.padding(16) }
                    .frame(width: 300).background(BT.panel)
                    .overlay(alignment: .leading) { Rectangle().fill(BT.border).frame(width: 1) }
            }
            timeline
        }
        .background(BT.bg)
        .background(shortcuts)
        .sheet(isPresented: $showKeys) { KeysSheet() }
        .sheet(item: $picker) { k in
            ClipPickerSheet(title: k == .add ? "Add a clip" : "Replace the clip with…") { c in k == .add ? m.addClip(c) : m.replaceClip(c) }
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
            Toggle("Overlap", isOn: Binding(get: { m.p.overlapAudio }, set: { v in m.edit { $0.overlapAudio = v } }))
                .toggleStyle(.checkbox).font(BT.font(13)).help("Blend the sound a little across each cut")
            Button("Report") { report() }.buttonStyle(.plain).font(BT.font(13)).foregroundStyle(BT.accent).underline()
                .help("Something cut wrong? Save a report for Claude")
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
                Text(m.selectedText != nil ? "Text" : m.selectedImage != nil ? "Picture" : m.selectedSound != nil ? "Sound" : "Clip").font(BT.font(14, .bold))
                Text(m.selectedText != nil || m.selectedImage != nil || m.selectedSound != nil ? "" : (m.selectedSeg != nil ? "selected clip" : "clip under the playhead")).font(BT.font(12)).foregroundStyle(BT.muted)
            }
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(BT.border).frame(height: 1) }
            if m.selectedText != nil { TextInspector(m: m) }
            else if m.selectedImage != nil { ImageInspector(m: m) }
            else if m.selectedSound != nil { SoundInspector(m: m) }
            else { ClipInspector(m: m) }
        }
    }

    private var playerBar: some View {
        HStack(spacing: 14) {
            Button { m.togglePlay() } label: { Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 14)) }
                .buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
            Text("\(btTime(m.time, tenths: true)) / \(btTime(m.total, tenths: true))").font(.system(size: 12, design: .monospaced)).foregroundStyle(BT.muted)
            Toggle("Skip cuts", isOn: Binding(get: { m.skipCuts }, set: { m.setSkipCuts($0) })).toggleStyle(.checkbox).font(BT.font(13))
            HStack(spacing: 4) {
                Button("−") { previewZoom = max(0.5, previewZoom - 0.25) }.buttonStyle(BTButtonStyle(small: true))
                Text("\(Int(previewZoom * 100))%").font(BT.font(12)).frame(width: 46, height: 28).background(RoundedRectangle(cornerRadius: 6).stroke(BT.border2))
                Button("+") { previewZoom = min(2, previewZoom + 0.25) }.buttonStyle(BTButtonStyle(small: true))
            }
            Button { tiktokView.toggle() } label: { Label("TikTok view", systemImage: "iphone") }
                .buttonStyle(BTButtonStyle(kind: tiktokView ? .primary : .normal, small: true))
        }
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Eyebrow("Timeline")
                Text("\(btTime(m.time, tenths: true)) / \(btTime(m.total, tenths: true))").font(BT.font(13, .bold)).frame(minWidth: 112, alignment: .leading).padding(.horizontal, 6)
                BTIconButton(systemName: "scissors", help: "Split at playhead") { m.split() }
                BTIconButton(systemName: "trash", help: "Cut / restore clip (Delete)") { m.toggleCut() }
                BTIconButton(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Flip clip (mirror)") { m.flip() }
                BTIconButton(systemName: "textformat", help: "Add text") { m.addText() }
                BTIconButton(systemName: "photo.badge.plus", help: "Add a clip from any section (Product demo, B-roll…)") { picker = .add }
                BTIconButton(systemName: "rectangle.2.swap", help: "Replace the selected clip with one from any section") { picker = .replace }
                BTIconButton(systemName: "star", help: "Add a picture or sticker") { pickingImage = true }
                Rectangle().fill(BT.border2).frame(width: 1, height: 18).padding(.horizontal, 4)
                BTIconButton(systemName: "eye", help: "TikTok view", on: tiktokView) { tiktokView.toggle() }
                Rectangle().fill(BT.border2).frame(width: 1, height: 18).padding(.horizontal, 4)
                BTIconButton(systemName: "arrow.uturn.backward", help: "Undo (Cmd+Z)") { m.undo() }
                BTIconButton(systemName: "arrow.uturn.forward", help: "Redo (Shift+Cmd+Z)") { m.redo() }
                BTIconButton(systemName: "arrow.clockwise", help: "Re-run AI cut") { m.recut() }
                BTIconButton(systemName: "keyboard", help: "Keyboard shortcuts") { showKeys = true }
                Spacer()
                Text("Zoom").font(BT.font(12)).foregroundStyle(BT.muted)
                Slider(value: $tlZoom, in: 1...16).tint(BT.accent).frame(width: 140)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            TimelineView(m: m, zoom: tlZoom)
        }
        .frame(height: 236)
        .background(BT.panel)
        .overlay(alignment: .top) { Rectangle().fill(BT.border).frame(height: 1) }
    }

    /// Keyboard shortcuts (artifact: app.js shortcut list).
    private var shortcuts: some View {
        Group {
            Button("") { m.undo() }.keyboardShortcut("z", modifiers: .command)
            Button("") { m.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            Button("") { m.split() }.keyboardShortcut("s", modifiers: [])
            Button("") { m.toggleCut() }.keyboardShortcut(.delete, modifiers: [])
            Button("") { approveExit() }.keyboardShortcut(.return, modifiers: .command)
        }
        .opacity(0).frame(width: 0, height: 0)
    }

    private func report() {
        let url = Library.shared.folder(m.p).appendingPathComponent("report-\(Int(Date().timeIntervalSince1970)).json")
        if let data = try? JSONEncoder().encode(m.p) { try? data.write(to: url) }
        Toast.shared.show("Report saved in the project folder for Claude")
    }
}

struct KeysSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let rows = [("Space", "Play / pause"), ("S", "Split at the playhead"), ("Delete", "Cut / restore clip"),
                        ("⌘Z", "Undo"), ("⇧⌘Z", "Redo"), ("⌘↩", "Approve & exit")]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keyboard shortcuts").font(BT.font(16, .bold))
            ForEach(rows, id: \.0) { k, v in
                HStack { Text(k).font(.system(size: 13, design: .monospaced)).frame(width: 70, alignment: .leading); Text(v).font(BT.font(13)) }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(BTButtonStyle(kind: .primary)) }
        }
        .padding(20).frame(width: 340).background(BT.panel).foregroundStyle(BT.text)
    }
}

#endif

// MARK: - iPhone
#if os(iOS)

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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: close) { Image(systemName: "chevron.left") }.buttonStyle(BTButtonStyle()).accessibilityLabel("Back to projects")
                Text(m.p.name).font(BT.font(14, .semibold)).lineLimit(1)
                Spacer()
                Button("Export") { m.export() }.buttonStyle(BTButtonStyle(small: true))
                Button(m.p.review.approved ? "Approved" : "Approve") { if m.approve() { approveExit() } }.buttonStyle(BTButtonStyle(kind: .primary, small: true))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(BT.border).frame(height: 1) }

            PreviewStage(m: m, tiktokView: tiktokView).padding(.vertical, 8)

            HStack(spacing: 0) {
                Text("\(btTime(m.time)) / \(btTime(m.total))").font(.system(size: 13, design: .monospaced)).frame(width: 112, alignment: .leading)
                Spacer()
                icon(m.playing ? "pause.fill" : "play.fill", "Play") { m.togglePlay() }
                Spacer()
                icon("arrow.uturn.backward", "Undo") { m.undo() }
                icon("arrow.uturn.forward", "Redo") { m.redo() }
                icon("iphone", "TikTok view") { tiktokView.toggle() }.foregroundStyle(tiktokView ? BT.accent : BT.text)
                Button { sheet = .details } label: {
                    HStack(spacing: 5) {
                        Circle().fill(library.product(for: m.p) == nil ? BT.amber : BT.green).frame(width: 7, height: 7)
                        Text("Details").font(BT.font(13, .medium))
                    }
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(BT.surface)).overlay(Capsule().stroke(BT.border2))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)

            TimelineView(m: m, compact: true)
                .frame(height: 170)
                .background(BT.panel)
                .overlay(alignment: .top) { Rectangle().fill(BT.border).frame(height: 1) }

            tools
        }
        .background(BT.bg)
        .sheet(item: $picker) { k in
            ClipPickerSheet(title: k == .add ? "Add a clip" : "Replace the clip with…") { c in k == .add ? m.addClip(c) : m.replaceClip(c) }
                .environmentObject(library)
        }
        .fileImporter(isPresented: $pickingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
            if case .success(let urls) = r, let u = urls.first { m.addImage(u); sheet = .image }
        }
        .onChange(of: m.selectedSound) { if m.selectedSound != nil { sheet = .sounds } }
        .sheet(item: $sheet) { s in
            ScrollView { sheetContent(s).padding(18) }
                .background(BT.panel)
                .foregroundStyle(BT.text)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(BT.panel)
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 19)).frame(width: 40, height: 40) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    /// The scrolling row of tools along the bottom (mobile.js).
    private var tools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                tool("Split", "scissors") { m.split() }
                tool("Cut", "trash") { m.toggleCut() }
                tool("Flip", "arrow.left.and.right.righttriangle.left.righttriangle.right") { m.flip() }
                tool(m.target?.muted == true ? "Unmute" : "Mute", "speaker.wave.1") { m.toggleMute() }
                tool("Speed", "gauge.with.dots.needle.33percent") { sheet = .speed }
                Rectangle().fill(BT.border2).frame(width: 1, height: 36).padding(.horizontal, 4)
                tool("Add text", "textformat") { m.addText(); sheet = .text }
                tool("Edit text", "pencil") { if m.selectedText == nil { m.selectedText = m.p.texts.first?.id }; sheet = .text }
                tool("Image", "photo") { pickingImage = true }
                tool("Sounds", "music.note") { sheet = .sounds }
                tool("Captions", "captions.bubble") { sheet = .captions }
                tool("Quick", "bolt") { sheet = .quick }
                tool("Frame", "rectangle.portrait") { sheet = .frame }
                tool("Transcript", "text.alignleft") { sheet = .transcript }
                tool("Add clip", "photo.badge.plus") { picker = .add }
                tool("Replace", "rectangle.2.swap") { picker = .replace }
                tool("Re-cut", "arrow.clockwise") { m.recut() }
                tool("Copy", "doc.on.doc") { sheet = .copy }
                tool("Details", "bag") { sheet = .details }
            }
            .padding(.horizontal, 4)
        }
        .padding(.top, 8).padding(.bottom, 6)
        .background(BT.panel)
        .overlay(alignment: .top) { Rectangle().fill(BT.border).frame(height: 1) }
    }

    private func tool(_ label: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20))
                Text(label).font(BT.font(13))
            }
            .frame(width: 66).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func sheetContent(_ s: PhoneSheet) -> some View {
        switch s {
        case .details: DetailsPanel(m: m)
        case .speed: ClipInspector(m: m)
        case .text: TextPanel(m: m)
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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(m.exportedURL == nil ? "Exporting" : "Exported").font(BT.font(18, .bold))
            if let url = m.exportedURL {
                Text("Saved to \(url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent) › \(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent) › Approved")
                    .font(BT.font(13)).foregroundStyle(BT.muted)
                HStack {
                    #if os(macOS)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(BTButtonStyle())
                    #else
                    ShareLink(item: url) { Text("Save MP4") }.buttonStyle(BTButtonStyle(kind: .primary))
                    #endif
                    Button("Open TikTok drafts") { openURL(URL(string: "https://www.tiktok.com/tiktokstudio/content?tab=draft")!) }.buttonStyle(BTButtonStyle())
                    Spacer()
                    Button("Done") { m.exportedURL = nil; dismiss() }.buttonStyle(BTButtonStyle())
                }
            } else {
                Text("Making your 9:16 MP4…").font(BT.font(13)).foregroundStyle(BT.muted)
                ProgressView(value: m.exportProgress).tint(BT.accent)
            }
        }
        .padding(22)
        .frame(minWidth: isPhone ? nil : 420)
        .background(BT.panel)
        .foregroundStyle(BT.text)
        .presentationDetents([.medium])
        .interactiveDismissDisabled(m.exporting)
    }
}
