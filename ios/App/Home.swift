import SwiftUI

/// The PC on its desk: its screen, what is open on it, and the keys that need no look at it.
struct HomeView: View {
    @ObservedObject var model: Model
    @State private var asks: Power?
    private var there: Bool { model.state == .connected }
    private var person: Bool { there && model.status?.nobody != true }
    private let four = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 16) { head; monitor; if there { keys } }
                    if person { apps; files; clipboard }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .background(Look.back.ignoresSafeArea())
            .overlay { GeometryReader { g in Look.back.frame(height: g.safeAreaInsets.top).offset(y: -g.safeAreaInsets.top) }.allowsHitTesting(false) }       // nothing runs under the clock
            .toolbar(.hidden, for: .navigationBar)
            .background { if model.demo { Color.clear.accessibilityElement().accessibilityIdentifier("sound check").accessibilityValue(model.heard) } }
            .refreshable { model.loadWindows(); model.loadApps(); model.glance(true) }
            .onAppear { model.glance(true); model.loadWindows() }.onDisappear { model.glance(false) }
            .onChange(of: model.status?.front) { model.loadWindows() }
        }
        .confirmationDialog(question, isPresented: Binding(get: { asks != nil }, set: { if !$0 { asks = nil } }), titleVisibility: .visible, presenting: asks) { p in
            Button(name(p), role: p == .sleep ? nil : .destructive) { model.power(p) }
        } message: { p in Text(p == .sleep ? "You can't wake it from here. Someone has to press a key on the PC." : p == .restart ? "Unsaved work on the PC may be lost. Reach is back after about a minute." : "Unsaved work on the PC may be lost, and someone has to turn it on again.") }
    }
    private var question: String { switch asks { case .sleep: "Put the PC to sleep?"; case .restart: "Restart the PC?"; default: "Shut the PC down?" } }
    private func name(_ p: Power) -> String { switch p { case .sleep: "Sleep"; case .restart: "Restart"; default: "Shut down" } }

    private var head: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.pc?.name ?? "").font(Look.name(22)).foregroundStyle(Look.text).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Circle().fill(there ? Look.good : model.state == .off ? Look.quiet.opacity(0.5) : Look.accent).frame(width: 7, height: 7)
                    Text(line).font(.system(size: 14)).monospacedDigit().foregroundStyle(Look.quiet).accessibilityIdentifier("state")
                }
            }
            Spacer(minLength: 0)
            NavigationLink { SettingsView(model: model) } label: { Image(systemName: "gearshape").font(.system(size: 18, weight: .medium)).foregroundStyle(Look.quiet).frame(width: 44, height: 44, alignment: .topTrailing).contentShape(Rectangle()) }
                .padding(.top, 4).accessibilityLabel("Settings").accessibilityIdentifier("settings")
        }
    }
    private var line: String {
        switch model.state {
        case .off: return "Not connected"
        case .looking: return "Connecting"
        case .interrupted: return "Connection lost"
        case .connected:
            var s = [model.far ? "From outside" : "At home"]
            if let b = model.status?.battery { s.append("\(b)%" + (model.status?.charging == true ? " and charging" : "")) }
            if model.status?.nobody == true { s.append("nobody signed in") } else if model.status?.locked == true { s.append("locked") }
            return s.joined(separator: ", ")
        }
    }

    // MARK: the monitor

    private var monitor: some View {
        VStack(spacing: 0) {
            ZStack {
                Look.well
                Glass(player: model.player).opacity(there && model.pictured ? 1 : 0)
                if !there || !model.pictured { sign }
            }
            .aspectRatio(model.screen.width > 0 && model.screen.height > 0 ? Double(model.screen.width) / Double(model.screen.height) : 16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle()).onTapGesture { if there { model.openScreen() } }
            .accessibilityElement(children: there ? .ignore : .contain).accessibilityLabel("The PC's screen")
            if there { taskbar } else { Color.clear.frame(height: 8) }
        }
        .padding([.horizontal, .top], 8).background(Look.raised, in: RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Look.line))
    }
    /// What the monitor says while it has no picture.
    private var sign: some View {
        VStack(spacing: 12) {
            switch model.state {
            case .off:
                Text("No signal").font(Look.name(17)).foregroundStyle(Look.text)
                if let e = model.ended { Text(e).font(.system(size: 14)).foregroundStyle(Look.quiet).multilineTextAlignment(.center) }
                Button("Connect") { model.connect() }.buttonStyle(Main(wide: false)).accessibilityIdentifier("open")
            case .connected: Text("Tap to open").font(.system(size: 14)).foregroundStyle(Look.quiet)
            default:
                ProgressView().tint(Look.quiet)
                Text(model.trouble ?? (model.state == .interrupted ? "Trying again" : "Looking for your PC")).font(.system(size: 14)).foregroundStyle(Look.quiet).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Stop") { model.disconnect() }.font(.system(size: 14, weight: .medium)).foregroundStyle(Look.text).frame(minWidth: 60, minHeight: 32)
            }
        }.padding(16)
    }
    /// The windows that are really open there, the one in front marked as Windows marks it.
    private var taskbar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(model.windows) { w in
                        Button { model.show(w) } label: {
                            WindowIcon(icons: model.icons, window: w, size: 26).opacity(w.small ? 0.45 : 1).frame(width: 42, height: 44)
                                .overlay(alignment: .bottom) { Capsule().fill(w.front ? Look.accent : Look.quiet.opacity(0.35)).frame(width: w.front ? 16 : 5, height: 3).padding(.bottom, 2) }
                        }
                        .buttonStyle(Press()).accessibilityLabel(w.title).accessibilityValue(w.front ? "In front" : "")
                        .contextMenu { Text(w.title); Button("Close window", systemImage: "xmark", role: .destructive) { model.close(w) } }
                    }
                    if model.windows.isEmpty { Text(person ? "Nothing open" : "Sign in on its screen").font(.system(size: 14)).foregroundStyle(Look.quiet).padding(.leading, 6) }
                }
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            Button { model.openScreen() } label: { Text("Open") }.buttonStyle(Main(wide: false)).accessibilityLabel("Open the screen").accessibilityIdentifier("open")
        }.padding(.leading, 2).frame(height: 58)
    }

    // MARK: the keys

    private var keys: some View {
        VStack(spacing: 10) {
            if person {
                Fader(value: model.status?.volume ?? 0, muted: model.status?.muted == true) { model.volume($0) }
                LazyVGrid(columns: four, spacing: 8) {
                    key("backward.fill", "Back") { model.media(177) }
                    key("playpause.fill", "Play") { model.media(179) }
                    key("forward.fill", "Next") { model.media(176) }
                    Button { model.mute() } label: { Legend(icon: "speaker.slash.fill", name: "Mute") }.buttonStyle(Cap(lit: model.status?.muted == true)).accessibilityIdentifier("Mute")
                    key("lock.fill", "Lock") { model.power(.lock) }
                    key("display", "Screen off") { model.power(.screenOff) }
                    key("moon.fill", "Sleep") { asks = .sleep }
                    power
                }
            } else { LazyVGrid(columns: four, spacing: 8) { key("moon.fill", "Sleep") { asks = .sleep }; power } }
        }
    }
    private func key(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View { Button(action: act) { Legend(icon: icon, name: name) }.buttonStyle(Cap()).accessibilityIdentifier(name) }
    private var power: some View {
        Menu {
            Button("Disconnect this iPhone", systemImage: "iphone.slash") { model.disconnect() }
            Divider()
            Button("Restart", systemImage: "arrow.clockwise") { asks = .restart }; Button("Shut down", systemImage: "power", role: .destructive) { asks = .shutDown }
        } label: { Legend(icon: "power", name: "Power") }.buttonStyle(Cap()).accessibilityIdentifier("power")
    }

    // MARK: apps, files, clipboard

    private var apps: some View {
        Part(title: "Apps and games") { NavigationLink("All") { AppsView(model: model) }.frame(minWidth: 44, minHeight: 28, alignment: .trailing).accessibilityIdentifier("all apps") } content: {
            if model.favourites.isEmpty { Text("What you start stands here next time.").font(.system(size: 15)).foregroundStyle(Look.quiet) }
            else { AppGrid(model: model, apps: model.favourites) }
        }
    }
    private var files: some View {
        Part(title: "Files") { NavigationLink(busy.isEmpty ? "All" : busy) { FilesView(model: model, path: "", title: "Files") }.monospacedDigit().frame(minWidth: 44, minHeight: 28, alignment: .trailing).accessibilityIdentifier("files") } content: {
            LazyVGrid(columns: four, spacing: 8) {
                ForEach(model.places) { f in NavigationLink { FilesView(model: model, path: f.path, title: f.name) } label: { Legend(icon: Self.sign(f.name), name: f.name) }.buttonStyle(Cap()).accessibilityIdentifier("folder \(f.name)") }
            }
        }
    }
    private static func sign(_ n: String) -> String { switch n { case "Desktop": "menubar.dock.rectangle"; case "Downloads": "arrow.down.to.line"; case "Documents": "doc.text"; case "Pictures": "photo"; case "Videos": "film"; case "Music": "music.note"; default: "folder" } }
    private var busy: String {
        guard let t = model.transfers.first(where: { $0.state == .running }) else { return "" }
        return (t.incoming ? "Getting" : "Sending") + (t.size > 0 ? " \(t.done * 100 / t.size)%" : "")
    }
    private var clipboard: some View {
        Part(title: "Clipboard") { Text(model.share ? "Shared by itself" : "") } content: {
            HStack(spacing: 8) {
                Button { model.sendClip() } label: { Label("Send to PC", systemImage: "arrow.up").font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity).frame(height: 48) }.buttonStyle(Cap()).accessibilityIdentifier("send clipboard")
                Button { model.fetchClip() } label: { Label("Get from PC", systemImage: "arrow.down").font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity).frame(height: 48) }.buttonStyle(Cap()).accessibilityIdentifier("get clipboard")
            }
        }
    }
}

struct AppGrid: View {
    @ObservedObject var model: Model
    let apps: [AppItem]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 70, maximum: 110), spacing: 8, alignment: .top)], spacing: 18) {
            ForEach(apps) { a in
                Button { model.start(a) } label: {
                    VStack(spacing: 7) { AppIcon(icons: model.icons, app: a); Text(a.name).font(.system(size: 12)).foregroundStyle(Look.text).lineLimit(2).multilineTextAlignment(.center) }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(Press()).accessibilityLabel(a.name)
                .contextMenu {
                    Button("Start", systemImage: "play") { model.start(a, look: false) }
                    Button(model.pinned.contains(a.id) ? "Don't keep on first page" : "Keep on first page", systemImage: model.pinned.contains(a.id) ? "pin.slash" : "pin") { model.pin(a) }
                }
            }
        }
    }
}

struct AppsView: View {
    @ObservedObject var model: Model
    @State private var text = ""
    private var shown: [AppItem] { text.isEmpty ? model.apps : model.apps.filter { $0.name.localizedCaseInsensitiveContains(text) } }
    var body: some View {
        ScrollView {
            if model.apps.isEmpty { Nothing(icon: "square.grid.2x2", text: "The PC's apps appear here once it is connected.") }
            else if shown.isEmpty { Nothing(icon: "magnifyingglass", text: "No app is called that.") }
            else { AppGrid(model: model, apps: shown).padding(16) }
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Look.back.ignoresSafeArea()).navigationTitle("Apps and games").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
    }
}

struct WindowsView: View {
    @ObservedObject var model: Model
    var chosen: () -> Void = {}
    var body: some View {
        List {
            ForEach(model.windows) { w in
                Button { model.show(w); chosen() } label: {
                    HStack(spacing: 14) {
                        WindowIcon(icons: model.icons, window: w)
                        VStack(alignment: .leading, spacing: 2) { Text(w.title).lineLimit(1); if !w.app.isEmpty, w.app != w.title { Text(w.app).font(.subheadline).foregroundStyle(Look.quiet).lineLimit(1) } }
                        Spacer(minLength: 0)
                        if w.front { Text("In front").font(.caption.weight(.medium)).foregroundStyle(Look.accent) }
                    }.foregroundStyle(w.small ? Look.quiet : Look.text).contentShape(Rectangle())
                }
                .swipeActions { Button("Close", role: .destructive) { model.close(w) } }
            }.listRowBackground(Look.raised).listRowSeparatorTint(Look.line)
        }
        .overlay { if model.windows.isEmpty { Nothing(icon: "macwindow", text: "No window is open on the PC.") } }
        .scrollContentBackground(.hidden).background(Look.back.ignoresSafeArea())
        .navigationTitle("Open windows").navigationBarTitleDisplayMode(.inline)
        .onAppear { model.loadWindows() }.refreshable { model.loadWindows() }
    }
}
