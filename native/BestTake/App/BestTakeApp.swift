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
                    if tab == .record {
                        if !isPhone { tabs.padding(.horizontal, 14).padding(.top, 20) }
                        RecordTab()
                    } else if tab == .today && !isPhone {
                        tabs.padding(.horizontal, 33).padding(.top, 18).padding(.bottom, 4)
                        TodayView(open: { openProject = $0 })
                    } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !isPhone { tabs.padding(.bottom, 18) }
                            switch tab {
                            case .record: EmptyView()
                            case .today: TodayView(open: { openProject = $0 })
                            case .talkingHeads: TalkingHeadsView(open: { openProject = $0 })
                            case .textPosts: TextPostsView(open: { openProject = $0 })
                            }
                        }
                        .padding(.horizontal, isPhone ? 14 : 33)
                        .padding(.top, isPhone ? 20 : 40)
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
    private var bottomBar: some View {
        HStack(spacing: 4) {
            ForEach(HomeTab.available) { t in
                Button { withAnimation(.easeOut(duration: 0.18)) { nav.tab = t } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab == t && t == .record ? "record.circle.fill" : t.icon)
                            .font(.system(size: t == .record ? 24 : 20, weight: .semibold))
                            .frame(height: 26)
                        Text(t.short).font(BT.font(11.5, .semibold))
                    }
                    .foregroundStyle(tab == t ? BT.accent : Color(hex: 0xA7A7B3))
                    .frame(maxWidth: .infinity).frame(height: 58)
                    .background(Capsule().fill(tab == t ? Color.white.opacity(0.08) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(6)
        .background(Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
        .background(Capsule().fill(Color(hex: 0x141418).opacity(0.85)))
        .overlay(Capsule().stroke(Color.white.opacity(0.09)))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .padding(.horizontal, 22).padding(.bottom, 4)
    }

    /// .hometabs: full-width segmented tabs (Mac).
    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(HomeTab.available) { t in
                Button { nav.tab = t } label: {
                    Text(t.rawValue)
                        .font(BT.font(13, .semibold))
                        .foregroundStyle(tab == t ? .white : Color(hex: 0xA7A7B3))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .frame(maxWidth: isPhone ? .infinity : nil)
                        .background(RoundedRectangle(cornerRadius: 7).fill(tab == t ? BT.tabOn : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !isPhone { Spacer(minLength: 0) }
        }
        .padding(3)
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
