import SwiftUI

@main
struct BestTakeApp: App {
    @StateObject private var library = Library.shared
    #if os(iOS)
    @StateObject private var recordStore = AppStore()
    #endif

    init() { BTFonts.register() }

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
    case record = "Record", talkingHeads = "Talking heads", textPosts = "Text posts"
    var id: String { rawValue }
    static var available: [HomeTab] { isPhone ? [.record, .talkingHeads, .textPosts] : [.talkingHeads, .textPosts] }
}

/// Home (header + tabs) or the editor, like the artifact's #home and #editor views.
struct BTRootView: View {
    @EnvironmentObject var library: Library
    @State private var tab: HomeTab = .talkingHeads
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
                        tabs.padding(.horizontal, 14).padding(.top, 20)
                        RecordTab()
                    } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            tabs.padding(.bottom, 18)
                            switch tab {
                            case .record: EmptyView()
                            case .talkingHeads: TalkingHeadsView(open: { openProject = $0 })
                            case .textPosts: TextPostsView(open: { openProject = $0 })
                            }
                        }
                        .padding(.horizontal, isPhone ? 14 : 33)
                        .padding(.top, isPhone ? 20 : 40)
                        .padding(.bottom, 40)
                        .frame(maxWidth: 1440)
                        .frame(maxWidth: .infinity)
                    }
                    }
                }
            }
        }
        .foregroundStyle(BT.text)
        .btToasts()
        .sheet(isPresented: $showSettings) {
            ProductsSettingsView().environmentObject(library)
        }
    }

    /// .topbar: logo + BestTake, then Demo editor and Products & settings.
    private var header: some View {
        HStack(spacing: 10) {
            BTLogo(size: 28)
            Text("BestTake").font(BT.font(isPhone ? 16 : 18, .bold))
            Spacer()
            Button { if let id = library.demoProject() { openProject = id } } label: {
                if isPhone { Image(systemName: "play.rectangle") } else { Label("Demo editor", systemImage: "play.rectangle") }
            }
            .buttonStyle(BTButtonStyle())
            Button { showSettings = true } label: { Label("Products & settings", systemImage: "bag") }
                .buttonStyle(BTButtonStyle())
        }
        .padding(.horizontal, isPhone ? 10 : 16)
        .frame(height: isPhone ? 54 : 62)
        .padding(.leading, isPhone ? 0 : 64) // room for the Mac window buttons
        .overlay(alignment: .bottom) { Rectangle().fill(BT.border).frame(height: 1) }
    }

    /// .hometabs: full-width segmented tabs.
    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(HomeTab.available) { t in
                Button { tab = t } label: {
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
