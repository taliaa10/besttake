#if os(iOS)
import SwiftUI

enum CameraPanel: String, Identifiable {
    case scripts, settings, takes
    var id: String { rawValue }
}

struct CameraView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var cam = CameraController()
    @StateObject private var prompter = PrompterModel()
    var close: () -> Void

    @State private var panel: CameraPanel?
    @State private var showRetouch = false
    @State private var retouchKey: RetouchKey = .smooth
    @State private var beforeHeld = false
    @State private var focusPoint: CGPoint?
    @State private var focusToken = 0
    @State private var editingLabel = false
    @State private var labelDraft = ""
    @StateObject private var ring = RingLightModel()
    @State private var ringPanel = false
    @AppStorage("cameraPhotoMode") private var photoMode = false
    @State private var flash = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // TikTok-style: the exact 9:16 frame, full width, rounded corners,
            // black bar above it (status bar) and below it.
            GeometryReader { geo in
                let width = geo.size.width
                let height = min(geo.size.height, width * 16 / 9)
                ZStack {
                    Color.black
                    CameraPreview(renderer: cam.engine.preview)
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { location in
                            tapToFocus(location, in: CGSize(width: width, height: height))
                        }
                    if let p = focusPoint {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.yellow, lineWidth: 1.5)
                            .frame(width: 72, height: 72)
                            .position(p)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .ignoresSafeArea(edges: .bottom)

            RingLightOverlay(ring: ring)   // lights your face; only on screen, never in the video
            if flash { Color.white.ignoresSafeArea().allowsHitTesting(false).transition(.opacity) }

            controls
        }
        .allowsHitTesting(!cam.isFinishing && cam.reviewTake == nil)
        .accessibilityHidden(cam.isFinishing || cam.reviewTake != nil)
        .overlay {
            if cam.isFinishing {
                ProgressView("Preparing take…")
                    .tint(FT.pink)
                    .foregroundStyle(FT.ink)
                    .padding(20)
                    .ftCard()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.opacity(0.5).ignoresSafeArea())
            } else if let take = cam.reviewTake {
                ReviewTakeView(take: take) {
                    cam.reviewTake = nil
                    if scenePhase == .active { cam.start(front: store.settings.useFrontCamera) }
                }
            }
        }
        .background(Color.black)
        .bannerOverlay()
        .onAppear(perform: appear)
        .onDisappear(perform: disappear)
        .onChange(of: store.activeRetouch) { pushRetouch() }
        .onChange(of: store.preset) { pushRetouch() }
        .onChange(of: beforeHeld) { pushRetouch() }
        .onChange(of: store.settings.mirrorSaved) { cam.engine.setMirrorSaved(store.settings.mirrorSaved) }
        .onChange(of: store.settings.prompterSpeed) { prompter.speed = store.settings.prompterSpeed }
        .onChange(of: store.settings.prompterFontSize) { prompter.fontSize = store.settings.prompterFontSize }
        .onChange(of: cam.reviewTake != nil) {
            if cam.reviewTake != nil { cam.engine.stop() }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background && cam.isRecording {
                cam.stop(store: store, prompter: prompter)
            }
            ring.applyScreen(active: scenePhase == .active)
        }
        .onChange(of: ring.on) { ring.applyScreen(active: true) }
        .onChange(of: cam.isRecording) { if cam.isRecording { withAnimation { ringPanel = false } } }
        .sheet(item: $panel) { which in panelView(which) }
        .alert("Take name", isPresented: $editingLabel) {
            TextField("take", text: $labelDraft)
            Button("Save") {
                let trimmed = labelDraft.trimmingCharacters(in: .whitespaces)
                store.takeLabel = trimmed.isEmpty ? "take" : trimmed
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Used in the file name: BestTake_date_time_\(TakeNaming.clean(labelDraft)).mp4")
        }
    }

    // MARK: Overlay controls (positions and sizes match the web app)

    private var controls: some View {
        GeometryReader { geo in
            let prompterHeight = geo.size.height * 0.30
            ZStack(alignment: .top) {
                if showRetouch {
                    RetouchPanel(selectedKey: $retouchKey, beforeHeld: $beforeHeld) {
                        withAnimation(.easeOut(duration: 0.2)) { showRetouch = false }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    if store.settings.showPrompter {
                        PrompterCard(prompter: prompter, script: store.currentScript, height: prompterHeight)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                    }

                    let railTop = (store.settings.showPrompter ? prompterHeight + 8 : 0) + 18
                    HStack(alignment: .top) {
                        cameraInfo
                        Spacer(minLength: 8)
                        rail
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 8)
                    .padding(.top, railTop)

                    VStack(spacing: 10) {
                        Spacer()
                        if ringPanel && !cam.isRecording {
                            RingLightPanel(ring: ring) { withAnimation(.easeOut(duration: 0.2)) { ringPanel = false } }
                                .padding(.horizontal, 14)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        bottomBar
                    }
                }

                if let n = cam.countdown {
                    Text("\(n)")
                        .font(.system(size: 140, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 15, y: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder private var cameraInfo: some View {
        if store.settings.showCameraInfo && !cam.isRecording && !cam.stats.isEmpty {
            Text(cam.stats)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.5)))
        }
    }

    private var rail: some View {
        VStack(spacing: 4) {
            RailButton(icon: "house", label: "Home") {
                if !cam.isRecording { close() }
            }
            RailButton(icon: "sparkles", label: "Retouch", active: store.preset != .off) {
                withAnimation(.easeOut(duration: 0.22)) { showRetouch = true }
            }
            // tap: ring light on + its sliders; tap again while it's on: sliders hide / show
            RailButton(icon: ring.on ? "circle.circle.fill" : "circle.circle", label: "Ring light", active: ring.on) {
                withAnimation(.easeOut(duration: 0.2)) {
                    if !ring.on { ring.on = true; ringPanel = true } else { ringPanel.toggle() }
                }
            }
            RailButton(icon: "text.alignleft", label: "Scripts") { panel = .scripts }
            RailButton(icon: store.settings.showPrompter ? "eye" : "eye.slash",
                       label: "Prompter",
                       active: store.settings.showPrompter) {
                store.settings.showPrompter.toggle()
                if !store.settings.showPrompter { prompter.pause() }
            }
            RailButton(icon: "timer",
                       label: store.settings.countdown == 0 ? "Timer off" : "\(store.settings.countdown)s timer",
                       active: store.settings.countdown > 0) {
                cycleCountdown()
            }
            RailButton(icon: "slider.horizontal.3", label: "Settings") { panel = .settings }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
            if !cam.isRecording { modePicker }
            if cam.isRecording {
                HStack(spacing: 8) {
                    Circle().fill(Color.white).frame(width: 8, height: 8)
                    Text(formatDuration(cam.elapsed)).monospacedDigit()
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 16).fill(FT.recordRed))
            } else if !photoMode {
                Button {
                    labelDraft = store.takeLabel
                    editingLabel = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "tag")
                        Text(store.takeLabel).lineLimit(1)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.45)))
                }
                .buttonStyle(.plain)
            }

            HStack {
                Button { panel = .takes } label: {
                    Group {
                        if let last = store.takes.first {
                            TakeThumb(url: store.fileURL(last))
                        } else {
                            Color(hex: 0x3A2C2F)
                        }
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .opacity(cam.isRecording ? 0 : 1)

                Spacer()
                if photoMode {
                    ShutterButton { snapPhoto() }
                } else {
                    RecordButton(recording: cam.isRecording) {
                        cam.toggleRecord(store: store, prompter: prompter)
                    }
                }
                Spacer()

                CircleIconButton(systemName: "arrow.triangle.2.circlepath", size: 52, tint: .white,
                                 background: Color.white.opacity(0.16)) {
                    flip()
                }
                .opacity(cam.isRecording ? 0 : 1)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 18)
        .background(
            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    /// VIDEO · PHOTO, like the iPhone Camera app.
    private var modePicker: some View {
        HStack(spacing: 22) {
            ForEach([false, true], id: \.self) { photo in
                Button { withAnimation(.easeOut(duration: 0.18)) { photoMode = photo } } label: {
                    Text(photo ? "PHOTO" : "VIDEO")
                        .font(.system(size: 13, weight: .semibold)).kerning(1)
                        .foregroundStyle(photoMode == photo ? Color.yellow : Color.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Takes a photo of exactly what you see (Retouch included) and saves it to Photos.
    private func snapPhoto() {
        withAnimation(.easeOut(duration: 0.08)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { withAnimation(.easeIn(duration: 0.25)) { flash = false } }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        cam.engine.takePhoto { cg in
            if let cg { store.savePhoto(cg) } else { store.banner = "Couldn't take the photo." }
        }
    }

    // MARK: Sheets

    private func panelView(_ which: CameraPanel) -> some View {
        let detents: Set<PresentationDetent> = which == .takes ? [.large] : [.medium, .large]
        return panelContent(which)
            .environmentObject(store)
            .presentationDetents(detents)
            .presentationBackground(FT.sheet)
            .presentationCornerRadius(24)
            .presentationDragIndicator(.visible)
            .bannerOverlay()
    }

    @ViewBuilder private func panelContent(_ which: CameraPanel) -> some View {
        switch which {
        case .scripts:
            ScriptsPanel()
        case .settings:
            SettingsPanel()
        case .takes:
            TakesPanel(onRerecord: { take in
                store.takeLabel = take.label
                panel = nil
            })
        }
    }

    // MARK: Actions

    private func appear() {
        prompter.speed = store.settings.prompterSpeed
        prompter.fontSize = store.settings.prompterFontSize
        cam.engine.setMirrorSaved(store.settings.mirrorSaved)
        pushRetouch()
        cam.start(front: store.settings.useFrontCamera)
        UIApplication.shared.isIdleTimerDisabled = true
        ring.applyScreen(active: true)
    }

    private func disappear() {
        cam.stop(store: store, prompter: prompter)
        prompter.pause()
        cam.engine.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        ring.applyScreen(active: false)
    }

    private func pushRetouch() {
        cam.engine.setRetouch(store.activeRetouch, enabled: store.preset != .off && !beforeHeld)
    }

    private func flip() {
        guard !cam.isRecording else { return }
        store.settings.useFrontCamera.toggle()
        cam.engine.start(front: store.settings.useFrontCamera)
    }

    private func cycleCountdown() {
        let options = [0, 3, 5, 10]
        let i = options.firstIndex(of: store.settings.countdown) ?? 0
        store.settings.countdown = options[(i + 1) % options.count]
    }

    /// Converts a tap on screen to the camera's focus point.
    private func tapToFocus(_ location: CGPoint, in size: CGSize) {
        let scale = min(size.width / 1080, size.height / 1920)
        var u = ((location.x - size.width / 2) / scale + 540) / 1080
        let v = ((location.y - size.height / 2) / scale + 960) / 1920
        let point: CGPoint
        if store.settings.useFrontCamera {
            u = 1 - u   // the preview is mirrored
            point = CGPoint(x: min(max(1 - v, 0), 1), y: min(max(u, 0), 1))
        } else {
            point = CGPoint(x: min(max(v, 0), 1), y: min(max(1 - u, 0), 1))
        }
        cam.engine.focus(at: point)

        focusPoint = location
        focusToken += 1
        let token = focusToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if focusToken == token { focusPoint = nil }
        }
    }
}

#endif
