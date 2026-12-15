import SwiftUI

@main
struct BestTakeApp: App {
    @StateObject private var library = Library.shared
    #if os(iOS)
    @StateObject private var recordStore = AppStore()
    #endif

    init() {
        BTFonts.register()
        #if os(iOS)
        BTAudio.playback()
        #endif
        #if os(macOS)
        // hover tips show after 0.25 s instead of macOS's default wait of about a second and a half
        UserDefaults.standard.set(250, forKey: "NSInitialToolTipDelay")
        #endif
        // get Whisper ready a few seconds after opening, so the first video already uses it
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(3))
            await WhisperTranscriber.shared.warmUpIfDownloaded()
        }
    }

    var body: some Scene {
        WindowGroup {
            #if os(iOS)
            BTRootView()
                .environmentObject(library)
                .environmentObject(recordStore)
                .preferredColorScheme(.dark)
            #else
            BTRootView()
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1100, minHeight: 720)
            #endif
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1500, height: 930)
        #endif
    }
}

enum HomeTab: String, CaseIterable, Identifiable {
    case record = "Record", today = "Today", talkingHeads = "All videos", textPosts = "Text posts"
    var id: String { rawValue }
    static var available: [HomeTab] { isPhone ? [.record, .today, .talkingHeads, .textPosts] : [.today, .talkingHeads, .textPosts] }
    /// Short names for the iPhone's bottom bar.
    var short: String {
        switch self { case .record: return "Record"; case .today: return "Today"; case .talkingHeads: return "Videos"; case .textPosts: return "Text" }
    }
    var icon: String {
        switch self { case .record: return "record.circle"; case .today: return "sun.max"; case .talkingHeads: return "square.grid.2x2"; case .textPosts: return "textformat" }
    }
}

/// Home (header + tabs) or the editor, like the artifact's #home and #editor views.
struct BTRootView: View {
    @EnvironmentObject var library: Library
    @ObservedObject private var nav = HomeNav.shared
    private var tab: HomeTab { nav.tab }
    @State private var openProject: UUID?
    @State private var showSettings = false

    var body: some View {
        ZStack {
            BT.bg.ignoresSafeArea()
            if let id = openProject, let p = library.projects.first(where: { $0.id == id }) {
                EditorScreen(project: p, close: { openProject = nil }, openNext: { openProject = $0 })
                    .id(id)
            } else {
                VStack(spacing: 0) {
                    header
                    if !isPhone {
                        // Mac: one tab bar, same place on every tab
                        tabs
                            .frame(maxWidth: 1440, alignment: .leading)
                            .padding(.horizontal, 33).padding(.top, 22).padding(.bottom, 14)
                            .frame(maxWidth: .infinity)
                    }
                    if tab == .record {
                        RecordTab()
                    } else if tab == .today && !isPhone {
                        TodayView(open: { openProject = $0 })
                            .padding(.horizontal, 11)          // lines Today's left column up with the tab bar
                            .frame(maxWidth: 1462)
                            .frame(maxWidth: .infinity)
                    } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            switch tab {
                            case .record: EmptyView()
                            case .today: TodayView(open: { openProject = $0 })
                            case .talkingHeads: TalkingHeadsView(open: { openProject = $0 })
                            case .textPosts: TextPostsView(open: { openProject = $0 })
                            }
                        }
                        .padding(.horizontal, isPhone ? 14 : 33)
                        .padding(.top, isPhone ? 20 : 26)
                        .padding(.bottom, isPhone ? 110 : 40)   // room for the bottom bar
                        .frame(maxWidth: 1440)
                        .frame(maxWidth: .infinity)
                    }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { if isPhone && openProject == nil { bottomBar } }
        .foregroundStyle(BT.text)
        .overlay { ModalLayer() }
        .btToasts()
    }

    /// .topbar: logo + BestTake, then Demo editor and Products & settings.
    private var header: some View {
        HStack(spacing: 10) {
            if !isPhone {
                BTLogo(size: 28)
                Text("BestTake").font(BT.font(18, .bold))
            }
            Spacer()
            if isPhone {
                Button { if let id = library.demoProject() { openProject = id } } label: {
                    Image(systemName: "play.rectangle").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40)
                        .background(Circle().fill(BT.surface)).overlay(Circle().stroke(BT.border2)).contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Demo editor")
            } else {
                Button { if let id = library.demoProject() { openProject = id } } label: { Label("Demo editor", systemImage: "play.rectangle") }
                    .buttonStyle(BTButtonStyle())
            }
            if isPhone {
                // iPhone: just a gear, like Cut AI
                Button { Modals.shared.showProducts() } label: {
                    Image(systemName: "gearshape").font(.system(size: 19, weight: .medium)).frame(width: 40, height: 40)
                        .background(Circle().fill(BT.surface)).overlay(Circle().stroke(BT.border2)).contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Products & settings")
            } else {
                Button { Modals.shared.showProducts() } label: { Label("Products & settings", systemImage: "bag") }
                    .buttonStyle(BTButtonStyle())
            }
        }
        .padding(.horizontal, isPhone ? 10 : 16)
        .frame(height: isPhone ? 54 : 62)
        .padding(.leading, isPhone ? 0 : 64) // room for the Mac window buttons
        .overlay(alignment: .bottom) { if !isPhone { Rectangle().fill(BT.border).frame(height: 1) } }
    }

    /// iPhone: floating bar at the bottom (Talking · Record · Text), like Cut AI's.
    private var bottomBar: some View { BottomBar(nav: nav) }

    /// .hometabs: full-width segmented tabs (Mac).
    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(HomeTab.available) { t in
                Button { nav.tab = t } label: {
                    Text(t.rawValue)
                        .font(BT.font(13, .semibold))
                        .foregroundStyle(tab == t ? .white : Color(hex: 0xA7A7B3))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .padding(.horizontal, 20).padding(.vertical, 9)
                        .frame(maxWidth: isPhone ? .infinity : nil)
                        .background(RoundedRectangle(cornerRadius: 7).fill(tab == t ? BT.tabOn : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: 10).fill(BT.tabsBg))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(BT.tabsBorder))
    }
}

/// iPhone only: the FirstTake camera (teleprompter, retouch, studio audio). Every take becomes a project.
struct RecordTab: View {
    var body: some View {
        #if os(iOS)
        RecordHome()
        #else
        EmptyView()
        #endif
    }
}

#if os(iOS)
struct RecordHome: View {
    @EnvironmentObject var store: AppStore
    @State private var filming = false
    var body: some View {
        HomeView(startFilming: { filming = true })
            .bannerOverlay()
            .fullScreenCover(isPresented: $filming) {
                CameraView(close: { filming = false }).environmentObject(store)
            }
    }
}
#endif


/// iPhone bottom bar, like Instagram's: the highlight slides to the tab you tap, and you can drag it
/// across the bar (the screen switches when you let go). The screen itself switches instantly, no fade.
struct BottomBar: View {
    @ObservedObject var nav: HomeNav
    @State private var dragX: CGFloat?          // highlight's left edge while dragging
    @State private var hover: HomeTab?          // tab under the finger while dragging
    @State private var shown: HomeTab?          // where the highlight sits (slides on its own)
    private let tabs = HomeTab.available
    private let pad: CGFloat = 5, h: CGFloat = 50

    var body: some View {
        GeometryReader { g in
            let w = (g.size.width - pad * 2) / CGFloat(tabs.count)
            let idx = CGFloat(tabs.firstIndex(of: shown ?? nav.tab) ?? 0)
            let lit = hover ?? nav.tab
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                    .frame(width: w, height: h)
                    .offset(x: pad + (dragX ?? idx * w))
                HStack(spacing: 0) {
                    ForEach(tabs) { t in
                        Button { select(t) } label: {
                            VStack(spacing: 3) {
                                Image(systemName: lit == t && t == .record ? "record.circle.fill" : t.icon)
                                    .font(.system(size: t == .record ? 21 : 18, weight: .semibold))
                                    .frame(height: 22)
                                Text(t.short).font(BT.font(10.5, .semibold))
                            }
                            .foregroundStyle(lit == t ? BT.accent : Color(hex: 0xA7A7B3))
                            .frame(width: w, height: h)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t.rawValue)
                        .accessibilityAddTraits(nav.tab == t ? .isSelected : [])
                    }
                }
                .padding(.horizontal, pad)
            }
            .frame(height: h + pad * 2)
            .contentShape(Capsule())
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        let x = min(max(0, v.location.x - pad - w / 2), w * CGFloat(tabs.count - 1))
                        dragX = x
                        hover = tabs[min(tabs.count - 1, max(0, Int((x + w / 2) / w)))]
                    }
                    .onEnded { _ in
                        let hv = hover
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { dragX = nil; if let hv { shown = hv } }
                        hover = nil
                        if let hv { nav.tab = hv }
                    }
            )
        }
        .frame(height: h + pad * 2)
        .background(Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
        .background(Capsule().fill(Color(hex: 0x141418).opacity(0.85)))
        .overlay(Capsule().stroke(Color.white.opacity(0.09)))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
        .padding(.horizontal, 26).padding(.bottom, 2)
        .onChange(of: nav.tab) { if shown != nav.tab { withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { shown = nav.tab } } }
    }

    private func select(_ t: HomeTab) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { shown = t }   // only the highlight slides
        nav.tab = t                                                                  // the screen swaps instantly
    }
}
