import SwiftUI

/// The artifact's dialog box (.modal + .modal-card): the screen dims to 60% black and a card sits in
/// the middle: #1C1C21, 1px border2, radius 14, padding 22, 14 between rows, title 18 bold.
/// Every BestTake dialog uses this so they all look the same as the artifact.
struct BTModalCard<Content: View>: View {
    var width: CGFloat = 420
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(22)
            .frame(width: isPhone ? nil : width, alignment: .leading)
            .frame(maxWidth: isPhone ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 14).fill(BT.sheet))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(BT.border2, lineWidth: 1))
            .foregroundStyle(BT.text)
            .padding(isPhone ? 14 : 0)
    }
}

struct BTModalTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(BT.font(18, .bold)) }
}

/// .bar: 6 tall, radius 3, surface2 track, pink fill (green when done).
struct BTBar: View {
    let value: Double
    var done = false
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2).fill(BT.surface2)
                RoundedRectangle(cornerRadius: height / 2).fill(done ? BT.green : BT.accent)
                    .frame(width: g.size.width * CGFloat(max(0, min(1, value))))
                    .animation(.easeOut(duration: 0.3), value: value)
            }
        }
        .frame(height: height)
    }
}

/// .ask-actions: buttons on the right.
struct BTModalActions<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { HStack(spacing: 8) { Spacer(minLength: 0); content() } }
}

extension View {
    /// Shows `card` as an artifact-style dialog over this view.
    func btModal<Card: View>(isPresented: Binding<Bool>, dismissOnTap: Bool = true, @ViewBuilder card: @escaping () -> Card) -> some View {
        overlay {
            if isPresented.wrappedValue {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                        .onTapGesture { if dismissOnTap { isPresented.wrappedValue = false } }
                    card()
                }
                .transition(.opacity)
                #if os(macOS)
                .onExitCommand { if dismissOnTap { isPresented.wrappedValue = false } }
                #endif
            }
        }
    }

    func btModal<Item: Identifiable, Card: View>(item: Binding<Item?>, @ViewBuilder card: @escaping (Item) -> Card) -> some View {
        overlay {
            if let it = item.wrappedValue {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { item.wrappedValue = nil }
                    card(it)
                }
                #if os(macOS)
                .onExitCommand { item.wrappedValue = nil }
                #endif
            }
        }
    }
}

/// The artifact's batch box (#batchModal, bx / bxLog / bxDone) for long jobs: Export all approved,
/// Make today's posts, making a text post. "–" shrinks it to a bar at the bottom while it keeps working.
final class ProgressBox: ObservableObject {
    static let shared = ProgressBox()
    @Published var shown = false
    @Published var minimized = false
    @Published var title = ""
    @Published var label = ""
    @Published var frac = 0.0
    @Published var log = ""
    @Published var running = false
    @Published var showDrafts = false
    @Published var showHome = false
    var cancelled = false
    var goHome: () -> Void = {}

    @MainActor func start(_ title: String, _ label: String = "Getting ready…") {
        self.title = title; self.label = label; frac = 0; log = ""; running = true; cancelled = false
        showDrafts = false; showHome = false
        if !minimized { shown = true }
    }
    @MainActor func step(_ title: String? = nil, _ label: String? = nil, _ f: Double? = nil) {
        if let title { self.title = title }
        if let label { self.label = label }
        if let f { frac = f }
    }
    @MainActor func addLog(_ line: String) { log += line }
    @MainActor func done(_ title: String, _ label: String) {
        self.title = title; self.label = label; frac = 1; running = false
        if minimized { minimized = false; shown = true } else { shown = true }
    }
    @MainActor func close() { shown = false; minimized = false }
}

struct ProgressBoxView: View {
    @ObservedObject var box = ProgressBox.shared
    @Environment(\.openURL) private var openURL
    var body: some View {
        ZStack(alignment: .bottom) {
            if box.shown && !box.minimized {
                Color.black.opacity(0.6).ignoresSafeArea()
                BTModalCard(width: 640) {
                    HStack(alignment: .top) {
                        BTModalTitle(box.title)
                        Spacer()
                        if box.running {
                            Button("–") { box.minimized = true }.buttonStyle(BTButtonStyle(small: true)).help("Keep working in the background").accessibilityLabel("Minimize")
                        }
                    }
                    Text(box.label).font(BT.font(14)).foregroundStyle(BT.muted)
                    // big % next to the bar; the bar and % turn green ("✓ 100%") once it's finished
                    let finished = !box.running && box.frac >= 1
                    HStack(spacing: 12) {
                        BTBar(value: box.frac, done: finished, height: 8)
                        Text(finished ? "✓ 100%" : "\(Int((box.frac * 100).rounded()))%")
                            .font(BT.font(15, .bold)).monospacedDigit()
                            .foregroundStyle(finished ? BT.green : BT.text)
                            .frame(minWidth: 64, alignment: .trailing)
                    }
                    if !box.log.isEmpty {
                        ScrollView {
                            Text(box.log).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Color(hex: 0xC9C9D3))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x0D0D10)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(BT.border))
                    }
                    BTModalActions {
                        if box.running {
                            Button("Cancel") { box.cancelled = true; box.label = "Stopping after this step…" }.buttonStyle(BTButtonStyle())
                        } else {
                            if box.showDrafts { Button("Open TikTok drafts") { openURL(URL(string: "https://www.tiktok.com/tiktokstudio/content?tab=draft")!) }.buttonStyle(BTButtonStyle()) }
                            if box.showHome { Button("Go to home screen") { box.close(); box.goHome() }.buttonStyle(BTButtonStyle(kind: .primary)) }
                            Button("Close") { box.close() }.buttonStyle(BTButtonStyle(kind: box.showHome ? .normal : .primary))
                        }
                    }
                }
            }
            if box.minimized && box.running {
                // .bxdock: the bar at the bottom
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(box.title).font(BT.font(13, .semibold)).lineLimit(1)
                            Text("\(Int((box.frac * 100).rounded()))%").font(BT.font(13, .bold)).monospacedDigit()
                        }
                        Text(box.label).font(BT.font(12)).opacity(0.65).lineLimit(1)
                        BTBar(value: box.frac, height: 3).padding(.top, 6)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { box.minimized = false; box.shown = true }
                    Button("Show") { box.minimized = false; box.shown = true }.buttonStyle(BTButtonStyle(small: true))
                }
                .padding(.leading, 14).padding([.vertical, .trailing], 10)
                .frame(maxWidth: 560)
                .background(RoundedRectangle(cornerRadius: 12).fill(BT.sheet))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: 0x33333B)))
                .shadow(color: .black.opacity(0.5), radius: 15, y: 10)
                .padding(.bottom, 16).padding(.horizontal, 12)
            }
        }
        .foregroundStyle(BT.text)
    }
}

/// App-wide dialogs that any screen can open (they sit over everything, like the artifact's modals).
final class Modals: ObservableObject {
    static let shared = Modals()
    @Published var trakr = false
    var trakrAfter: () -> Void = {}
    @Published var products = false
    var productsAdding = false
    @Published var daily = false
    var dailyGo: (Int, String) -> Void = { _, _ in }
    @Published var ask: Ask?

    struct Ask: Identifiable {
        let id = UUID()
        var title: String
        var field: String?            // placeholder: shows a text box when set
        var yes = "OK"
        var go: (String) -> Void
    }

    @MainActor func showTrakr(after: @escaping () -> Void = {}) { trakrAfter = after; trakr = true }
    @MainActor func showProducts(adding: Bool = false) { productsAdding = adding; products = true }
}

/// The artifact's ask() box: a line of text (and maybe a text box), Cancel / OK.
struct AskCard: View {
    let ask: Modals.Ask
    @State private var text = ""
    var body: some View {
        BTModalCard {
            Text(ask.title).font(BT.font(14))
            if let ph = ask.field { TextField(ph, text: $text).btField().onSubmit { finish() } }
            BTModalActions {
                Button("Cancel") { Modals.shared.ask = nil }.buttonStyle(BTButtonStyle())
                Button(ask.yes) { finish() }.buttonStyle(BTButtonStyle(kind: .primary))
            }
        }
    }
    private func finish() { let t = text; Modals.shared.ask = nil; ask.go(t) }
}

/// Everything that floats over the app: dialogs, the progress box, toasts.
struct ModalLayer: View {
    @ObservedObject var modals = Modals.shared
    @ObservedObject var tp = TPBuild.shared
    @ObservedObject var vsel = VideoSelect.shared
    @EnvironmentObject var library: Library
    var body: some View {
        ZStack {
            if modals.products {
                Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { modals.products = false }
                ProductsSettingsView(startAdding: modals.productsAdding)
            }
            if modals.daily {
                Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { modals.daily = false }
                DailySheet(go: modals.dailyGo)
            }
            if modals.trakr {
                Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { modals.trakr = false }
                TrakrRefreshSheet(after: modals.trakrAfter)
            }
            if vsel.selecting {
                VStack { Spacer(); VideoSelectBar().padding(.bottom, isPhone ? 84 : 24) }
            }
            if tp.selecting && tp.preview == nil {
                VStack { Spacer(); ClipBulkBar().padding(.bottom, isPhone ? 84 : 24) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let i = tp.preview, tp.previewList.indices.contains(i) {
                Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { tp.preview = nil }
                ClipPreviewCard(index: i)
            }
            if let a = modals.ask {
                Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { modals.ask = nil }
                AskCard(ask: a)
            }
            ProgressBoxView()
        }
        .environmentObject(library)
        #if os(macOS)
        .onExitCommand { if modals.ask != nil { modals.ask = nil } else if modals.trakr { modals.trakr = false } else if modals.daily { modals.daily = false } else { modals.products = false } }
        #endif
    }
}

extension View {
    /// A pick list: a small popover on the Mac; on iPhone a half-height sheet you can drag up,
    /// with a grab handle and the list filling the width (no floating box).
    func btPicker<C: View>(isPresented: Binding<Bool>, title: String, @ViewBuilder content: @escaping () -> C) -> some View {
        #if os(macOS)
        popover(isPresented: isPresented, arrowEdge: .bottom, content: content)
        #else
        sheet(isPresented: isPresented) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title).font(BT.font(17, .semibold))
                    Spacer()
                    Button("Done") { isPresented.wrappedValue = false }.font(BT.font(16, .semibold)).foregroundStyle(BT.accent)
                }
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 6)
                content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .foregroundStyle(BT.text)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(BT.sheet)
            .presentationCornerRadius(22)
            .btScheme()
        }
        #endif
    }
}
